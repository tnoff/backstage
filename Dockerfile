# Multi-stage build for the Backstage backend.
#
# Deliberately NOT the host-build Dockerfile that `create-app` generates at
# packages/backend/Dockerfile (removed in this repo). That one assumes
# `yarn install && yarn tsc && yarn build:backend` already ran on the host and
# only copies the result — which the .buildkit-docker-push CI template does not
# do. Everything here happens inside the build instead.
#
# Built for linux/arm64 (the template's default PLATFORM); the OKE nodes are
# VM.Standard.A1.Flex.

# Stage 1 — skeleton: just the package.json files, so the dependency layer
# only busts when a manifest or the lockfile changes, not on every source edit.
FROM node:26-trixie-slim@sha256:a74d637856659a6f5bb7e8e815a0c9c0be1901711ae0d0279c1e8a53e8d0c27e AS packages
WORKDIR /app
COPY package.json yarn.lock ./
COPY .yarn ./.yarn
COPY .yarnrc.yml ./
COPY packages packages
COPY plugins plugins
RUN find packages plugins \! -name "package.json" -mindepth 2 -maxdepth 2 -exec rm -rf {} \+

# Stage 2 — build: install everything and compile.
FROM node:26-trixie-slim@sha256:a74d637856659a6f5bb7e8e815a0c9c0be1901711ae0d0279c1e8a53e8d0c27e AS build
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update && \
    apt-get install -y --no-install-recommends python3 g++ build-essential libsqlite3-dev

# node:26 no longer ships a `yarn` command (the node image dropped corepack), so
# provide one that runs the release vendored in the repo. The path is read from
# .yarnrc.yml so a Renovate yarn bump keeps working.
RUN <<'EOT'
cat > /usr/local/bin/yarn <<'EOS'
#!/bin/sh
exec node "/app/$(sed -n 's/^yarnPath: *//p' /app/.yarnrc.yml)" "$@"
EOS
chmod +x /usr/local/bin/yarn
EOT

# Pre-create the yarn state dir as `node`. The cache mount below targets
# .../berry/cache, and Docker creates the missing parents (.../berry) as root —
# so yarn, running as `node`, then cannot mkdir its sibling .../berry/index and
# dies with EACCES. Owning the whole tree up front avoids that.
RUN mkdir -p /home/node/.yarn/berry/cache && chown -R node:node /home/node/.yarn

USER node
WORKDIR /app
COPY --from=packages --chown=node:node /app .

RUN --mount=type=cache,target=/home/node/.yarn/berry/cache,sharing=locked,uid=1000,gid=1000 \
    yarn install --immutable

COPY --chown=node:node . .

# Split into one RUN per phase, deliberately.
#
# These were a single chained RUN, which buildkit reports as ONE `DONE <n>s`
# line. That line was 668s on one CI run and 1194s on another, with no way to
# tell which phase owned the time. Measured cold on a 12-core x86 workstation
# the same three phases total ~10s:
#
#   yarn tsc                          3.0s
#   yarn workspace app build          4.5s   (460% CPU, peak RSS 1.70 GiB)
#   yarn workspace backend build      2.4s
#
# 0.75 of a core and arm64 do not explain a 70-120x gap, so the cost is
# somewhere these timings do not show. One RUN per phase makes buildkit print
# a separate DONE line for each, and those stream to the job log as they
# complete — so the breakdown survives even when the job is killed partway,
# which is currently how it ends. See docs projects/ci-builds-starve-kubelet.md.
#
# `--skip-build-dependencies` stops the backend build from rebuilding the app.
# `backend` depends on `app` via `link:../app`, so `yarn build:backend` walks
# into the frontend and rebuilds it ("Building app separately because it is a
# bundled package"). The flag skips the rebuild and still packages the app's
# existing dist: verified locally, the resulting bundle.tar.gz carries all 771
# packages/app/dist files including index.html and the static chunks.
RUN yarn tsc

RUN yarn workspace app build

RUN yarn workspace backend build --skip-build-dependencies

RUN mkdir -p packages/backend/dist/skeleton packages/backend/dist/bundle && \
    tar xzf packages/backend/dist/skeleton.tar.gz -C packages/backend/dist/skeleton && \
    tar xzf packages/backend/dist/bundle.tar.gz -C packages/backend/dist/bundle

# Stage 3 — prod-deps: production dependencies, resolved where a toolchain exists.
#
# `yarn workspaces focus --all --production` compiles native modules when no
# prebuilt binary matches the platform. On arm64 no prebuilds are published for
# better-sqlite3, keytar or cpu-features, so yarn falls back to node-gyp, which
# needs python3 + g++ + make. The runtime base has none of them:
#
#   $ docker run --rm node:24-trixie-slim sh -c 'command -v python3 g++ make cc'
#   python3 MISSING / g++ MISSING / make MISSING / cc MISSING
#
# This is INVISIBLE ON amd64. There, prebuilds exist and nothing is ever
# compiled — a local `docker build` passes clean while CI fails, which is
# exactly what happened: zero "must be built" lines locally, three
# "couldn't be built successfully" on arm64.
#
# The build stage above already compiles these same modules on arm64 with this
# toolchain, so installing it here is known-sufficient rather than hopeful.
# Keeping the install in its own stage means the compiler never reaches the
# shipped image.
FROM node:26-trixie-slim@sha256:a74d637856659a6f5bb7e8e815a0c9c0be1901711ae0d0279c1e8a53e8d0c27e AS prod-deps
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update && \
    apt-get install -y --no-install-recommends python3 g++ build-essential libsqlite3-dev

