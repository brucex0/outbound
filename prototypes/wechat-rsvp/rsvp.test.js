const assert = require("node:assert/strict");
const test = require("node:test");
const { createSession, EVENT, DEMO_TIME } = require("./miniprogram/rsvp.js");
const { canReturnToApp } = require("./miniprogram/appLink.js");
const { createBrowserDemo, OCCURRENCES, STORAGE_PREFIX } = require("./preview/browser-session.js");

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

const [first, next] = OCCURRENCES.map(({ id }) => id);

function browserFixture() {
  const disk = new Map();
  const diagnostics = [];
  const storage = {
    getItem: (key) => disk.get(key) ?? null,
    setItem: (key, value) => disk.set(key, value),
    removeItem: (key) => disk.delete(key),
  };
  const openBrowser = (getStorage = () => storage) =>
    createBrowserDemo({ getStorage, diagnose: (operation) => diagnostics.push(operation) });
  return { disk, diagnostics, storage, openBrowser };
}

test("only an explicit send remembers the self runner for another occurrence", () => {
  const { disk, openBrowser } = browserFixture();
  const browser = openBrowser();
  const signup = browser.open(first);
  assert.equal(signup.snapshot().draft[0].name, "");
  assert.equal(signup.send(), false);
  signup.setField("self", "name", "未发送");
  signup.cancel();
  assert.equal(disk.size, 0);
  assert.equal(openBrowser().open(next).snapshot().draft[0].name, "");

  signup.open();
  signup.setField("self", "name", " 小松 ");
  signup.setField("self", "distance", ".123456");
  signup.setField("self", "pace", "6：10");
  signup.setField("self", "unit", "km");
  signup.setField(signup.addCompanion(), "name", "火花");
  assert.equal(signup.send(), true);
  assert.equal(signup.send(), false);
  assert.equal(signup.toggleArrival(), true);
  signup.open();
  signup.setField("self", "name", "未发送");

  const other = openBrowser().open(next);
  const { draft, roster, signedUp, arrived, canCheckIn } = other.snapshot();
  assert.equal(draft.length, 1);
  assert.deepEqual(draft[0], {
    id: "self", name: "小松", distance: "0.123456", pace: "6:10", unit: "km", label: "我的报名", unitIndex: 1,
  });
  assert.equal(roster.length, 3);
  assert.equal(signedUp, false);
  assert.equal(canCheckIn, false);
  assert.equal(arrived, false);
  other.setField("self", "name", "冬松");
  assert.equal(other.send(), true);
  assert.equal(other.snapshot().canCheckIn, true);
  assert.equal(other.toggleArrival(), true);
  assert.equal(openBrowser().open(next).snapshot().arrived, true);

  const firstSaved = browser.open(first).snapshot();
  assert.equal(firstSaved.mode, "chat");
  assert.equal(firstSaved.canCheckIn, true);
  assert.equal(firstSaved.arrived, true);
  assert.deepEqual(firstSaved.roster.slice(3).map((runner) => runner.name), ["小松", "火花"]);
});

test("a saved signup loads only its record and withdrawal prefills the latest sent runner", () => {
  const { openBrowser, storage } = browserFixture();
  const browser = openBrowser();
  const firstSignup = browser.open(first);
  firstSignup.setField("self", "name", "小松");
  firstSignup.setField(firstSignup.addCompanion(), "name", "火花");
  assert.equal(firstSignup.send(), true);
  assert.equal(firstSignup.toggleArrival(), true);

  const nextSignup = browser.open(next);
  nextSignup.setField("self", "name", "冬松");
  nextSignup.setField("self", "distance", "5");
  nextSignup.setField("self", "pace", "6:10");
  nextSignup.setField("self", "unit", "km");
  assert.equal(nextSignup.send(), true);

  const reads = [];
  const returning = openBrowser(() => ({
    ...storage,
    getItem(key) {
      reads.push(key);
      return storage.getItem(key);
    },
  }));
  const saved = returning.open(first);
  assert.deepEqual(reads, [STORAGE_PREFIX + first]);
  assert.equal(saved.snapshot().arrived, true);
  saved.open();
  assert.deepEqual(saved.snapshot().draft.map(({ name }) => name), ["小松", "火花"]);

  assert.equal(saved.withdraw(), true);
  saved.open();
  const { arrived, draft, signedUp } = saved.snapshot();
  assert.equal(arrived, false);
  assert.equal(signedUp, false);
  assert.deepEqual(draft, [{
    id: "self", name: "冬松", distance: "5", pace: "6:10", unit: "km", label: "我的报名", unitIndex: 1,
  }]);
  assert.equal(returning.open(next).snapshot().signedUp, true);
});

