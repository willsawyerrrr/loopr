import {
  context,
  logs,
  propagation,
  ROOT_CONTEXT,
  SeverityNumber,
  SpanKind,
  SpanStatusCode,
  trace,
  type Attributes,
  type TextMapGetter,
} from "@opentelemetry/api";
import { AsyncLocalStorageContextManager } from "@opentelemetry/context-async-hooks";
import { W3CTraceContextPropagator } from "@opentelemetry/core";
import { OTLPLogExporter } from "@opentelemetry/exporter-logs-otlp-proto";
import { OTLPTraceExporter } from "@opentelemetry/exporter-trace-otlp-proto";
import { resourceFromAttributes } from "@opentelemetry/resources";
import { BatchLogRecordProcessor, LoggerProvider } from "@opentelemetry/sdk-logs";
import { BatchSpanProcessor, TracerProvider } from "@opentelemetry/sdk-trace";
import {
  ATTR_SERVICE_NAME,
  ATTR_SERVICE_VERSION,
} from "@opentelemetry/semantic-conventions";
import { waitUntil } from "@vercel/functions";

type Handler = (request: Request) => Promise<Response>;

/** Flushes both providers; `null` when `OTEL_EXPORTER_OTLP_ENDPOINT` is unset. */
const flush = ((): (() => Promise<void>) | null => {
  if (!process.env["OTEL_EXPORTER_OTLP_ENDPOINT"]) return null;
  const resource = resourceFromAttributes({
    "service.namespace": "loopr",
    [ATTR_SERVICE_NAME]: "api",
    "deployment.environment": process.env["VERCEL_ENV"] ?? "development",
    "deployment.environment.name": process.env["VERCEL_ENV"] ?? "development",
    ...(process.env["VERCEL_GIT_COMMIT_SHA"]
      ? { [ATTR_SERVICE_VERSION]: process.env["VERCEL_GIT_COMMIT_SHA"] }
      : {}),
  });
  const tracerProvider = new TracerProvider({
    resource,
    spanProcessors: [new BatchSpanProcessor({ exporter: new OTLPTraceExporter() })],
  });
  const loggerProvider = new LoggerProvider({
    resource,
    processors: [new BatchLogRecordProcessor({ exporter: new OTLPLogExporter() })],
  });
  context.setGlobalContextManager(new AsyncLocalStorageContextManager().enable());
  propagation.setGlobalPropagator(new W3CTraceContextPropagator());
  trace.setGlobalTracerProvider(tracerProvider);
  logs.setGlobalLoggerProvider(loggerProvider);
  return async () => {
    await Promise.all([tracerProvider.forceFlush(), loggerProvider.forceFlush()]).catch(
      () => {},
    );
  };
})();

const tracer = trace.getTracer("loopr-api");
const otelLogger = logs.getLogger("loopr-api");

function emit(severityNumber: SeverityNumber, severityText: string) {
  return (body: string, attributes?: Attributes): void =>
    otelLogger.emit({
      severityNumber,
      severityText,
      body,
      attributes,
      context: context.active(),
    });
}

/** Logger whose records carry the active trace and span IDs. */
export const log = {
  info: emit(SeverityNumber.INFO, "INFO"),
  warn: emit(SeverityNumber.WARN, "WARN"),
  error: emit(SeverityNumber.ERROR, "ERROR"),
};

const headerGetter: TextMapGetter<Headers> = {
  get: (headers, key) => headers.get(key) ?? undefined,
  keys: (headers) => [...headers.keys()],
};

/** Runs `fn` in a client span under the active context, recording a thrown error on it. */
export function withSpan<T>(
  name: string,
  attributes: Attributes,
  fn: () => Promise<T>,
): Promise<T> {
  return tracer.startActiveSpan(
    name,
    { kind: SpanKind.CLIENT, attributes },
    async (span) => {
      try {
        return await fn();
      } catch (err) {
        span.recordException(err as Error);
        span.setStatus({ code: SpanStatusCode.ERROR });
        throw err;
      } finally {
        span.end();
      }
    },
  );
}

/**
 * Wraps `handler` in a server span continuing any incoming `traceparent`, logs
 * one `request completed` record per request (method, route, status and
 * duration; never the query, headers or body), and flushes telemetry with
 * `waitUntil` once the response is ready. Returns `handler` unchanged when
 * telemetry is off.
 */
export function withTelemetry(handler: Handler): Handler {
  if (!flush) return handler;
  const exportFlush = flush;
  return (request) => {
    const path = new URL(request.url).pathname;
    const parent = propagation.extract(ROOT_CONTEXT, request.headers, headerGetter);
    return tracer.startActiveSpan(
      `${request.method} ${path}`,
      {
        kind: SpanKind.SERVER,
        attributes: { "http.request.method": request.method, "http.route": path },
      },
      parent,
      async (span) => {
        const start = performance.now();
        let status = 500;
        try {
          const response = await handler(request);
          status = response.status;
          span.setAttribute("http.response.status_code", status);
          if (status >= 500) span.setStatus({ code: SpanStatusCode.ERROR });
          return response;
        } catch (err) {
          span.recordException(err as Error);
          span.setStatus({ code: SpanStatusCode.ERROR });
          throw err;
        } finally {
          const level = status >= 500 ? "error" : status >= 400 ? "warn" : "info";
          log[level]("request completed", {
            "http.request.method": request.method,
            "http.route": path,
            "http.response.status_code": status,
            duration_ms: Math.round(performance.now() - start),
          });
          span.end();
          waitUntil(exportFlush());
        }
      },
    );
  };
}
