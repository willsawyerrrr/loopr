import { describe, expect, it } from "vitest";
import { formatPace } from "../src/pace-format.js";

describe("formatPace", () => {
  it.each([
    [5.5, "5:30"],
    [11, "11:00"],
    [5.05, "5:03"],
    [4.5678, "4:34"],
    [5.999, "6:00"],
  ])("formats %d as %s", (pace, text) => {
    expect(formatPace(pace)).toBe(text);
  });
});
