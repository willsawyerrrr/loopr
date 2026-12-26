import { describe, expect, it } from "vitest";
import { POST } from "../api/paces.js";
import { learnPaces } from "../src/paces.js";
import { parseWorkout, stepPhrase } from "../src/workout.js";

const FOOTER = "📲 View in the Runna app: https://example.com/workout";

function completed(description: string, laps: string[], pbs = ""): string {
  return `📊 Summary:
Distance: 4.10km
Time: 35:20
Avg Pace: 8:37 /km

📋 Description:
${description}

♻️ Laps:
${laps.join("\n")}
${pbs}
${FOOTER}`;
}

const REPS = `5 mins walking warm up

2 reps of:
• 1km at a conversational pace, 90s walking

5 mins walking cool down`;
const REPS_LAPS = [
  "0.48 km @ 10:15 /km",
  "1.00 km @ 7:05 /km",
  "0.15 km @ 10:05 /km",
  "1.00 km @ 7:20 /km",
  "0.15 km @ 10:00 /km",
  "0.47 km @ 10:30 /km",
  "0.46 km @ 10:35 /km",
];
const PBS = "🏆 PBs:\n2mi: 21:57\n";

const learn = (notes: string[], paces: Record<string, number> = {}) =>
  learnPaces({ completed: notes, upcoming: [], paces }).learned;
const missing = (notes: string[], paces: Record<string, number> = {}) =>
  learnPaces({ completed: [], upcoming: notes, paces }).missing;
/** A run of one distance step, with an optional lap distance. */
const single = (step: string, pace: string, km = "1.00") =>
  completed(step, [`${km} km @ ${pace} /km`]);

const EXPECTED = [
  // (0.48·10:15 + 0.15·10:05 + 0.15·10:00 + 0.47·10:30) / 1.25
  { phrase: "walking", minPerKm: 10.29, runs: 1 },
  { phrase: "conversational pace", minPerKm: 7.21, runs: 1 },
];

describe("learnPaces — completed notes", () => {
  it("pairs laps with rep-expanded steps and ignores extra laps", () => {
    expect(learn([completed(REPS, REPS_LAPS, PBS)])).toEqual(EXPECTED);
  });

  it("reads laps with no PBs block, or with one before them", () => {
    expect(learn([completed(REPS, REPS_LAPS)])).toEqual(EXPECTED);
    const before = completed(REPS, REPS_LAPS).replace("♻️ Laps:", `${PBS}\n♻️ Laps:`);
    expect(learn([before])).toEqual(EXPECTED);
  });

  it("reads CRLF line endings", () => {
    expect(learn([completed(REPS, REPS_LAPS).replaceAll("\n", "\r\n")])).toEqual(
      EXPECTED,
    );
  });

  it("alternates the bullets of a block", () => {
    const notes = completed("2 reps of:\n• 1km at a tempo pace\n• 500m at an easy pace", [
      "1.00 km @ 5:00 /km",
      "0.50 km @ 8:00 /km",
      "1.00 km @ 5:00 /km",
      "0.50 km @ 8:00 /km",
    ]);
    expect(learn([notes])).toEqual([
      { phrase: "tempo pace", minPerKm: 5, runs: 1 },
      { phrase: "easy pace", minPerKm: 8, runs: 1 },
    ]);
  });

  it("learns nothing without a description or without laps", () => {
    const laps = `♻️ Laps:\n1.00 km @ 7:00 /km\n${FOOTER}`;
    const description = `📋 Description:\n1km easy run\n${FOOTER}`;
    expect(learn([laps, `📋 Description:\n\n${laps}`, description, ""])).toEqual([]);
  });

  it("learns from a description whose only step names a workout type", () => {
    expect(learn([single("1km easy run", "7:30")])).toEqual([
      { phrase: "easy run", minPerKm: 7.5, runs: 1 },
    ]);
  });

  it("learns from the laps of an abandoned run", () => {
    expect(learn([completed(REPS, REPS_LAPS.slice(0, 2))])).toEqual([
      { phrase: "walking", minPerKm: 10.25, runs: 1 },
      { phrase: "conversational pace", minPerKm: 7.08, runs: 1 },
    ]);
  });

  it("copes with an enormous repeat count", () => {
    const notes = completed("999999999999 reps of:\n• 1km easy run", [
      "1.00 km @ 7:00 /km",
    ]);
    expect(learn([notes])).toHaveLength(1);
  });
});

