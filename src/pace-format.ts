/** Minutes per km as `M:SS`, rounded to the second: 5.5 → `5:30`. */
export function formatPace(minPerKm: number): string {
  const seconds = Math.round(minPerKm * 60);
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
}
