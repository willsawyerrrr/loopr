import { learnPaces } from "../src/paces.js";
import { log, withTelemetry } from "../src/telemetry.js";

const MAX_NOTES = 500;
const MAX_NOTE_LENGTH = 10_000;
const MAX_PACES = 200;

const badRequest = (error: string): Response => Response.json({ error }, { status: 400 });

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

function parseNotes(value: unknown): string[] | null {
  return Array.isArray(value) &&
    value.length <= MAX_NOTES &&
    value.every((n) => typeof n === "string" && n.length <= MAX_NOTE_LENGTH)
    ? value
    : null;
}

const invalidNotes = (field: string): Response =>
  badRequest(
    `\`${field}\` must be an array of at most ${MAX_NOTES} strings of at most ${MAX_NOTE_LENGTH} characters`,
  );

/** Lowercases phrases and drops blank ones and unusable paces. `{}` when absent, `null` when malformed. */
function parsePaces(value: unknown): Record<string, number> | null {
  if (value === undefined || value === null) return {};
  if (!isObject(value)) return null;
  const entries = Object.entries(value);
  if (entries.length > MAX_PACES) return null;
  return Object.fromEntries(
    entries
      .filter(
        (entry): entry is [string, number] =>
          entry[0].trim() !== "" &&
          typeof entry[1] === "number" &&
          Number.isFinite(entry[1]) &&
          entry[1] > 0,
      )
      .map(([phrase, pace]) => [phrase.toLowerCase(), pace]),
  );
}

export const POST = withTelemetry(async (request) => {
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return badRequest("Invalid JSON body");
  }
  if (!isObject(body)) return badRequest("Invalid JSON body");

  const completed = parseNotes(body["completed"]);
  if (!completed) return invalidNotes("completed");
  const upcoming = parseNotes(body["upcoming"]);
  if (!upcoming) return invalidNotes("upcoming");
  const paces = parsePaces(body["paces"]);
  if (!paces) {
    return badRequest(
      `\`paces\` must be an object of at most ${MAX_PACES} phrases to minutes per km`,
    );
  }

  const result = learnPaces({ completed, upcoming, paces });
  log.info("Paces learned", {
    "paces.completed": completed.length,
    "paces.upcoming": upcoming.length,
    "paces.learned": result.learned.length,
    "paces.missing": result.missing.length,
  });
  return Response.json(result);
});
