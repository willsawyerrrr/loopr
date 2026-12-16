import { context, logs, propagation, trace } from "@opentelemetry/api";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const flushes: Promise<unknown>[] = [];
vi.mock("@vercel/functions", () => ({
  waitUntil: (promise: Promise<unknown>) => flushes.push(promise),
}));

const TRACE_ID = "0af7651916cd43dd8448eb211c80319c";
const received: { path: string; body: string }[] = [];
let server: Server;
let endpoint: string;

beforeAll(async () => {
  server = createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on("data", (c: Buffer) => chunks.push(c));
    req.on("end", () => {
      received.push({
        path: req.url ?? "",
        body: Buffer.concat(chunks).toString("latin1"),
      });
      res.end();
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  endpoint = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

afterAll(() => {
  server.close();
  vi.unstubAllEnvs();
});

beforeEach(() => {
  flushes.length = 0;
  received.length = 0;
  vi.resetModules();
  for (const api of [context, logs, propagation, trace]) api.disable();
});

const ok = async (): Promise<Response> => new Response("ok");

describe("withTelemetry", () => {
  it("returns the handler unchanged when no endpoint is configured", async () => {
    vi.stubEnv("OTEL_EXPORTER_OTLP_ENDPOINT", "");
    const { withTelemetry } = await import("../src/telemetry.js");
    expect(withTelemetry(ok)).toBe(ok);
  });

  it("exports a span continuing `traceparent` and a correlated log, flushed via `waitUntil`", async () => {
    vi.stubEnv("OTEL_EXPORTER_OTLP_ENDPOINT", endpoint);
    const { log, withTelemetry } = await import("../src/telemetry.js");
    const handler = withTelemetry(async () => {
      log.info("hello");
      return new Response("ok", { status: 201 });
    });

    const response = await handler(
      new Request("https://loopr.test/api/route?id=secret-id", {
        headers: { traceparent: `00-${TRACE_ID}-b7ad6b7169203331-01` },
      }),
    );
    expect(response.status).toBe(201);
    expect(flushes).toHaveLength(1);
    await Promise.all(flushes);

    const traces = received.find((r) => r.path === "/v1/traces");
    const logs = received.find((r) => r.path === "/v1/logs");
    const traceIdBytes = Buffer.from(TRACE_ID, "hex").toString("latin1");
    expect(traces?.body).toContain("GET /api/route");
    expect(traces?.body).toContain(traceIdBytes);
    expect(logs?.body).toContain("hello");
    expect(logs?.body).toContain(traceIdBytes);
    expect(logs?.body).toContain("loopr");
    expect(logs?.body).toContain("request completed");
    expect(logs?.body).toContain("/api/route");
    expect(logs?.body).toContain("duration_ms");
    expect(logs?.body).not.toContain("secret-id");
  });

  it("logs a thrown error as a failed request", async () => {
    vi.stubEnv("OTEL_EXPORTER_OTLP_ENDPOINT", endpoint);
    const { withTelemetry } = await import("../src/telemetry.js");
    const handler = withTelemetry(async () => {
      throw new Error("boom");
    });

    await expect(handler(new Request("https://loopr.test/api/preview"))).rejects.toThrow(
      "boom",
    );
    await Promise.all(flushes);

    const logs = received.find((r) => r.path === "/v1/logs");
    expect(logs?.body).toContain("request completed");
    expect(logs?.body).toContain("ERROR");
  });
});
