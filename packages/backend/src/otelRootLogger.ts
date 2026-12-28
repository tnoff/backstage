import { Writable } from 'node:stream';
import {
  coreServices,
  createServiceFactory,
} from '@backstage/backend-plugin-api';
import { createConfigSecretEnumerator } from '@backstage/backend-defaults/rootConfig';
import { DefaultRootLoggerService } from '@backstage/backend-defaults/rootLogger';
import { AnyValue, logs, SeverityNumber } from '@opentelemetry/api';

/**
 * The root logger, with every record also sent to OpenTelemetry.
 *
 * Backstage's own root logger (the default factory) writes JSON lines to stdout and nothing else, and the pod's stdout
 * is not collected. This is the default factory's configuration (`backend.logger.level`, `meta`, `overrides`,
 * `redactAllowlist`) and redaction, with two output streams: stdout as before, and the OpenTelemetry Logs API (in
 * `@opentelemetry/api` since 1.10; the separate `@opentelemetry/api-logs` package has a registry of its own that the SDK does
 * not fill, so records sent through it go nowhere). With no
 * SDK registered (a laptop, or OTEL_EXPORTER_OTLP_ENDPOINT unset, see instrumentation.js) the API is a no-op.
 *
 * The OpenTelemetry record is built from the formatted line, not from the fields: the redacter rewrites the line only,
 * so a secret in a field would otherwise go out. The Logs API takes the trace and span of the active context, so a
 * record logged inside a request carries that request's trace id.
 */

// Winston's symbol for the formatted line (`triple-beam`'s MESSAGE), which the root logger sets on each entry.
const MESSAGE = Symbol.for('message');

const SEVERITY: Record<string, SeverityNumber> = {
  error: SeverityNumber.ERROR,
  warn: SeverityNumber.WARN,
  info: SeverityNumber.INFO,
  http: SeverityNumber.INFO,
  verbose: SeverityNumber.DEBUG,
  debug: SeverityNumber.DEBUG,
  silly: SeverityNumber.TRACE,
};

const SKIPPED_FIELDS = new Set(['message', 'level', 'timestamp']);

function toAttributes(
  fields: Record<string, unknown>,
): Record<string, AnyValue> {
  const attributes: Record<string, AnyValue> = {};
  for (const [key, value] of Object.entries(fields)) {
    if (SKIPPED_FIELDS.has(key) || value === undefined || value === null) {
      continue;
    }
    attributes[key] =
      typeof value === 'string' ||
      typeof value === 'number' ||
      typeof value === 'boolean'
        ? value
        : JSON.stringify(value);
  }
  return attributes;
}

function stdoutTransport(): Writable {
  return new Writable({
    objectMode: true,
    write(info, _encoding, callback) {
      process.stdout.write(`${info[MESSAGE]}\n`);
      callback();
    },
  });
}

function otelTransport(): Writable {
  const logger = logs.getLogger('backstage-root-logger');
  return new Writable({
    objectMode: true,
    write(info, _encoding, callback) {
      try {
        const line = String(info[MESSAGE]);
        let fields: Record<string, unknown> = {};
        try {
          fields = JSON.parse(line);
        } catch {
          // Not the JSON format (development colors): send the line as it is.
          fields = { message: line };
        }
        const level = String(info.level).replace(/\u001b\[\d+m/g, '');
        logger.emit({
          severityNumber: SEVERITY[level] ?? SeverityNumber.INFO,
          severityText: level,
          body: String(fields.message ?? ''),
          attributes: toAttributes(fields),
          timestamp:
            typeof fields.timestamp === 'string'
              ? new Date(fields.timestamp)
              : undefined,
        });
      } catch {
        // Logging must never break the logger.
      }
      callback();
    },
  });
}

export const otelRootLogger = createServiceFactory({
  service: coreServices.rootLogger,
  deps: { config: coreServices.rootConfig },
  async factory({ config }) {
    const loggerConfig = () => ({
      overrides: (
        config.getOptionalConfigArray('backend.logger.overrides') ?? []
      ).map(override => ({
        matchers: override.getConfig('matchers').get() as Record<
          string,
          string
        >,
        level: override.getString('level'),
      })),
      allowlist: new Set(
        (
          config.getOptionalStringArray('backend.logger.redactAllowlist') ?? []
        ).map(a => a.trim()),
      ),
    });

    const logger = DefaultRootLoggerService.create({
      meta: {
        service: 'backstage',
        ...(config.getOptionalConfig('backend.logger.meta')?.get() ?? {}),
      },
      level: config.getOptionalString('backend.logger.level'),
      transports: [stdoutTransport(), otelTransport()],
    });

    const secretEnumerator = await createConfigSecretEnumerator({ logger });
    const addRedactions = () => {
      const { allowlist } = loggerConfig();
      logger.addRedactions(
        [...secretEnumerator(config)].filter(s => !allowlist.has(s.trim())),
      );
    };
    addRedactions();
    config.subscribe?.(addRedactions);

    logger.setLevelOverrides(loggerConfig().overrides);
    config.subscribe?.(() =>
      logger.setLevelOverrides(loggerConfig().overrides),
    );

    return logger;
  },
});
