// OpenTelemetry for the backend: traces, metrics and logs over OTLP/HTTP.
//
// Loaded before anything else with `node --require ./instrumentation.js` (see the Dockerfile CMD), because the
// instrumentations patch http, express and undici when those modules load. Logs are not patched here: Backstage's root
// logger is not winston, so otelRootLogger.ts sends them through the Logs API, which this SDK serves. It does nothing unless
// OTEL_EXPORTER_OTLP_ENDPOINT is set, so `yarn start` on a laptop stays quiet. The exporters read the endpoint
// (and OTEL_SERVICE_NAME, OTEL_RESOURCE_ATTRIBUTES) from the environment.
const { isMainThread } = require('node:worker_threads');

if (isMainThread && process.env.OTEL_EXPORTER_OTLP_ENDPOINT) {
  const { NodeSDK } = require('@opentelemetry/sdk-node');
  const {
    OTLPTraceExporter,
  } = require('@opentelemetry/exporter-trace-otlp-http');
  const {
    OTLPMetricExporter,
  } = require('@opentelemetry/exporter-metrics-otlp-http');
  const { OTLPLogExporter } = require('@opentelemetry/exporter-logs-otlp-http');
  const {
    PeriodicExportingMetricReader,
  } = require('@opentelemetry/sdk-metrics');
  const { BatchLogRecordProcessor } = require('@opentelemetry/sdk-logs');
  const {
    HttpInstrumentation,
  } = require('@opentelemetry/instrumentation-http');
  const {
    ExpressInstrumentation,
  } = require('@opentelemetry/instrumentation-express');
  const {
    RuntimeNodeInstrumentation,
  } = require('@opentelemetry/instrumentation-runtime-node');
  const {
    UndiciInstrumentation,
  } = require('@opentelemetry/instrumentation-undici');
  const {
    AlwaysOnSampler,
    ParentBasedSampler,
    SamplingDecision,
  } = require('@opentelemetry/sdk-trace-base');

  // The catalog opens a span for every pass of its processing loop and for every entity it processes, stage and step:
  // about a hundred a minute for four idle entities. Its metrics (catalog.processing.*, catalog.stitching.*) cover the
  // same ground, so these are not recorded; what they would have parented is dropped with them.
  const DROPPED_SPANS = new Set([
    'TaskPipelineLoop',
    'ProcessingRun',
    'ProcessingStage',
    'ProcessingStep',
  ]);
  const inner = new ParentBasedSampler({ root: new AlwaysOnSampler() });
  const sampler = {
    shouldSample(context, traceId, spanName, spanKind, attributes, links) {
      if (DROPPED_SPANS.has(spanName)) {
        return { decision: SamplingDecision.NOT_RECORD };
      }
      return inner.shouldSample(
        context,
        traceId,
        spanName,
        spanKind,
        attributes,
        links,
      );
    },
    toString: () => 'DropCatalogProcessingSpans',
  };

  const sdk = new NodeSDK({
    serviceName: process.env.OTEL_SERVICE_NAME || 'backstage',
    traceExporter: new OTLPTraceExporter(),
    sampler,
    metricReaders: [
      new PeriodicExportingMetricReader({
        exporter: new OTLPMetricExporter(),
        exportIntervalMillis: 60000,
      }),
    ],
    logRecordProcessors: [
      new BatchLogRecordProcessor({ exporter: new OTLPLogExporter() }),
    ],
    instrumentations: [
      new HttpInstrumentation({
        // The kubelet probes the health endpoints every few seconds; a span for each would be most of the volume.
        ignoreIncomingRequestHook: req =>
          (req.url || '').startsWith('/.backstage/health/'),
      }),
      // Without this every middleware and router layer is a span of its own (eight per request). The route still
      // reaches the server span as http.route, which the collector's span metrics use.
      new ExpressInstrumentation({
        ignoreLayersType: ['middleware', 'router', 'request_handler'],
      }),
      new RuntimeNodeInstrumentation(),
      new UndiciInstrumentation(),
    ],
  });

  sdk.start();
  process.on('SIGTERM', () => {
    sdk.shutdown().finally(() => process.exit(0));
  });
}
