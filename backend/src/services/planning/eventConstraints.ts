import { z } from "zod";
import { RunningScheduleError } from "./runningDosePolicy.js";

/** Engineering input limits, never training recommendations. Context is private intake, not proof of readiness. */
export const weekdaySessionMinutesSchema = z.record(z.enum(["mon", "tue", "wed", "thu", "fri", "sat", "sun"]), z.number().int().min(10).max(1440));
export const enduranceContextSchema = z.object({
  mode: z.enum(["road", "trail", "hike", "runHike"]),
  terrain: z.enum(["unknown", "smooth", "mixed", "technical"]).optional(),
  totalAscentMeters: z.number().finite().min(0).max(100000).optional(),
  longestAscentMeters: z.number().finite().min(0).max(10000).optional(),
  highAltitude: z.boolean().optional(), extremeHeat: z.boolean().optional(),
  cutoffSeconds: z.number().int().min(1).max(2592000).optional(),
  longestRecentOutingMinutes: z.number().int().min(1).max(10080).optional(),
  similarExperience: z.enum(["unknown", "first", "some", "experienced"]).optional(),
}).strict();
export type EnduranceContext = z.infer<typeof enduranceContextSchema>;
export interface EventConstraintsInput { weekdaySessionMinutes?: Record<string, number>; enduranceContext?: EnduranceContext }
const weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
export function sessionMinutesForDate(goal: { maxSessionMinutes: number; constraints?: unknown }, date: Date): number {
  const constraints = goal.constraints as Record<string, unknown> | undefined;
  const values = constraints?.weekdaySessionMinutes as Record<string, number> | undefined;
  return values?.[weekdays[date.getUTCDay()]] ?? goal.maxSessionMinutes;
}
/** Guard authored blocks, pinned edits and move previews. Never truncate a structured workout at persistence. */
export function assertSessionAvailability(goal: { maxSessionMinutes: number; constraints?: unknown }, rows: { scheduledDate: Date; durationSeconds: number; prescription?: unknown }[]): void {
  for (const row of rows) if (row.durationSeconds > sessionMinutesForDate(goal, row.scheduledDate) * 60) throw new RunningScheduleError("daily_availability");
}
export function eventConstraints(input: EventConstraintsInput, preferredDays: string[]): Record<string, unknown> {
  return { weekdaySessionMinutes: Object.fromEntries(Object.entries(input.weekdaySessionMinutes ?? {}).filter(([day]) => preferredDays.includes(day))),
    ...(input.enduranceContext ? { enduranceContext: input.enduranceContext } : {}) };
}
