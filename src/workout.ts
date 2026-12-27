import { DEFAULTS } from "./config.js";
import { formatPace } from "./pace-format.js";

export type Activity = "walk" | "run";

export interface Segment {
  activity: Activity;
  source: "duration" | "distance";
  /** Present when `source === "duration"`. */
  seconds?: number;
  /** Present when `source === "distance"`. */
  meters?: number;
  /** Resolved distance for this segment, in metres. */
  distanceMeters: number;
  /** min/km used to resolve this segment (duration→distance, and the checksum). */
  paceMinPerKm: number;
  /** Matched pace phrase, if any. */
  phrase?: string;
  /** Expansion factor already applied; always 1. */
  reps: number;
}

export interface ParsedWorkout {
  segments: Segment[];
  /** Σ `segment.distanceMeters`. */
  targetDistanceMeters: number;
  checksum: {
    /** Minutes from the header's `• NNm` (or `• NN-NNm` midpoint); `null` when absent. */
    statedMinutes: number | null;
    /** Kilometres from the header's `• NNkm`; `null` when absent. */
    statedKm: number | null;
    /** Σ durations + Σ (distance ÷ pace). */
    computedMinutes: number;
    /** `targetDistanceMeters / 1000`. */
    computedKm: number;
    /** Both stated values (when present) agree with the computed ones. */
    ok: boolean;
  };
  warnings: string[];
}

const WALK_FALLBACK_MIN_PER_KM = 11.0;

const IGNORE_PATTERNS: RegExp[] = [
  /view in the runna app/i,
  /^📊/,
  /^summary\b/i,
  /^distance:/i,
  /^time:/i,
  /^avg pace:/i,
  /^lap\b/i,
  /^no (?:faster|slower) than\b/i,
  /^aim (?:for|to)\b/i,
];

const SECTION_HEADER = /^(warm[-\s]?up|session|cool[-\s]?down)\s*:?\s*$/i;
const REPEAT_MARKER = /^(?:repeat\s*[x×]\s*(\d+)|(\d+)\s*reps?\s+of\b:?)/i;

const KM = /(\d+(?:\.\d+)?)\s*km\b/;
const METRES = /(\d+)\s*m\b/;
const MINUTES = /(\d+)\s*min(?:s|utes?)?\b/;
const SECONDS = /(\d+)\s*s\b/;
/** An explicit pace like `4:25/km` or `5:20 / km`. */
const PACE_SPEC = /(\d{1,2}):(\d{2})\s*\/?\s*km/;
/** Words marking a running segment even without a configured pace phrase. */
const RUN_CUES =
  /\b(?:run|running|jog|tempo|threshold|interval|intervals|reps?|strides?|trial|effort|fartlek|progression|pace|fast|hard|sprint|surge)\b/;

/** A bare workout-name line (`5km Time Trial`, `Easy Run`) — a title, not a segment. */
const TITLE_NAME =
  /\b(?:time trial|easy run|long run|tempo(?: run)?|intervals?|interval session|fartlek|recovery run|progression run|threshold(?: run)?|hill (?:repeats?|session)|race|parkrun|steady(?: run)?|continuous run|walk run)\b/i;
/** Markers that make a line a segment even if it also names a workout type. */
const SEGMENT_MARKERS = /\bat\b|walk|\brest\b|\bmins?\b|\bsecs?\b|\d\s*s\b/i;

/** Words that mark a pace phrase in a step without `at`, beyond `RUN_CUES`. */
const EFFORT_CUES =
  /\b(?:easy|steady|recovery|relaxed|comfortable|moderate|marathon|race)\b/;
/** Phrases too generic to name a pace: as a substring they would match most steps. */
const GENERIC_PHRASE = /^(?:run|running|pace|effort|reps?|intervals?)$/;

/** One comma-separated part of a workout line, before repeats are expanded. */
export interface Step {
  /** Trimmed source text, in its original case. */
  text: string;
  /** Planned distance or duration; `null` for a title, coaching note or cue. */
  quantity: { meters: number } | { seconds: number } | null;
  reps: number;
  /** Consecutive steps sharing a block repeat together, `reps` times. */
  block: number;
}

interface Classification {
  activity: Activity;
  paceMinPerKm: number;
  phrase?: string;
  /** false when the pace is a fallback guess, not configured or stated in the text. */
  paceKnown: boolean;
}

const isWalk = (part: string): boolean => /\bwalk|\brest\b/.test(part);

/** The longest configured run phrase that the lowercased `part` contains. */
function configuredRunPhrase(
  part: string,
  paces: Record<string, number>,
): string | undefined {
  return Object.keys(paces)
    .filter((k) => k !== "walking")
    .sort((a, b) => b.length - a.length)
    .find((k) => part.includes(k));
}