describe("learnPaces — lap acceptance", () => {
  it("skips a cut-short step but keeps the rest", () => {
    const laps = ["0.03 km @ 22:35 /km", ...REPS_LAPS.slice(1)];
    expect(learn([completed(REPS, laps)])[0]).toEqual({
      phrase: "conversational pace",
      minPerKm: 7.21,
      runs: 1,
    });
  });

  it("allows a distance lap max(0.02 km, 5%) of slack", () => {
    const runs = (step: string, km: string) => learn([single(step, "7:00", km)]).length;
    expect(runs("1km easy run", "1.05")).toBe(1);
    expect(runs("1km easy run", "0.95")).toBe(1);
    expect(runs("1km easy run", "1.06")).toBe(0);
    expect(runs("200m easy run", "0.22")).toBe(1);
    expect(runs("200m easy run", "0.23")).toBe(0);
  });

  it("allows a duration lap 15% plus its rounding error", () => {
    const runs = (step: string, km: string) => learn([single(step, "10:00", km)]).length;
    // 30 s: 4.5 s + 3 s of slack; one 0.01 km is 6 s.
    expect(runs("30s walking", "0.06")).toBe(1);
    expect(runs("30s walking", "0.07")).toBe(0);
    // 300 s: 45 s + 3 s.
    expect(runs("5 mins walking", "0.58")).toBe(1);
    expect(runs("5 mins walking", "0.59")).toBe(0);
  });

  it("survives zero-distance, zero-pace and unreadable laps, keeping alignment", () => {
    const notes = completed("1km easy run\n30s walking\n1km easy run\n1km easy run", [
      "1.00 km @ 7:00 /km",
      "0.00 km @ 22:35 /km",
      "1.00 km @ --:-- /km",
      "1.00 km @ 8:00 /km",
    ]);
    expect(learn([notes])).toEqual([{ phrase: "easy run", minPerKm: 7.5, runs: 1 }]);
    expect(learn([single("1km easy run", "0:00")])).toEqual([]);
  });

  it("ignores a run where fewer than half of the paired laps validate", () => {
    const steps = "1km easy run\n2km easy run\n3km easy run";
    const laps = (...kms: string[]) => kms.map((km) => `${km} km @ 7:00 /km`);
    expect(learn([completed(steps, laps("1.00", "1.00", "1.00"))])).toEqual([]);
    expect(learn([completed(steps, laps("1.00", "1.00"))])).toHaveLength(1);
  });
});

describe("learnPaces — pooling", () => {
  it("weights by distance across runs", () => {
    const notes = [
      single("1km easy run", "6:00"),
      single("3km easy run", "8:00", "3.00"),
    ];
    expect(learn(notes)).toEqual([{ phrase: "easy run", minPerKm: 7.5, runs: 2 }]);
  });

  it("uses the 3 most recent runs with an accepted lap", () => {
    const notes = [
      single("1km easy run", "6:00"),
      single("1km easy run", "1:00", "0.20"),
      single("1km easy run", "7:00"),
      single("1km easy run", "8:00"),
      single("1km easy run", "20:00"),
    ];
    expect(learn(notes)).toEqual([{ phrase: "easy run", minPerKm: 7, runs: 3 }]);
  });

  it("does not learn from a step that states its own pace", () => {
    expect(learn([single("1km time trial at 4:25/km", "4:25")])).toEqual([]);
  });

  it("attributes laps to the configured phrase", () => {
    const notes = [single("1km at a very easy pace", "8:00")];
    expect(learn(notes, { "easy pace": 7 })[0]!.phrase).toBe("easy pace");
  });
});

