import { mergePaces } from "../src/config.js";
import { RouteParseError, workoutDistance } from "../src/route.js";
import { log, withTelemetry } from "../src/telemetry.js";

const badRequest = (error: string): Response => Response.json({ error }, { status: 400 });

export const POST = withTelemetry(async (request) => {
  let body: Record<string, unknown> | null;
  try {
    body = (await request.json()) as Record<string, unknown> | null;
  } catch {
    return badRequest("Invalid JSON body");
  }
  const workout = body?.["workout"];
  if (typeof workout !== "string" || workout.trim() === "") {
    return badRequest("`workout` must be a non-empty string");
  }
  const runPace = body?.["runPace"];

  try {
    const result = workoutDistance(
      workout,
      mergePaces(body?.["paces"]),
      typeof runPace === "number" && Number.isFinite(runPace) && runPace > 0
        ? runPace
        : undefined,
    );
    log.info("Workout distance read", {
      "route.target_km": result.targetDistanceKm,
      "route.checksum_ok": result.checksum.ok,
      "route.warnings": result.warnings.length,
    });
    return Response.json(result);
  } catch (err) {
    if (!(err instanceof RouteParseError)) throw err;
    log.warn("Workout distance rejected", { "exception.message": String(err) });
    return Response.json({ error: err.message, detail: err.detail }, { status: 422 });
  }
});