/**
 * The lowercased pace phrase of a step: `walking`, else the longest phrase in
 * `paces` it contains, else one extracted from its text (`3km at a tempo pace`
 * → `tempo pace`, `5km easy run` → `easy run`). `null` when the step states its
 * own pace or names none. An extracted phrase is always a substring of the
 * lowercased step, so `parseWorkout` resolves it once it is configured.
 */
export function stepPhrase(text: string, paces: Record<string, number>): string | null {
  const part = text.toLowerCase().trim();
  if (PACE_SPEC.test(part)) return null;
  if (isWalk(part)) return "walking";
  const configured = configuredRunPhrase(part, paces);
  if (configured !== undefined) return configured;

  const clean = (s: string): string =>
    s
      .replace(/^[\s\-–:;.]+/, "")
      .replace(/^(?:(?:of|at|an?|the)\s+)+/, "")
      .replace(/(?:\s+(?:for|of))?[\s\-–:;.]*$/, "");
  const usable = (s: string): boolean =>
    /[a-z]{3}/.test(s) && !/\d:\d{2}|\/\s*(?:km|mi)\b/.test(s) && !GENERIC_PHRASE.test(s);

  const at = part.match(/\sat\s+(.+)$/);
  if (at) {
    const phrase = clean(at[1]!.replace(/\s+for\s+\d.*$/, ""));
    if (usable(phrase)) return phrase;
  }
  const quantity =
    part.match(KM) ?? part.match(METRES) ?? part.match(MINUTES) ?? part.match(SECONDS);
  if (!quantity) return null;
  const start = quantity.index!;
  const candidates = [part.slice(start + quantity[0].length), part.slice(0, start)];
  return (
    candidates
      .map(clean)
      .find((s) => usable(s) && (RUN_CUES.test(s) || EFFORT_CUES.test(s))) ?? null
  );
}

function classify(
  part: string,
  paces: Record<string, number>,
  fallbackRunPaceMinPerKm: number,
  warnings: string[],
): Classification {
  const spec = part.match(PACE_SPEC);
  const specPace = spec ? parseInt(spec[1]!, 10) + parseInt(spec[2]!, 10) / 60 : null;

  if (isWalk(part)) {
    const configured = paces["walking"];
    if (configured === undefined && specPace == null) {
      warnings.push(
        `No "walking" pace configured; using ${formatPace(WALK_FALLBACK_MIN_PER_KM)} min/km`,
      );
    }
    return {
      activity: "walk",
      paceMinPerKm: specPace ?? configured ?? WALK_FALLBACK_MIN_PER_KM,
      phrase: "walking",
      paceKnown: specPace != null || configured != null,
    };
  }

  const phrase = configuredRunPhrase(part, paces);
  if (phrase) {
    return {
      activity: "run",
      paceMinPerKm: specPace ?? paces[phrase]!,
      phrase,
      paceKnown: true,
    };
  }

  if (specPace != null) {
    return { activity: "run", paceMinPerKm: specPace, paceKnown: true };
  }

  const label = RUN_CUES.test(part) ? "pace" : "activity or pace";
  warnings.push(
    `No configured ${label} for "${part.trim()}"; using fallback ${formatPace(fallbackRunPaceMinPerKm)} min/km`,
  );
  return { activity: "run", paceMinPerKm: fallbackRunPaceMinPerKm, paceKnown: false };
}

function parseQuantity(text: string): Step["quantity"] {
  const part = text.toLowerCase();
  const km = part.match(KM);
  if (km) return { meters: Math.round(parseFloat(km[1]!) * 1000) };
  const metres = part.match(METRES);
  if (metres) return { meters: parseInt(metres[1]!, 10) };
  const minutes = part.match(MINUTES);
  if (minutes) return { seconds: parseInt(minutes[1]!, 10) * 60 };
  const seconds = part.match(SECONDS);
  return seconds ? { seconds: parseInt(seconds[1]!, 10) } : null;
}

/**
 * Splits workout text into steps in source order. A `Type • … • …` first line
 * is a title and is skipped; so is a bare workout name (`5km Time Trial`)
 * unless `bareTitle` is false.
 */