describe("learnPaces — missing", () => {
  it("lists distinct phrases with no pace, ignoring the title", () => {
    const notes = `Tempo • 5km • \n\n5 mins walking warm up\n\n1km at a Tempo pace\n1km at a tempo pace\n1km easy run\n1km at 4:25/km`;
    expect(missing([notes, notes])).toEqual(["walking", "tempo pace", "easy run"]);
    expect(missing([notes], { walking: 11, "tempo pace": 5 })).toEqual(["easy run"]);
  });

  it("excludes learned phrases", () => {
    const result = learnPaces({
      completed: [single("1km easy run", "7:00")],
      upcoming: ["Easy Run • 2km • \n\n2km easy run\n1km at race pace"],
      paces: {},
    });
    expect(result.missing).toEqual(["race pace"]);
  });
});

describe("stepPhrase", () => {
  it.each([
    ["3km at a tempo pace", "tempo pace"],
    ["2 mins at an easy running pace.", "easy running pace"],
    ["3km at 5km race pace", "5km race pace"],
    ["Run at tempo pace for 3km", "tempo pace"],
    ["5km Easy Run", "easy run"],
    ["5 mins of steady running", "steady running"],
    ["easy run for 5km", "easy run"],
    ["90s walking", "walking"],
    ["60s rest", "walking"],
    ["5km", null],
    ["5km run", null],
    ["5km at 5:20 / km", null],
    ["5km at 80%", null],
    ["Drink 500 m", null],
  ])("%s → %s", (step, phrase) => {
    expect(stepPhrase(step, {})).toBe(phrase);
    if (phrase && phrase !== "walking") expect(step.toLowerCase()).toContain(phrase);
  });

  it("prefers the longest configured phrase", () => {
    const paces = { pace: 7, "tempo pace": 5 };
    expect(stepPhrase("1km at a hard tempo pace", paces)).toBe("tempo pace");
  });
});

describe("learned phrases fed back as paces", () => {
  it.each(["1km at a tempo pace", "1km easy run", "easy run for 1km", "1km walking"])(
    "resolve `%s` without a warning",
    (step) => {
      const [learned] = learn([single(step, "6:30")]);
      const workout = `Session • 1km • \n\n${step}`;
      const parsed = parseWorkout(workout, { [learned!.phrase]: learned!.minPerKm });
      expect(parsed.warnings).toEqual([]);
      expect(parsed.segments[0]!.paceMinPerKm).toBe(6.5);
    },
  );
});

describe("POST /api/paces", () => {
  const post = (body: unknown): Promise<Response> =>
    POST(
      new Request("https://x/api/paces", {
        method: "POST",
        body: typeof body === "string" ? body : JSON.stringify(body),
      }),
    );

  it("returns learned and missing paces", async () => {
    const res = await post({
      completed: [completed(REPS, REPS_LAPS)],
      upcoming: ["Tempo • 1km • \n\n1km at a tempo pace\n1km easy run"],
      paces: { "Easy Run": 7, "tempo pace": "fast", "": 5 },
    });
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toBe("application/json");
    expect(await res.json()).toEqual({ learned: EXPECTED, missing: ["tempo pace"] });
  });

  it("accepts empty lists and absent paces", async () => {
    const res = await post({ completed: [], upcoming: [] });
    expect(await res.json()).toEqual({ learned: [], missing: [] });
  });

  it.each([
    ["malformed JSON", "{"],
    ["a non-object body", null],
    ["absent completed", { upcoming: [] }],
    ["absent upcoming", { completed: [] }],
    ["non-string notes", { completed: [1], upcoming: [] }],
    ["too many notes", { completed: [], upcoming: Array(501).fill("") }],
    ["an overlong note", { completed: ["x".repeat(10_001)], upcoming: [] }],
    ["non-object paces", { completed: [], upcoming: [], paces: [1] }],
    [
      "too many paces",
      {
        completed: [],
        upcoming: [],
        paces: Object.fromEntries(Array.from({ length: 201 }, (_, i) => [`p${i}`, 5])),
      },
    ],
  ])("400 on %s", async (_name, body) => {
    const res = await post(body);
    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error: expect.any(String) });
  });
});
