(function expose(factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory(require("../miniprogram/rsvp.js"));
  } else {
    window.PlainstrideBrowserRsvp = factory(window.PlainstrideRsvp);
  }
})(function makeBrowserRsvp(rsvp) {
  "use strict";

  const { createSession, readRunner, EVENT, DEMO_TIME } = rsvp;
  const OCCURRENCES = [
    { id: "2026-12-26", label: "12 月 26 日（周六）", event: { ...EVENT, defaultName: "" }, time: DEMO_TIME },
    {
      id: "2027-01-02",
      label: "1 月 2 日（周六）",
      event: {
        ...EVENT,
        date: "1 月 2 日 · 周六 08:00–09:30（太平洋时间）",
        startsAt: Date.parse("2027-01-02T08:00:00-08:00"),
        endsAt: Date.parse("2027-01-02T09:30:00-08:00"),
        defaultName: "",
      },
      time: Date.parse("2027-01-02T07:50:00-08:00"),
    },
  ];
  const STORAGE_PREFIX = "plainstride.wechat-rsvp.demo.v1.";

  function readRecord(raw) {
    const record = JSON.parse(raw);
    if (!record || !Array.isArray(record.runners) || !record.runners.length ||
      typeof record.signedUp !== "boolean" || typeof record.arrived !== "boolean" ||
      !Number.isSafeInteger(record.revision) || record.revision < 1 ||
      (!record.signedUp && (record.runners.length !== 1 || record.arrived))) return;
    const runners = record.runners.map(readRunner);
    if (runners.some((runner) => !runner)) return;
    return { runners, signedUp: record.signedUp, arrived: record.arrived, revision: record.revision };
  }

  function createBrowserDemo({ getStorage, diagnose }) {
    const inMemory = new Map();
    const pending = new Set();
    const readUnavailable = new Set();
    let clearFailed = false;

    function read(id) {
      if (pending.has(id)) return inMemory.get(id);
      let raw;
      try {
        raw = getStorage().getItem(STORAGE_PREFIX + id);
        readUnavailable.delete(id);
      } catch {
        readUnavailable.add(id);
        diagnose("read storage");
        return inMemory.get(id);
      }
      if (raw === null) {
        inMemory.delete(id);
        return null;
      }
      let record;
      try {
        record = readRecord(raw);
      } catch {
        // A malformed storage value may result from a local edit or a corrupted write.
      }
      if (!record) diagnose("decode saved occurrence");
      inMemory.set(id, record);
      return record;
    }

    function write(id, record) {
      inMemory.set(id, record);
      try {
        const storage = getStorage();
        const key = STORAGE_PREFIX + id;
        if (record) storage.setItem(key, JSON.stringify(record));
        else storage.removeItem(key);
        pending.delete(id);
        return true;
      } catch {
        pending.add(id);
        diagnose(record ? "save occurrence" : "clear occurrence");
        return false;
      }
    }

    function latestRecord(knownId, knownRecord) {
      let latest;
      for (const { id } of OCCURRENCES) {
        const record = id === knownId ? knownRecord : read(id);
        if (record && (!latest || record.revision > latest.record.revision)) latest = { id, record };
      }
      return latest;
    }

    function open(id) {
      const fixture = OCCURRENCES.find((occurrence) => occurrence.id === id) || OCCURRENCES[0];
      let model;
      // The occurrence that supplied either the signup or the editable self prefill.
      let sourceId;

      function load() {
        const saved = read(fixture.id);
        const preference = saved?.signedUp ? undefined : latestRecord(fixture.id, saved);
        sourceId = saved?.signedUp ? fixture.id : preference?.id;
        model = createSession({
          event: fixture.event,
          now: () => fixture.time,
          preferredRunner: preference?.record.runners[0],
          rememberRunner: true,
          savedRunners: saved?.signedUp ? saved.runners : [],
          savedArrival: saved?.arrived,
        });
      }

      // A storage event may be delayed while the page is frozen or before the next click.
      function refreshIfCleared() {
        if (!sourceId || read(sourceId) !== null) return false;
        load();
        return true;
      }

      load();

      return {
        occurrenceId: fixture.id,
        snapshot: () => model.snapshot(),
        open: () => model.open(),
        cancel: () => model.cancel(),
        setField: (...args) => model.setField(...args),
        addCompanion: () => model.addCompanion(),
        removeCompanion: (id) => model.removeCompanion(id),
        committedRunners: () => model.committedRunners(),
        refreshIfCleared,
        refreshAfterRemoval(ids) {
          if (!ids.includes(sourceId)) return false;
          load();
          return true;
        },
        send() {
          if (refreshIfCleared() || !model.send()) return false;
          const latest = latestRecord();
          const revision = Math.max(Date.now(), Math.min((latest?.record.revision || 0) + 1, Number.MAX_SAFE_INTEGER));
          write(fixture.id, { runners: model.committedRunners(), signedUp: true, arrived: model.snapshot().arrived, revision });
          sourceId = fixture.id;
          return true;
        },
        withdraw() {
          if (refreshIfCleared()) return false;
          const current = read(fixture.id);
          const preference = latestRecord(fixture.id, current);
          if (!model.withdraw(preference?.record.runners[0])) return false;
          sourceId = preference?.id;
          if (current?.signedUp) {
            write(fixture.id, { ...current, runners: current.runners.slice(0, 1), signedUp: false, arrived: false });
          }
          return true;
        },
        toggleArrival() {
          if (refreshIfCleared()) return false;
          const current = read(fixture.id);
          if (!current?.signedUp || !model.toggleArrival()) return false;
          write(fixture.id, { ...current, arrived: model.snapshot().arrived });
          return true;
        },
      };
    }

    function handleStorageRemoval({ key, newValue, storageArea }, session) {
      if (newValue !== null) return false;
      const ids = OCCURRENCES.map(({ id }) => id).filter((id) => key === null || key === STORAGE_PREFIX + id);
      if (!ids.length) return false;
      try {
        if (storageArea !== getStorage()) return false;
      } catch {
        diagnose("identify storage event");
        return false;
      }
      for (const id of ids) {
        inMemory.delete(id);
        pending.delete(id);
        readUnavailable.delete(id);
      }
      return session.refreshAfterRemoval(ids);
    }

    function clear() {
      clearFailed = OCCURRENCES.map(({ id }) => write(id, null)).includes(false);
      return !clearFailed;
    }

    function storageIssue() {
      const pageOnly = readUnavailable.size > 0 || pending.size > 0;
      if (clearFailed) {
        return (pageOnly ? "更改只保留在当前页面。" : "") + "无法清除浏览器中的演示数据，请重试或在浏览器设置中清除本站数据。";
      }
      return pageOnly ? "浏览器存储不可用，更改只保留在当前页面。" : "";
    }

    return { open, clear, storageIssue, handleStorageRemoval };
  }

  return { createBrowserDemo, OCCURRENCES, STORAGE_PREFIX };
});
