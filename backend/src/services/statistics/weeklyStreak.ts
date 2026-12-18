import { mondayDateLabel } from "../accountCalendar.js";
import type { StatisticsCalendar } from "./calendar.js";
import type { Fact } from "./facts.js";

const TARGET_DAYS = 2;
// Logical UTC date labels are seven days apart even when account-week instants span a DST change.
const WEEK_LABEL_INTERVAL_MS = 7 * 86_400_000;

export function weeklyActivityStreak(
  facts: readonly Pick<Fact, "startedAt">[],
  now: Date,
  calendar: StatisticsCalendar,
) {
  const nowMillis = now.getTime();
  const thisWeek = +mondayDateLabel(calendar.local(now));
  const activeDaysByWeek = new Map<number, Set<number>>();
  for (const fact of facts) {
    const startedAt = Date.parse(fact.startedAt);
    if (!Number.isFinite(startedAt) || startedAt > nowMillis) continue;

    const local = calendar.local(new Date(startedAt));
    const week = +mondayDateLabel(local);
    const activeDays = activeDaysByWeek.get(week) ?? new Set<number>();
    activeDays.add(local.getUTCDay());
    activeDaysByWeek.set(week, activeDays);
  }

  const qualifiedWeeks = [...activeDaysByWeek]
    .filter(([, days]) => days.size >= TARGET_DAYS)
    .map(([week]) => week)
    .sort((a, b) => a - b);
  let lastQualifiedWeek: number | null = null;
  let consecutiveWeeks = 0;
  let longestWeeks = 0;
  for (const week of qualifiedWeeks) {
    consecutiveWeeks = lastQualifiedWeek !== null && week - lastQualifiedWeek === WEEK_LABEL_INTERVAL_MS
      ? consecutiveWeeks + 1
      : 1;
    longestWeeks = Math.max(longestWeeks, consecutiveWeeks);
    lastQualifiedWeek = week;
  }

  const streakIsCurrent = lastQualifiedWeek === thisWeek || lastQualifiedWeek === thisWeek - WEEK_LABEL_INTERVAL_MS;
  return {
    currentWeeks: streakIsCurrent ? consecutiveWeeks : 0,
    longestWeeks,
    activeDaysThisWeek: activeDaysByWeek.get(thisWeek)?.size ?? 0,
    targetDays: TARGET_DAYS,
    lastQualifiedWeekStart: lastQualifiedWeek === null ? null : calendar.instant(new Date(lastQualifiedWeek)).toISOString(),
  };
}
