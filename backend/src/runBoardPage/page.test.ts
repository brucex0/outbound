import assert from "node:assert/strict";
import test from "node:test";
import { Script } from "node:vm";
import { runBoardPage, type RunBoardState } from "../runBoardPage.js";
import { runBoardLinks, runBoardSchedule, validateRunBoardRunner } from "./content.js";

const runner = { name: "Runner", distance: "5", pace: "09:30", unit: "mi" as const };
const state: RunBoardState = {
  eventId: "event",
  startsAt: "2026-11-01T08:30:00.000Z",
  endsAt: "2026-11-01T09:30:00.000Z",
  timeZone: "America/Los_Angeles",
  title: "Run",
  groupName: "Running group",
  city: "City",
  meetup: null,
  appUrl: "https://plainstride.ai/invite/activity/test-token",
  boardUrl: "https://run.plainstride.ai/rsvp/test-token",
  emailUrl: "/runs/test-token?email=1",
  canArrive: false,
  canFinish: false,
  counts: { going: 6, arrived: 3, finished: 2 },
  roster: null,
  mine: null,
  revision: 0,
};

function scripts(html: string) {
  return [...html.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)];
}

test("ships valid standalone scripts and escapes data in both HTML and JSON contexts", () => {
  const hostile = "</title></script><svg onload=bad()>\u2028\u2029&";
  const mine = { runners: [{ ...runner, email: "private@example.invalid" }], arrived: true, finished: false };
  const payload = {
    ...state, title: hostile, meetup: hostile, mine, canFinish: true,
    roster: [{ ...runner, name: hostile, email: "private@example.invalid", status: "arrived" as const, self: true }],
  };
  const html = runBoardPage(payload, "test-nonce");
  const [json, client] = scripts(html);
  assert.equal(scripts(html).length, 2);
  assert.match(html, /<style nonce="test-nonce">/);
  assert.match(json[1], /nonce="test-nonce"/);
  assert.match(client[1], /nonce="test-nonce"/);
  assert.doesNotThrow(() => new Script(client[2]));
  assert.doesNotMatch(html, /<svg onload|private@example\.invalid|<script[^>]+src=|<link[^>]+stylesheet/);
  assert.match(html, /&lt;\/title&gt;/);
  assert.doesNotMatch(json[2], /[<>&\u2028\u2029]/);
  const sent = JSON.parse(json[2]);
  assert.equal(sent.title, hostile);
  assert.equal(sent.meetup, hostile);
  assert.equal(sent.roster[0].name, hostile);
  assert.deepEqual(sent.mine.runners, [runner]);
});

test("an unsigned page excludes meetup and roster even when passed private fields", () => {
  const html = runBoardPage({
    ...state, meetup: "PRIVATE MEETUP", roster: [{ ...runner, name: "PRIVATE RUNNER", status: "going", self: false }],
  }, "nonce");
  assert.doesNotMatch(html, /PRIVATE MEETUP|PRIVATE RUNNER/);
  assert.match(html, /id="count-going">6</);
  assert.match(html, /id="count-arrived">3</);
  assert.match(html, /id="count-finished">2</);
  assert.match(html, /data-action="save"/);
});

test("only the canonical same-token links are accepted", () => {
  const links = runBoardLinks(state.boardUrl, state.appUrl, state.emailUrl);
  assert.equal(links?.path, "/rsvp/test-token");
  assert.equal(links?.app, state.appUrl);
  assert.equal(links?.email, state.emailUrl);
  assert.equal(runBoardLinks("https://run.plainstride.ai.evil.invalid/rsvp/test-token", state.appUrl, null), null);
  assert.equal(runBoardLinks("https://run.plainstride.ai//rsvp/test-token", state.appUrl, null), null);
  assert.equal(runBoardLinks(state.boardUrl, "javascript:alert(1)", "//evil.invalid")?.app, null);
  assert.equal(runBoardLinks(state.boardUrl, "https://plainstride.ai/invite/activity/other", "/runs/other?email=1")?.email, null);
  const html = runBoardPage({ ...state, appUrl: "javascript:alert(1)", emailUrl: "//evil.invalid" }, "nonce");
  assert.match(html, /id="app-link" hidden/);
  assert.match(html, /id="email-link" hidden/);
  assert.doesNotMatch(html, /href="(?:javascript:|\/\/evil)/);
});

test("run time uses the occurrence zone, including a repeated hour", () => {
  const us = runBoardSchedule(state.startsAt, state.endsAt, state.timeZone, "en");
  assert.match(us.date, /November 1, 2026/);
  assert.match(us.times, /1:30 AM PDT.*1:30 AM PST/);
  const chinese = runBoardSchedule(state.startsAt, state.endsAt, state.timeZone, "zh-Hans");
  assert.match(chinese.date, /11月1日/);
  assert.doesNotThrow(() => runBoardSchedule(state.startsAt, state.endsAt, "invalid", "zh-Hans"));
});

test("runner validation preserves optional values and normalizes supported input", () => {
  assert.deepEqual(validateRunBoardRunner({ ...runner, name: " 山茶 ", distance: "5,5", pace: "9：30" }), {
    runner: { name: "山茶", distance: "5.5", pace: "09:30", unit: "mi" },
  });
  assert.deepEqual(validateRunBoardRunner({ ...runner, distance: "", pace: "" }), { runner: {
    ...runner, distance: "", pace: "",
  } });
  for (const [field, value] of [
    ["name", "x".repeat(25)], ["name", "a\u0000b"], ["distance", "0"], ["distance", "12.34567"],
    ["distance", "1e4"], ["pace", "00:00"], ["pace", "100:00"], ["pace", "09:60"],
  ] as const) {
    assert.equal("field" in validateRunBoardRunner({ ...runner, [field]: value }), true);
  }
});