# node:26 no longer ships a `yarn` command (the node image dropped corepack), so
# provide one that runs the release vendored in the repo. The path is read from
# .yarnrc.yml so a Renovate yarn bump keeps working.
RUN <<'EOT'
cat > /usr/local/bin/yarn <<'EOS'
#!/bin/sh
exec node "/app/$(sed -n 's/^yarnPath: *//p' /app/.yarnrc.yml)" "$@"
EOS
chmod +x /usr/local/bin/yarn
EOT

# Same ownership fix as the build stage — this stage mounts the same cache.
RUN mkdir -p /home/node/.yarn/berry/cache && chown -R node:node /home/node/.yarn

USER node
WORKDIR /app

COPY --from=build --chown=node:node /app/.yarn ./.yarn
COPY --from=build --chown=node:node /app/.yarnrc.yml ./
COPY --from=build --chown=node:node /app/yarn.lock /app/package.json ./
COPY --from=build --chown=node:node /app/packages/backend/dist/skeleton/ ./

RUN --mount=type=cache,target=/home/node/.yarn/berry/cache,sharing=locked,uid=1000,gid=1000 \
    yarn workspaces focus --all --production

# Drop ssh2's test fixtures before they reach the runtime stage.
#
# ssh2 ships test/fixtures/id_rsa, a PUBLIC dummy key that every install of the
# package carries. trufflehog's image scan reports it as a **verified**
# PrivateKey and fails the build with exit 183. "Verified" is doing something
# unintuitive here: the key is not ours and never was, but someone registered
# that well-known public key on their own GitHub account, so trufflehog's
# verifier gets a live hit. `--only-verified` therefore does NOT filter it —
# which is worth remembering, because it means verified != "a real secret of
# ours".
#
# ssh2 arrives transitively (nothing here imports it directly) and its test
# directory is never read at runtime, so removing it is safe and also trims the
# image. Scoped by -path rather than `rm -rf node_modules/ssh2/test` so nested
# copies under another package's node_modules are caught too.
#
# This is narrow on purpose. A blanket sweep of every test/ directory in
# node_modules would pre-empt the next package that ships a fixture key, but a
# few packages do load files from those paths, and that is not verifiable
# without booting the app. If a second fixture ever trips this, the durable fix
# is path-exclusion support in the shared docker-build-check scan rather than a
# growing list here.
RUN find node_modules -type d -path '*/ssh2/test' -prune -exec rm -rf {} +

# Stage 4 — runtime: the compiled result, without the compiler.
FROM node:26-trixie-slim@sha256:a74d637856659a6f5bb7e8e815a0c9c0be1901711ae0d0279c1e8a53e8d0c27e
# No apt packages are installed here on purpose. This stage used to install libsqlite3-dev, which
# dragged in libc6-dev and linux-libc-dev (kernel headers) and with them ~48 scanner
# findings, one CRITICAL. Nothing at runtime uses it: better-sqlite3 compiles its own
# bundled SQLite (no link against the system libsqlite3; checked with ldd), and
# production runs on postgres anyway. The compiler and -dev packages stay in the
# build and prod-deps stages above.
#
# `upgrade` only refreshes what the base image already carries (no new packages, so
# none of the -dev set comes back): it picks up Debian security fixes published since
# the node tag was built. Renovate's digest pin rebuilds this image when the tag is
# refreshed; this covers the gap where the tag lags the Debian repos.
RUN apt-get update && \
    apt-get upgrade -y --no-install-recommends && \
    rm -rf /var/lib/apt/lists/*

USER node
WORKDIR /app

# /app from prod-deps carries node_modules, .yarn, .yarnrc.yml, the lockfile
# and the backend skeleton — everything the focus install produced.
COPY --from=prod-deps --chown=node:node /app ./
COPY --from=build --chown=node:node /app/packages/backend/dist/bundle/ ./
# app-config.yaml only. There is no app-config.production.yaml in this repo any
# more -- production config is a ConfigMap in docker-apps
# (apps/backstage/config.yaml), mounted at /etc/backstage/config. The glob is
# gone with it so a stray app-config.*.yaml cannot be shipped by accident.
COPY --chown=node:node app-config.yaml ./
# OpenTelemetry, loaded before the backend (see CMD). It starts the SDK only when OTEL_EXPORTER_OTLP_ENDPOINT is set, so
# the image still runs without a collector. It sits at the root of /app, beside node_modules, where its requires resolve.
COPY --from=build --chown=node:node /app/packages/backend/src/instrumentation.js ./
# No catalog-info.yaml. It used to be copied in and loaded as a file location;
# the GitHub discovery provider now reads it straight from the repo like every
# other repo's, so shipping a second copy in the image would emit the same
# entityRefs twice and the catalog would reject one of them.

ENV NODE_ENV=production
EXPOSE 7007
# Two configs, in precedence order -- later --config wins.
#
# The second is NOT in this image: docker-apps mounts it from the
# backstage-config ConfigMap. Production config lives there so changing it is a
# Flux sync and a restart instead of a rebuild, a release and a pin bump.
#
# That makes the mount a HARD requirement -- without it the backend exits at
# startup on a missing config file. Deliberate. An entrypoint that added the
# flag only when the file existed would be worse than a crash: printing the
# merged config with it absent gives app.baseUrl=localhost:3000 and
# better-sqlite3 from the scaffold defaults, so the pod would start, serve the
# wrong URLs and write to a local sqlite file instead of postgres.
CMD ["node", "--require", "./instrumentation.js", "packages/backend", \
     "--config", "app-config.yaml", \
     "--config", "/etc/backstage/config/app-config.production.yaml"]
