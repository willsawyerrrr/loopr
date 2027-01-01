import { describe, expect, it, vi } from "vitest";
import { POST } from "../api/distance.js";

const post = (body: unknown): Promise<Response> =>
  POST(
    new Request("https://x/api/distance", {
      method: "POST",
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
  );

describe("POST /api/distance", () => {
  it("returns the workout's distance without calling Trail Router", async () => {
    const fetchSpy = vi.spyOn(globalThis, "fetch");
    const res = await post({
      workout: "1km walking\n\n2 reps of:\n• 1km at 5:00/km",
    });
    expect(res.status).toBe(200);
    const body = (await res.json()) as any;
    expect(body.targetDistanceKm).toBe(3);
    expect(body.segments.map((s: any) => s.activity)).toContain("run");
    expect(body.checksum.ok).toBe(true);
    expect(body.warnings).toEqual([]);
    expect(fetchSpy).not.toHaveBeenCalled();
    fetchSpy.mockRestore();
  });

  it("uses the caller's paces for timed steps", async () => {
    const res = await post({
      workout: "10 mins at a tempo pace",
      paces: { "Tempo pace": 5 },
    });
    expect(((await res.json()) as any).targetDistanceKm).toBe(2);
  });

  it("paces runs without a stated pace at `runPace`", async () => {
    const res = await post({ workout: "10 mins easy run", runPace: 4 });
    expect(((await res.json()) as any).targetDistanceKm).toBe(2.5);
  });

  it("is a 422 when no distance can be derived", async () => {
    const res = await post({ workout: "hello" });
    expect(res.status).toBe(422);
    expect(((await res.json()) as any).error).toMatch(/Could not derive/);
  });

  it.each(["not json", "null", {}, { workout: " " }, { workout: 5 }])(
    "is a 400 for %j",
    async (body) => {
      expect((await post(body)).status).toBe(400);
    },
  );
});