test("reopening restores arrival, undo and withdrawal without restoring a canceled draft", () => {
  const { openBrowser } = browserFixture();
  let signup = openBrowser().open(first);
  signup.setField("self", "name", "阿洛");
  signup.setField(signup.addCompanion(), "name", "同伴");
  assert.equal(signup.send(), true);
  assert.equal(signup.toggleArrival(), true);
  signup = openBrowser().open(first);
  assert.equal(signup.snapshot().arrived, true);
  signup.open();
  signup.setField(signup.addCompanion(), "name", "未保存");
  signup.cancel();
  assert.equal(signup.toggleArrival(), true);
  signup = openBrowser().open(first);
  assert.equal(signup.snapshot().arrived, false);
  assert.equal(signup.snapshot().roster.filter((runner) => runner.name === "阿洛").length, 2);
  assert.equal(signup.snapshot().roster[4].name, "同伴");
  signup.open();
  assert.equal(signup.withdraw(), true);

  const withdrawn = openBrowser().open(first).snapshot();
  assert.equal(withdrawn.signedUp, false);
  assert.equal(withdrawn.arrived, false);
  assert.equal(withdrawn.roster.length, 3);
  assert.equal(withdrawn.draft.length, 1);
  assert.equal(withdrawn.draft[0].name, "阿洛");
});

test("clear is scoped to this demo and corrupt data never becomes a signup", () => {
  const { disk, diagnostics, openBrowser } = browserFixture();
  const browser = openBrowser();
  disk.set("other-preview", "keep");
  disk.set(STORAGE_PREFIX + first, "{ private malformed input");
  disk.set(STORAGE_PREFIX + next, JSON.stringify({
    runners: [{ name: "别人的报名", distance: "", pace: "", unit: "unsupported" }],
    signedUp: true, arrived: true, revision: 1,
  }));
  assert.equal(browser.open(first).snapshot().draft[0].name, "");
  assert.equal(browser.open(next).snapshot().signedUp, false);
  assert.ok(diagnostics.every((operation) => operation === "decode saved occurrence"));

  const signup = browser.open(first);
  signup.setField("self", "name", "松叶");
  assert.equal(signup.send(), true);
  assert.equal(browser.open(first).snapshot().signedUp, true);
  assert.equal(browser.clear(), true);
  assert.equal(openBrowser().open(first).snapshot().draft[0].name, "");
  assert.deepEqual([...disk], [["other-preview", "keep"]]);
});

test("another tab's clear forgets the saved signup and all drafts derived from it", () => {
  const { disk, storage, openBrowser } = browserFixture();
  const clearingTab = openBrowser();
  const signup = clearingTab.open(first);
  signup.setField("self", "name", "小松");
  signup.setField(signup.addCompanion(), "name", "火花");
  assert.equal(signup.send(), true);
  assert.equal(signup.toggleArrival(), true);

  const otherTab = openBrowser();
  const saved = otherTab.open(first);
  const prefilledTab = openBrowser();
  const prefilled = prefilledTab.open(next);
  assert.equal(saved.snapshot().arrived, true);
  saved.open();
  saved.setField("self", "name", "已修改");
  assert.equal(prefilled.snapshot().draft[0].name, "小松");
  prefilled.setField(prefilled.addCompanion(), "name", "新同伴");

  const removal = { key: STORAGE_PREFIX + first, newValue: null, storageArea: storage };
  assert.equal(clearingTab.clear(), true);
  assert.equal(otherTab.handleStorageRemoval(removal, saved), true);
  assert.equal(prefilledTab.handleStorageRemoval(removal, prefilled), true);
  for (const session of [saved, prefilled]) {
    const { draft, signedUp, arrived, roster } = session.snapshot();
    assert.deepEqual(draft.map(({ name }) => name), [""]);
    assert.equal(signedUp, false);
    assert.equal(arrived, false);
    assert.equal(roster.length, 3);
    assert.equal(session.send(), false);
  }
  assert.equal(disk.size, 0);
});

