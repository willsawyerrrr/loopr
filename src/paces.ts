import { parseSteps, stepPhrase, type Step } from "./workout.js";

export interface LearnedPace {
  /** Lowercased. */
  phrase: string;
  minPerKm: number;
  /** Runs the pace was pooled from. */
  runs: number;
}

export interface LearnPacesInput {
  /** Completed-event notes, newest first. */
  completed: string[];
  /** Planned-event notes. */
  upcoming: string[];
  /** Configured pace phrase (lowercased) → minutes per km. */
  paces: Record<string, number>;
}

export interface LearnPacesResult {
  learned: LearnedPace[];
  /** Phrases in `upcoming` with neither a configured nor a learned pace. */
  missing: string[];
}

interface Lap {
  km: number;
  /** `null` when the lap shows no usable pace. */
  minPerKm: number | null;
}

/** Distance covered and time taken, summed over laps. */
interface Total {
  km: number;
  minutes: number;
}

/** Most recent runs pooled into each phrase's pace. */
const MAX_RUNS = 3;
/** Laps are rounded to 0.01 km, so each is off by up to half that. */
const LAP_ROUNDING_KM = 0.005;
/** Absorbs floating-point error at a tolerance's edge. */
const EPSILON = 1e-9;

const SECTION = /^\W*(summary|description|laps|pbs)\s*:\s*$/i;
const FOOTER = /view in the runna app/i;
const LAP = /^\W*(\d+(?:\.\d+)?)\s*km\b(?:\s*@\s*(\d+):(\d{2})\s*\/\s*km\b)?/i;

/** Splits a completed event's notes into its description text and laps. */
function parseCompleted(notes: string): { description: string; laps: Lap[] } {
  const description: string[] = [];
  const laps: Lap[] = [];
  let section: string | null = null;
  for (const line of notes.split(/\r?\n/).map((l) => l.trim())) {
    const heading = line.match(SECTION);
    if (heading) {
      section = heading[1]!.toLowerCase();
    } else if (FOOTER.test(line)) {
      section = null;
    } else if (section === "description") {
      description.push(line);
    } else if (section === "laps") {
      const lap = line.match(LAP);
      if (!lap) continue;
      laps.push({
        km: Number(lap[1]),
        minPerKm: lap[2] ? Number(lap[2]) + Number(lap[3]) / 60 : null,
      });
    }
  }
  return { description: description.join("\n"), laps };
}

/** Yields steps in the order they are run: each block in full, `reps` times. */
function* inRunOrder(steps: Step[]): Generator<Step> {
  for (let start = 0; start < steps.length;) {
    const { block, reps } = steps[start]!;
    let end = start;
    while (steps[end]?.block === block) end++;
    for (let r = 0; r < reps; r++) yield* steps.slice(start, end);
    start = end;
  }
}

/** The lap's distance and time when it is close to the step's plan, else `null`. */
function acceptLap(quantity: NonNullable<Step["quantity"]>, lap: Lap): Total | null {
  const { km, minPerKm } = lap;
  if (km <= 0 || !minPerKm) return null;
  const minutes = km * minPerKm;
  if ("meters" in quantity) {
    const planned = quantity.meters / 1000;
    const tolerance = Math.max(0.02, 0.05 * planned);
    return Math.abs(km - planned) <= tolerance + EPSILON ? { km, minutes } : null;
  }
  const planned = quantity.seconds / 60;
  const tolerance = 0.15 * planned + LAP_ROUNDING_KM * minPerKm;
  return Math.abs(minutes - planned) <= tolerance + EPSILON ? { km, minutes } : null;
}

/**
 * Totals one completed run's accepted laps per phrase. Empty when the run has
 * no steps or laps, or when fewer than half of its paired laps are close to
 * plan, which means the laps and steps are misaligned.
 */
function runTotals(notes: string, paces: Record<string, number>): Map<string, Total> {
  const { description, laps } = parseCompleted(notes);
  const steps = parseSteps(description, { bareTitle: false }).filter((s) => s.quantity);
  const totals = new Map<string, Total>();
  let paired = 0;
  let accepted = 0;
  if (laps.length === 0) return totals;
  for (const step of inRunOrder(steps)) {
    const lap = acceptLap(step.quantity!, laps[paired]!);
    paired++;
    if (lap) {
      accepted++;
      const phrase = stepPhrase(step.text, paces);
      if (phrase !== null) {
        const total = totals.get(phrase) ?? { km: 0, minutes: 0 };
        totals.set(phrase, {
          km: total.km + lap.km,
          minutes: total.minutes + lap.minutes,
        });
      }
    }
    if (paired === laps.length) break;
  }
  return accepted * 2 < paired ? new Map() : totals;
}

/**
 * Learns each phrase's pace from the laps of completed runs — total time over
 * total distance across its `MAX_RUNS` most recent runs — and lists the phrases
 * in upcoming workouts that still have none.
 */
export function learnPaces({
  completed,
  upcoming,
  paces,
}: LearnPacesInput): LearnPacesResult {
  const pooled = new Map<string, Total & { runs: number }>();
  for (const notes of completed) {
    for (const [phrase, total] of runTotals(notes, paces)) {
      const pool = pooled.get(phrase) ?? { km: 0, minutes: 0, runs: 0 };
      if (pool.runs === MAX_RUNS) continue;
      pooled.set(phrase, {
        km: pool.km + total.km,
        minutes: pool.minutes + total.minutes,
        runs: pool.runs + 1,
      });
    }
  }
  const learned = [...pooled].map(([phrase, { km, minutes, runs }]) => ({
    phrase,
    minPerKm: Math.round((minutes / km) * 100) / 100,
    runs,
  }));

  const known = {
    ...paces,
    ...Object.fromEntries(learned.map((l) => [l.phrase, l.minPerKm])),
  };
  const missing = new Set<string>();
  for (const notes of upcoming) {
    for (const step of parseSteps(notes)) {
      const phrase = step.quantity ? stepPhrase(step.text, known) : null;
      if (phrase !== null && !Object.hasOwn(known, phrase)) missing.add(phrase);
    }
  }
  return { learned, missing: [...missing] };
}
