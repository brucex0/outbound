(function expose(factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    window.PlainstrideRsvp = factory();
  }
})(function makeRsvp() {
  "use strict";

  const EVENT = {
    title: "西雅图周六晨跑",
    date: "12 月 26 日 · 周六 08:00–09:30（太平洋时间）",
    place: "Green Lake 社区中心门口",
    plan: "轻松跑 · 10:00–11:00 / mi · 距离自选",
    startsAt: Date.parse("2026-12-26T08:00:00-08:00"),
    endsAt: Date.parse("2026-12-26T09:30:00-08:00"),
    status: "scheduled",
    defaultName: "小岚",
  };
  const DEMO_TIME = Date.parse("2026-12-26T07:50:00-08:00");
  const DEMO_CLOCK = "模拟时间 07:50（太平洋时间）";
  const UNITS = ["mi", "km"];

  const SEED_ROSTER = [
    { id: "seed-1", name: "阿洛", distance: "6", unit: "mi" },
    { id: "seed-2", name: "山茶", distance: "", unit: "mi" },
    { id: "seed-3", name: "小桥", distance: "10", unit: "km" },
  ];

  function person(id, name = "") {
    return { id, name, distance: "", pace: "", unit: "mi" };
  }

  function validateRunner({ name, distance, pace, unit }) {
    name = name.trim();
    if (!name || name.length > 24 || /[\r\n\u2028\u2029]/.test(name)) {
      return { field: "name", message: "请填写 1–24 个字符的昵称。" };
    }
    distance = distance.trim();
    const decimal = Number(distance.replace(",", "."));
    // A leading decimal entered without zero can acquire one when committed.
    const validLength = distance.length <= 7 || /^0\.\d{6}$/.test(distance);
    if (distance && (!validLength || !/^(?:\d+(?:[.,]\d+)?|[.,]\d+)$/.test(distance) || decimal <= 0)) {
      return { field: "distance", message: "距离须为正数，也可以留空。" };
    }
    pace = pace.trim().replace("：", ":");
    if (pace && (!/^\d{1,2}:[0-5]\d$/.test(pace) || /^0{1,2}:00$/.test(pace))) {
      return { field: "pace", message: "配速请用分:秒，如 9:30，也可以留空。" };
    }
    return { runner: { name, pace, distance: distance ? String(decimal) : "", unit } };
  }

  function readRunner(entry) {
    if (!entry || ![entry.name, entry.distance, entry.pace].every((value) => typeof value === "string") ||
      !UNITS.includes(entry.unit)) return null;
    return validateRunner(entry).runner || null;
  }

  function createSession({
    event = EVENT, now = () => DEMO_TIME, preferredRunner, rememberRunner = false,
    savedRunners = [], savedArrival = false,
  } = {}) {
    const newDraft = () => [{ ...person("self", event.defaultName), ...preferredRunner }];
    let signup = savedRunners.map((runner, index) => ({
      ...runner,
      id: index === 0 ? "self" : "companion-" + index,
    }));
    let draft = signup.length ? null : newDraft();
    let nextCompanion = Math.max(1, signup.length);
    let arrived = signup.length > 0 && savedArrival;
    let latest = null;
    let error = null;

    function setField(id, field, value) {
      const record = draft && draft.find((entry) => entry.id === id);
      if (!record || typeof value !== "string") return;
      if (field === "name" || field === "distance" || field === "pace" || (field === "unit" && UNITS.includes(value))) {
        record[field] = value;
      }
    }

    function open() {
      if (draft) return;
      draft = signup.length ? signup.map((entry) => ({ ...entry })) : newDraft();
      error = null;
    }

    function cancel() {
      draft = null;
      error = null;
    }

    function addCompanion() {
      if (!draft) return null;
      const id = "companion-" + nextCompanion++;
      draft.push(person(id));
      return id;
    }

    function removeCompanion(id) {
      if (!draft || id === "self") return;
      draft = draft.filter((entry) => entry.id !== id);
      if (error && error.id === id) error = null;
    }

    function send() {
      if (!draft) return false;
      const entries = [];

      for (const entry of draft) {
        const label = entry.id === "self" ? "我的报名" : "同行跑友 " + entries.length;
        const { runner, field, message } = validateRunner(entry);
        if (!runner) {
          error = { id: entry.id, field, message: label + "：" + message };
          return false;
        }
        entries.push({ id: entry.id, ...runner });
      }

      latest = signup.length ? "updated" : "joined";
      signup = entries;
      if (rememberRunner) preferredRunner = entries[0];
      cancel();
      return true;
    }

    function withdraw(nextPreferredRunner = preferredRunner) {
      if (!draft || !signup.length) return false;
      signup = [];
      arrived = false;
      latest = "withdrawn";
      preferredRunner = nextPreferredRunner;
      cancel();
      return true;
    }

    function canCheckIn() {
      const time = now();
      return signup.length > 0 &&
        (event.status === "scheduled" || event.status === "active") &&
        time >= event.startsAt - 30 * 60 * 1000 && time < event.endsAt;
    }

    function toggleArrival() {
      if (!canCheckIn()) return false;
      arrived = !arrived;
      return true;
    }

    function snapshot() {
      const roster = [...SEED_ROSTER, ...signup].map((entry, index) => ({
        ...entry,
        number: index + 1,
        detail: [
          entry.distance && entry.distance + " " + entry.unit,
          entry.pace && entry.pace + " /" + entry.unit,
        ].filter(Boolean).join(" · "),
      }));
      const message = [
        event.title,
        event.date,
        event.place,
        event.plan,
        "",
        "报名名单（" + roster.length + " 人）",
        ...roster.map((entry) => entry.number + ". " + entry.name + (entry.detail ? " · " + entry.detail : "")),
      ].join("\n");

      return {
        event,
        mode: draft ? "editor" : (signup.length || latest ? "chat" : "roster"),
        draft: draft && draft.map((entry, index) => ({
          ...entry,
          label: index === 0 ? "我的报名" : "同行跑友 " + index,
          unitIndex: UNITS.indexOf(entry.unit),
        })),
        error,
        roster,
        message,
        announcement: { joined: "报名已更新", updated: "报名已更新", withdrawn: "已取消报名" }[latest] || "",
        signedUp: signup.length > 0,
        canCheckIn: canCheckIn(),
        arrived,
        arrivedCount: arrived ? 1 : 0,
        clock: DEMO_CLOCK,
      };
    }

    function committedRunners() {
      return signup.map(({ name, distance, pace, unit }) => ({ name, distance, pace, unit }));
    }

    return { snapshot, setField, open, cancel, addCompanion, removeCompanion, send, withdraw, toggleArrival, committedRunners };
  }

  return { createSession, readRunner, UNITS, EVENT, DEMO_TIME };
});