test("storage removal leaves unrelated edits and independent drafts alone", () => {
  const { disk, storage, openBrowser } = browserFixture();
  const tab = openBrowser();
  const draft = tab.open(first);
  draft.setField("self", "name", "未发送");
  const clearAll = { key: null, newValue: null, storageArea: storage };
  assert.equal(tab.handleStorageRemoval(clearAll, draft), false);
  assert.equal(draft.snapshot().draft[0].name, "未发送");
  assert.equal(draft.send(), true);
  draft.open();
  draft.setField("self", "name", "本页修改");

  assert.equal(tab.handleStorageRemoval({ ...clearAll, key: "other-preview" }, draft), false);
  assert.equal(tab.handleStorageRemoval({ ...clearAll, key: STORAGE_PREFIX + next }, draft), false);
  assert.equal(tab.handleStorageRemoval({ ...clearAll, key: STORAGE_PREFIX + first, newValue: "updated" }, draft), false);
  assert.equal(tab.handleStorageRemoval({ ...clearAll, storageArea: {} }, draft), false);
  assert.equal(draft.snapshot().draft[0].name, "本页修改");

  disk.clear();
  assert.equal(tab.handleStorageRemoval(clearAll, draft), true);
  assert.equal(draft.snapshot().draft[0].name, "");
});

test("a restored page and an early send catch a clear before the storage event arrives", () => {
  const { disk, openBrowser } = browserFixture();
  const clearingTab = openBrowser();
  const signup = clearingTab.open(first);
  signup.setField("self", "name", "松叶");
  assert.equal(signup.send(), true);
  assert.equal(signup.toggleArrival(), true);

  const restored = openBrowser().open(first);
  const editing = openBrowser().open(first);
  editing.open();
  editing.setField("self", "name", "改过的昵称");
  const prefilled = openBrowser().open(next);
  assert.equal(clearingTab.clear(), true);
  assert.equal(restored.refreshIfCleared(), true);
  assert.equal(restored.snapshot().arrived, false);
  assert.equal(editing.send(), false);
  assert.equal(editing.snapshot().signedUp, false);
  assert.equal(prefilled.send(), false);
  assert.equal(prefilled.snapshot().draft[0].name, "");
  assert.equal(disk.size, 0);
});

test("denied and full storage keep signup usable for the current page", () => {
  const { storage, diagnostics, openBrowser } = browserFixture();
  const denied = openBrowser(() => { throw new Error("private exception"); });
  const deniedSignup = denied.open(first);
  deniedSignup.setField("self", "name", "松露");
  assert.equal(deniedSignup.send(), true);
  assert.equal(denied.open(first).snapshot().signedUp, true);
  assert.equal(denied.open(next).snapshot().draft[0].name, "松露");
  assert.match(denied.storageIssue(), /存储不可用/);
  assert.equal(denied.clear(), false);
  assert.match(denied.storageIssue(), /无法清除/);
  assert.equal(denied.open(first).snapshot().draft[0].name, "");
  assert.deepEqual(new Set(diagnostics), new Set(["read storage", "save occurrence", "clear occurrence"]));

  const full = openBrowser(() => ({ ...storage, setItem: () => { throw new Error("full"); } }));
  const fullSignup = full.open(next);
  fullSignup.setField("self", "name", "小草");
  assert.equal(fullSignup.send(), true);
  assert.equal(fullSignup.toggleArrival(), true);
  assert.equal(full.open(next).snapshot().arrived, true);
  assert.equal(openBrowser().open(next).snapshot().signedUp, false);
  assert.match(full.storageIssue(), /存储不可用/);
});
