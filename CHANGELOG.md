# Changelog

All notable changes to this project are documented here.

Entries are assembled from `changelog.d/` fragments by CI — do not edit this
file directly.
## [0.0.28] - 2027-01-01

### Changed

- chore(deps): lock file maintenance

## [0.0.27] - 2027-01-01

### Changed

- Run `apt-get upgrade` in the runtime stage so Debian security fixes published after the node tag was built are included.

## [0.0.26] - 2027-01-01

### Changed

- fix: drop libsqlite3-dev from the runtime image (clears linux-libc-dev scanner findings)

## [0.0.25] - 2026-12-30

### Changed

- chore(deps): lock file maintenance

## [0.0.24] - 2026-12-29

### Changed

- chore(deps): lock file maintenance

## [0.0.23] - 2026-12-28

### Changed

- fix: export Backstage's duration histograms (catalog, scheduler tasks) with second-scale buckets so p95 is meaningful

## [0.0.22] - 2026-12-28

### Changed

- feat: export traces, metrics and logs over OpenTelemetry (OTLP) when OTEL_EXPORTER_OTLP_ENDPOINT is set

## [0.0.21] - 2026-12-26

### Changed

- fix(deps): update npm dependencies

## [0.0.20] - 2026-12-16

### Changed

- fix(deps): update backstage monorepo

## [0.0.19] - 2026-12-16

### Changed

- chore(deps): update npm dependencies

## [0.0.18] - 2026-12-09

### Changed

- chore(deps): update npm dependencies

## [0.0.17] - 2026-12-03

### Changed

- chore(deps): update backstage monorepo

## [0.0.16] - 2026-12-03

### Changed

- fix(deps): update npm dependencies

## [0.0.15] - 2026-11-18

### Changed

- chore(deps): update npm dependencies

## [0.0.14] - 2026-11-11

### Changed

- chore(deps): update npm dependencies

## [0.0.13] - 2026-11-07

### Changed

- Bumped @backstage-community/plugin-catalog-backend-module-annotate-scm-slug to ^0.8.0

## [0.0.12] - 2026-11-04

### Changed

- Bumped @backstage/plugin-techdocs-backend to v2.4.1

## [0.0.11] - 2026-11-04

### Changed

- chore(deps): update node.js to v26

## [0.0.10] - 2026-10-28

### Changed

- chore(deps): update node.js to v26

## [0.0.9] - 2026-10-28

### Changed

- chore(deps): update backstage monorepo

## [0.0.8] - 2026-10-21

### Changed

- chore(deps): update npm dependencies

## [0.0.7] - 2026-10-21

### Changed

- fix(deps): update backstage monorepo

## [0.0.6] - 2026-10-14

### Changed

- chore(deps): update npm dependencies

## [0.0.5] - 2026-10-06

### Changed

- fix(deps): update npm dependencies (major)

## [0.0.4] - 2026-10-06

### Changed

- Bumped @backstage/plugin-catalog-backend to v4

## [0.0.3] - 2026-10-05

### Changed

- fix(deps): update backstage monorepo

## [0.0.2] - 2026-10-05

### Changed

- chore(deps): update npm dependencies

## [0.0.1] - 2026-09-05

### Changed

- Scaffolded the Backstage app (`@backstage/create-app` 0.9.1) and wired it to the standard CI templates: buildkit build-check on MRs, arm64 image push to OCIR on main, trufflehog, renovate, and the changelog/version flow.

