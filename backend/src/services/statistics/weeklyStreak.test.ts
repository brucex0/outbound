import assert from "node:assert/strict";
import test from "node:test";
import { ACCOUNT_FIRST_WEEKDAY } from "../accountCalendar.js";
import { StatisticsCalendar } from "./calendar.js";
import { weeklyActivityStreak } from "./weeklyStreak.js";

function streak(now: string, starts: string[], timeZone = "UTC") {
  return weeklyActivityStreak(
    starts.map(startedAt => ({ startedAt })),
    new Date(now),
    new StatisticsCalendar(timeZone, ACCOUNT_FIRST_WEEKDAY),
  );
}

test("reports zero for empty history and one active day for multiple activities on the same date", () => {
  const now = "2026-12-16T12:00:00Z";
  const empty = { currentWeeks: 0, longestWeeks: 0, activeDaysThisWeek: 0, targetDays: 2, lastQualifiedWeekStart: null };

  assert.deepEqual(streak(now, []), empty);
  assert.deepEqual(streak(now, ["2026-12-14T00:00:00Z", "2026-12-14T23:59:59Z", "2026-12-16T12:00:00.001Z", "2026-12-21T00:00:00Z"]), {
    ...empty, activeDaysThisWeek: 1,
  });
});

test("keeps the prior streak during an open week and extends it on the second distinct day", () => {
  const now = "2026-12-16T12:00:00Z";
  const starts = ["2026-12-14T10:00:00Z", "2026-12-13T23:59:59Z", "2026-12-07T09:00:00Z"];

  assert.deepEqual(streak(now, starts), {
    currentWeeks: 1, longestWeeks: 1, activeDaysThisWeek: 1, targetDays: 2, lastQualifiedWeekStart: "2026-12-07T00:00:00.000Z",
  });
  assert.deepEqual(streak(now, [...starts, now]), {
    currentWeeks: 2, longestWeeks: 2, activeDaysThisWeek: 2, targetDays: 2, lastQualifiedWeekStart: "2026-12-14T00:00:00.000Z",
  });
});

test("ends a streak after a missed week across the year boundary and retains the historical best", () => {
  const starts = [
    "2027-01-10T12:00:00Z", // Only one active day in the missed week.
    "2026-12-22T09:00:00Z", "2026-12-29T09:00:00Z",
    "2027-01-03T09:00:00Z", "2026-12-24T09:00:00Z",
  ];
  assert.deepEqual(streak("2027-01-11T00:00:00Z", starts), {
    currentWeeks: 0, longestWeeks: 2, activeDaysThisWeek: 0, targetDays: 2, lastQualifiedWeekStart: "2026-12-28T00:00:00.000Z",
  });

  const nextWeek = Array.from({ length: 7 }, (_, day) => `2027-01-${11 + day}T00:00:00Z`);
  assert.deepEqual(streak("2027-01-17T12:00:00Z", [...starts, ...nextWeek]), {
    currentWeeks: 1, longestWeeks: 2, activeDaysThisWeek: 7, targetDays: 2, lastQualifiedWeekStart: "2027-01-11T00:00:00.000Z",
  });
});

test("uses the local Monday boundary across a short spring week", () => {
  const starts = [
    "2026-03-02T08:00:00Z", "2026-03-09T06:59:59.999Z", // Monday and Sunday in Los Angeles.
    "2026-03-09T07:00:00Z", "2026-03-09T16:00:00Z",
  ];
  const zone = "America/Los_Angeles";

  assert.deepEqual(streak("2026-03-09T20:00:00Z", starts, zone), {
    currentWeeks: 1, longestWeeks: 1, activeDaysThisWeek: 1, targetDays: 2, lastQualifiedWeekStart: "2026-03-02T08:00:00.000Z",
  });
  assert.deepEqual(streak("2026-03-10T07:00:00Z", [...starts, "2026-03-10T07:00:00Z"], zone), {
    currentWeeks: 2, longestWeeks: 2, activeDaysThisWeek: 2, targetDays: 2, lastQualifiedWeekStart: "2026-03-09T07:00:00.000Z",
  });
});

test("treats the repeated fall hour as one local day", () => {
  const starts = ["2026-11-01T08:30:00Z", "2026-11-01T09:30:00Z"];
  const zone = "America/Los_Angeles";
  const now = "2026-11-01T10:00:00Z";

  assert.deepEqual(streak(now, starts, zone), {
    currentWeeks: 0, longestWeeks: 0, activeDaysThisWeek: 1, targetDays: 2, lastQualifiedWeekStart: null,
  });
  assert.deepEqual(streak(now, [...starts, "2026-10-27T00:00:00Z"], zone), {
    currentWeeks: 1, longestWeeks: 1, activeDaysThisWeek: 2, targetDays: 2, lastQualifiedWeekStart: "2026-10-26T07:00:00.000Z",
  });
});