export function parseSteps(text: string, opts?: { bareTitle?: boolean }): Step[] {
  const lines = text.split(/\r?\n/).map((l) => l.trim());
  const steps: Step[] = [];

  const header = lines.find((l) => l.length > 0) ?? "";
  // The first line is a title, not a segment, when it uses the `Type • … • …`
  // format, or names a workout type without reading like a segment.
  const isTitle =
    /\s•\s/.test(header) ||
    (opts?.bareTitle !== false &&
      TITLE_NAME.test(header) &&
      !SEGMENT_MARKERS.test(header));
  const headerLine = isTitle ? header : undefined;

  let pendingReps = 1;
  let inRepeat = false;
  let headerSeen = false;
  let block = 0;

  for (const line of lines) {
    if (line === "") {
      inRepeat = false;
      pendingReps = 1;
      continue;
    }
    if (!headerSeen && headerLine !== undefined && line === headerLine) {
      headerSeen = true;
      continue;
    }
    if (IGNORE_PATTERNS.some((re) => re.test(line))) continue;
    if (SECTION_HEADER.test(line)) {
      inRepeat = false;
      pendingReps = 1;
      continue;
    }

    const repeat = line.match(REPEAT_MARKER);
    if (repeat) {
      pendingReps = parseInt(repeat[1] ?? repeat[2]!, 10);
      inRepeat = true;
      block++;
      continue;
    }

    const isBullet = line.startsWith("•");
    const repeated = inRepeat && isBullet;
    if (!repeated) block++;

    for (const rawPart of line.replace(/^•\s*/, "").split(",")) {
      const part = rawPart.trim();
      if (!part) continue;
      steps.push({
        text: part,
        quantity: parseQuantity(part),
        reps: repeated ? pendingReps : 1,
        block,
      });
    }

    if (!isBullet) {
      inRepeat = false;
      pendingReps = 1;
    }
  }
  return steps;
}

export function parseWorkout(
  text: string,
  paces: Record<string, number>,
  opts?: { fallbackRunPaceMinPerKm?: number },
): ParsedWorkout {
  const fallbackRunPaceMinPerKm =
    opts?.fallbackRunPaceMinPerKm ?? DEFAULTS.fallbackRunPaceMinPerKm;
  const warnings: string[] = [];
  const segments: Segment[] = [];
  let computedMinutes = 0;
  let anyAssumedPace = false;

  const header = text.split(/\r?\n/).find((l) => l.trim().length > 0) ?? "";
  const minMatch = header.match(/•\s*(\d+)\s*(?:-\s*(\d+)\s*)?m\b/);
  const statedMinutes = minMatch
    ? minMatch[2]
      ? Math.round((parseInt(minMatch[1]!, 10) + parseInt(minMatch[2], 10)) / 2)
      : parseInt(minMatch[1]!, 10)
    : null;
  const kmMatch = header.match(/•\s*(\d+(?:\.\d+)?)\s*km\b/);
  const statedKm = kmMatch ? parseFloat(kmMatch[1]!) : null;

  for (const { text: stepText, quantity, reps } of parseSteps(text)) {
    const part = stepText.toLowerCase();
    if (!quantity) {
      // Not a segment — a title, a coaching note, or a pace-only cue line.
      if (/\bat\b|\bwalk|\brest\b|pace/.test(part)) {
        warnings.push(`"${stepText}" has no distance or duration; skipped`);
      }
      continue;
    }

    const c = classify(part, paces, fallbackRunPaceMinPerKm, warnings);
    if (!c.paceKnown) anyAssumedPace = true;
    const segment: Segment = {
      activity: c.activity,
      ...("meters" in quantity
        ? {
            source: "distance",
            meters: quantity.meters,
            distanceMeters: quantity.meters,
          }
        : {
            source: "duration",
            seconds: quantity.seconds,
            distanceMeters: (quantity.seconds / 60 / c.paceMinPerKm) * 1000,
          }),
      paceMinPerKm: c.paceMinPerKm,
      ...(c.phrase ? { phrase: c.phrase } : {}),
      reps: 1,
    };
    const minutes =
      "meters" in quantity
        ? (quantity.meters / 1000) * c.paceMinPerKm
        : quantity.seconds / 60;
    for (let r = 0; r < reps; r++) {
      segments.push({ ...segment });
      computedMinutes += minutes;
    }
  }

  if (segments.length === 0) {
    warnings.push("No segments parsed from workout text");
  }

  const targetDistanceMeters = segments.reduce((sum, s) => sum + s.distanceMeters, 0);
  const computedKm = targetDistanceMeters / 1000;

  // The minutes check only bites when every pace was configured or stated —
  // a fallback guess makes the minute total unreliable, but the distance total
  // (from literal `Nkm` / `Nm` segments) is still trustworthy.
  const minutesOk =
    statedMinutes === null ||
    anyAssumedPace ||
    Math.abs(statedMinutes - computedMinutes) <= 3;
  const kmOk =
    statedKm === null || Math.abs(statedKm - computedKm) <= Math.max(1, 0.15 * statedKm);

  return {
    segments,
    targetDistanceMeters,
    checksum: {
      statedMinutes,
      statedKm,
      computedMinutes,
      computedKm,
      ok: minutesOk && kmOk,
    },
    warnings,
  };
}
