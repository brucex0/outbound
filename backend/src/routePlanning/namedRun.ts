import { distance, type Coordinate } from "./domain.js";

/** Path-length lower bound inside the longest same-name instruction run.
 * Names are used only during calculation; neither names nor instructions leave the adapter.
 * This does not establish an uninterrupted path, scenery, access rights, or safety.
 */
export function namedRunPathFraction(points: Coordinate[], instructions: unknown, pathFraction?: number): number | undefined {
  if (!Number.isFinite(pathFraction) || pathFraction! < 0 || pathFraction! > 1 || points.length < 3 ||
      !Array.isArray(instructions) || !instructions.length || instructions.length > points.length + 1) return undefined;
  const cumulative = [0];
  for (let i = 1; i < points.length; i++) cumulative.push(cumulative[i-1] + distance(points[i-1], points[i]));
  const total = cumulative.at(-1)!;
  if (!Number.isFinite(total) || total <= 0) return undefined;
  const runs: { name: string; length: number }[] = [];
  let previous = 0;
  for (const instruction of instructions) {
    const interval = instruction?.interval;
    if (!Array.isArray(interval) || interval.length !== 2 || !interval.every(Number.isInteger)) return undefined;
    const [from, to] = interval;
    if (from !== previous || from < 0 || to < from || to >= points.length) return undefined;
    previous = to;
    if (from === to) continue;
    if (typeof instruction.street_name !== "string" || instruction.street_name.length > 1024) return undefined;
    const name = instruction.street_name.normalize("NFKC").toLowerCase().trim().replace(/\s+/gu, " ");
    const length = cumulative[to] - cumulative[from];
    const last = runs.at(-1);
    if (name && last && last.name === name) last.length += length;
    else runs.push({ name, length }); // Unnamed geometry separates named runs.
  }
  if (previous !== points.length - 1) return undefined;
  if (runs.length > 1 && runs[0].name && runs[0].name === runs.at(-1)!.name && distance(points[0], points.at(-1)!) <= 100) {
    runs[0].length += runs.pop()!.length;
  }
  const longest = runs.reduce((maximum, run) => run.name ? Math.max(maximum, run.length) : maximum, 0);
  return Math.max(0, Math.min(1, longest / total - (1 - pathFraction!)));
}
