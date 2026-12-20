const assert = require("node:assert/strict");
const test = require("node:test");
const { createSession, EVENT, DEMO_TIME } = require("./miniprogram/rsvp.js");
const { canReturnToApp } = require("./miniprogram/appLink.js");

test("only an entry launched by the configured mobile app offers launchApp", () => {
  const launch = { scene: 1069, referrerInfo: { appId: "mobile-test" } };
  assert.equal(canReturnToApp(launch), false);
  assert.equal(canReturnToApp(launch, "mobile-test"), true);
  assert.equal(canReturnToApp({ ...launch, scene: 1008 }, "mobile-test"), false);
  assert.equal(canReturnToApp({ scene: 1069 }, "mobile-test"), false);
  assert.equal(canReturnToApp(launch, "other-app"), false);
});

test("a runner can send one numbered RSVP with a companion and an optional distance", () => {
  const rsvp = createSession();
  assert.equal(rsvp.snapshot().roster.length, 3);
  assert.ok(rsvp.snapshot().roster.some((runner) => !runner.detail));

  rsvp.setField("self", "name", " 小岚 ");
  rsvp.setField("self", "distance", "6,5");
  const companion = rsvp.addCompanion();
  rsvp.setField(companion, "name", "松果");
  rsvp.setField(companion, "unit", "km");
  const spare = rsvp.addCompanion();
  rsvp.removeCompanion(spare);

  assert.equal(rsvp.send(), true);
  assert.equal(rsvp.send(), false);
  const { mode, roster, message, arrivedCount } = rsvp.snapshot();
  assert.equal(mode, "chat");
  assert.equal(roster.length, 5);
  assert.match(message, /4\. 小岚 · 6\.5 mi\n5\. 松果$/);
  assert.equal(arrivedCount, 0);
});

test("optional pace uses the runner's selected unit and accepts a Chinese colon", () => {
  const rsvp = createSession();
  for (const pace of ["6", "9:71", "00:00", "-1:23"]) {
    rsvp.setField("self", "pace", pace);
    assert.equal(rsvp.send(), false);
    assert.equal(rsvp.snapshot().error.field, "pace");
  }
  rsvp.setField("self", "pace", "6：15");
  rsvp.setField("self", "unit", "km");
  assert.equal(rsvp.send(), true);
  assert.match(rsvp.snapshot().message, /小岚 · 6:15 \/km$/);
  rsvp.open();
  rsvp.setField("self", "pace", "");
  assert.equal(rsvp.send(), true);
  assert.match(rsvp.snapshot().message, /小岚$/);
});

test("invalid names and distances leave the committed roster intact", () => {
  const rsvp = createSession();
  rsvp.setField("self", "name", "  ");
  assert.equal(rsvp.send(), false);
  assert.equal(rsvp.snapshot().error.field, "name");
  rsvp.setField("self", "name", "小岚");
  for (const distance of ["0", "0.0", "-2", "Infinity", "1e2", "5mi"]) {
    rsvp.setField("self", "distance", distance);
    assert.equal(rsvp.send(), false);
    assert.equal(rsvp.snapshot().error.field, "distance");
    assert.equal(rsvp.snapshot().roster.length, 3);
  }

  rsvp.setField("self", "distance", "");
  assert.equal(rsvp.send(), true);
  rsvp.open();
  const companion = rsvp.addCompanion();
  assert.equal(rsvp.send(), false);
  assert.equal(rsvp.snapshot().error.id, companion);
  assert.equal(rsvp.snapshot().roster.length, 4);
  rsvp.removeCompanion(companion);
  assert.equal(rsvp.send(), true);
});

test("cancel restores the last saved roster and an edit replaces that RSVP", () => {
  const rsvp = createSession();
  rsvp.setField("self", "name", "未保存");
  rsvp.cancel();
  assert.equal(rsvp.snapshot().mode, "roster");
  rsvp.open();
  assert.equal(rsvp.snapshot().draft[0].name, EVENT.defaultName);
  assert.equal(rsvp.send(), true);

  rsvp.open();
  rsvp.setField("self", "name", "仍未保存");
  rsvp.cancel();
  assert.equal(rsvp.snapshot().mode, "chat");
  assert.match(rsvp.snapshot().message, /4\. 小岚$/);

  rsvp.open();
  rsvp.setField("self", "name", "小竹");
  rsvp.setField("self", "distance", "5");
  rsvp.setField("self", "unit", "km");
  assert.equal(rsvp.send(), true);
  assert.equal(rsvp.snapshot().roster.length, 4);
  assert.match(rsvp.snapshot().message, /4\. 小竹 · 5 km$/);
});

test("arrival requires a signup, an eligible event and the half-open check-in window", () => {
  const opensAt = EVENT.startsAt - 30 * 60 * 1000;
  let time = opensAt;
  const rsvp = createSession({ now: () => time });
  assert.equal(rsvp.toggleArrival(), false);
  assert.equal(rsvp.send(), true);

  time = opensAt - 1;
  assert.equal(rsvp.toggleArrival(), false);
  time = opensAt;
  assert.equal(rsvp.toggleArrival(), true);
  assert.equal(rsvp.snapshot().arrivedCount, 1);
  time = EVENT.endsAt - 1;
  assert.equal(rsvp.toggleArrival(), true);
  assert.equal(rsvp.snapshot().arrived, false);
  time = EVENT.endsAt;
  assert.equal(rsvp.toggleArrival(), false);

  const ended = createSession({ event: { ...EVENT, status: "cancelled" }, now: () => DEMO_TIME });
  assert.equal(ended.send(), true);
  assert.equal(ended.toggleArrival(), false);
  const active = createSession({ event: { ...EVENT, status: "active" } });
  assert.equal(active.send(), true);
  assert.equal(active.toggleArrival(), true);
});

test("self check-in leaves the chat preview and companion unchanged; withdrawal clears arrival", () => {
  const rsvp = createSession();
  const companion = rsvp.addCompanion();
  rsvp.setField(companion, "name", "松果");
  assert.equal(rsvp.send(), true);
  const message = rsvp.snapshot().message;
  assert.equal(rsvp.toggleArrival(), true);
  assert.equal(rsvp.snapshot().message, message);
  assert.equal(rsvp.snapshot().roster.length, 5);
  assert.equal(rsvp.snapshot().arrivedCount, 1);

  rsvp.open();
  rsvp.setField("self", "distance", "8");
  assert.equal(rsvp.send(), true);
  assert.equal(rsvp.snapshot().arrived, true);
  assert.equal(rsvp.withdraw(), false);

  rsvp.open();
  assert.equal(rsvp.withdraw(), true);
  assert.equal(rsvp.withdraw(), false);
  assert.equal(rsvp.snapshot().arrivedCount, 0);
  assert.equal(rsvp.snapshot().roster.length, 3);
  assert.equal(rsvp.snapshot().announcement, "已取消报名");
  assert.equal(rsvp.toggleArrival(), false);
  rsvp.open();
  assert.equal(rsvp.send(), true);
  assert.equal(rsvp.snapshot().arrived, false);
});
