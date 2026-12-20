import type { RunBoardRunner, RunBoardState } from "../runBoardPage.js";
import type { runBoardCopy, RunBoardCopyKey, RunBoardLanguage, runBoardLinks, runBoardSchedule, validateRunBoardRunner } from "./content.js";

type Change = "save" | "withdraw" | "arrive" | "finish";
type BoardResponse = { status: number; state: RunBoardState | null };

// This function is emitted as a classic browser script. Keep runtime dependencies in its arguments.
export function startRunBoard(
  copy: typeof runBoardCopy, schedule: typeof runBoardSchedule, safeLinks: typeof runBoardLinks,
  validateRunner: typeof validateRunBoardRunner,
): void {
  const element = <T extends HTMLElement = HTMLElement>(id: string): T => document.getElementById(id) as T;
  const button = (action: string): HTMLButtonElement => document.querySelector(`button[data-action="${action}"]`)!;
  const hide = (id: string, hidden: boolean) => { element(id).hidden = hidden; };
  const text = (id: string, value: string) => { element(id).textContent = value; };
  const setCopy = (node: HTMLElement, key: RunBoardCopyKey) => {
    node.dataset.copy = key;
    node.textContent = copy[language][key];
  };
  const log = (operation: string, status?: number) =>
    console.warn("[runBoard] operation failed", { operation, ...(status === undefined ? {} : { status }) });

  const languageKey = "plainstride.runBoard.language";
  const runnerKey = "plainstride.runBoard.runner";
  function getSaved(key: string): string | null {
    try {
      return localStorage.getItem(key);
    } catch {
      return null;
    }
  }

  const stateScript = element("run-board-state");
  let state = JSON.parse(stateScript.textContent ?? "") as RunBoardState;
  stateScript.remove();
  const initialLinks = safeLinks(state.boardUrl, state.appUrl, state.emailUrl);
  const savedLanguage = getSaved(languageKey);
  const browserLanguage = navigator.languages?.[0] || navigator.language || "en";
  let language: RunBoardLanguage = savedLanguage === "en" || savedLanguage === "zh"
    ? savedLanguage : /^zh(?:-|$)/i.test(browserLanguage) ? "zh" : "en";
  if (!initialLinks) {
    log("invalid board link");
    text("board-notice", copy[language].unavailable);
    hide("board-notice", false);
    return;
  }
  const boardPath = initialLinks.path;
  const invitation = boardPath.split("/").pop()!;
  const fields = element("runner-fields");
  const form = element<HTMLFormElement>("signup-form");
  const template = element<HTMLTemplateElement>("runner-template");
  const attendanceActions: Change[] = ["arrive", "finish"];
  const success: Record<Change, RunBoardCopyKey> = {
    save: "saved", withdraw: "withdrawn", arrive: "arrivalSaved",
    finish: "finishSaved",
  };
  const statusMessage: Record<number, RunBoardCopyKey> = {
    403: "forbidden", 404: "unavailable", 409: "conflict", 422: "invalid", 429: "throttled",
  };

  let remembered = readRemembered();
  let rememberError: "storageOff" | "clearFailed" | null = null;
  let rememberGeneration = 0;
  let read: { controller: AbortController; promise: Promise<boolean> } | null = null;
  let lastRead = 0;
  let clockTimer = 0;
  let writing = false;
  let refreshAfterWrite = false;
  let needsRefresh = false;
  let notice: RunBoardCopyKey | null = null;
  let editing = false;
  let rosterExpanded = false;
  let fieldError: RunBoardCopyKey | null = null;
  let nextCompanion = 1;
  let toastTimer = 0;

  function readRemembered(): RunBoardRunner | null {
    try {
      const value = JSON.parse(getSaved(runnerKey) ?? "null");
      if (!value || typeof value.name !== "string" || typeof value.distance !== "string" ||
        typeof value.pace !== "string" || (value.unit !== "mi" && value.unit !== "km")) return null;
      const checked = validateRunner(value);
      return "runner" in checked ? checked.runner : null;
    } catch {
      return null;
    }
  }

  function saveRemembered(runner: RunBoardRunner): void {
    try {
      localStorage.setItem(runnerKey, JSON.stringify({
        name: runner.name, distance: runner.distance, pace: runner.pace, unit: runner.unit,
      }));
      remembered = runner;
      rememberError = null;
    } catch {
      log("remember runner");
      rememberError = "storageOff";
    }
  }

  let channel: BroadcastChannel | null = null;
  try {
    if ("BroadcastChannel" in window) channel = new BroadcastChannel("plainstride.runBoard");
  } catch {
    // Storage events and resume refresh still work when cross-tab messaging is unavailable.
  }

  function alert(message: RunBoardCopyKey): void {
    const toast = element("toast").firstElementChild!;
    window.clearTimeout(toastTimer);
    toast.textContent = copy[language][message];
    toastTimer = window.setTimeout(() => { toast.textContent = ""; }, Object.values(success).includes(message) ? 2200 : 4500);
  }

  function localize(): void {
    document.documentElement.lang = language === "zh" ? "zh-Hans" : "en";
    document.querySelectorAll<HTMLElement>("[data-copy]").forEach(node => {
      setCopy(node, node.dataset.copy as RunBoardCopyKey);
    });
    element("language").setAttribute("aria-label", copy[language].language);
    element("action-panel").setAttribute("aria-label", copy[language].mine);
    document.querySelectorAll<HTMLButtonElement>("[data-language]").forEach(node => {
      node.setAttribute("aria-pressed", String(node.dataset.language === language));
    });
    render();
  }

  const field = <T extends HTMLInputElement | HTMLSelectElement>(row: Element, key: keyof RunBoardRunner): T =>
    row.querySelector<T>(`[data-field="${key}"]`)!;

  function appendRunner(runner?: RunBoardRunner, self = false): HTMLFieldSetElement {
    const row = template.content.firstElementChild!.cloneNode(true) as HTMLFieldSetElement;
    const id = self ? "self" : `companion-${nextCompanion++}`;
    const keys: (keyof RunBoardRunner)[] = ["name", "distance", "unit", "pace"];
    row.dataset.runner = id;
    for (const key of keys) {
      const input = field(row, key);
      input.id = `${id}-${key}`;
      input.value = runner?.[key] ?? (key === "unit" ? "mi" : "");
      (input.previousElementSibling as HTMLLabelElement).htmlFor = input.id;
    }
    if (self) field(row, "name").setAttribute("autocomplete", "nickname");
    // Never conceal an automatically restored pace or distance.
    row.querySelector("details")!.open = Boolean(runner?.distance || runner?.pace);
    row.querySelector("button")!.hidden = self;
    row.querySelectorAll<HTMLElement>("[data-copy]").forEach(node => setCopy(node, node.dataset.copy as RunBoardCopyKey));
    fields.append(row);
    return row;
  }

  function resetDraft(): void {
    fields.replaceChildren();
    nextCompanion = 1;
    fieldError = null;
  }

  function renderFields(): void {
    Array.from(fields.children).forEach((row, index) => {
      const name = index === 0 ? copy[language].self : `${copy[language].companion} ${index}`;
      row.querySelector("legend")!.textContent = name;
      row.querySelector("button")!.setAttribute("aria-label", `${copy[language].remove} · ${name}`);
    });
    hide("companion-note", fields.children.length < 2);
    button("addCompanion").hidden = fields.children.length >= 6;
    text("field-error", fieldError ? copy[language][fieldError] : "");
    hide("field-error", !fieldError);
  }

  function fillDraft(): void {
    const mine = editing ? state.mine?.runners : null;
    if (mine?.length) mine.forEach((runner, index) => appendRunner(runner, index === 0));
    else appendRunner(remembered ?? undefined, true);
  }

  function draftRunners(): RunBoardRunner[] | null {
    const runners: RunBoardRunner[] = [];
    for (const row of fields.children) {
      row.querySelectorAll('[aria-invalid="true"]').forEach(input => {
        input.removeAttribute("aria-invalid");
        input.removeAttribute("aria-describedby");
      });
    }
    for (const row of fields.children) {
      const checked = validateRunner({
        name: field(row, "name").value, distance: field(row, "distance").value,
        pace: field(row, "pace").value, unit: field(row, "unit").value === "km" ? "km" : "mi",
      });
      if ("field" in checked) {
        const input = field(row, checked.field);
        if (checked.field !== "name") row.querySelector("details")!.open = true;
        input.setAttribute("aria-invalid", "true");
        input.setAttribute("aria-describedby", "field-error");
        fieldError = checked.message;
        renderFields();
        input.focus();
        return null;
      }
      runners.push(checked.runner);
    }
    fieldError = null;
    renderFields();
    return runners;
  }

  function renderPrivate(visible: boolean): void {
    const roster = visible ? state.roster : null;
    const meetup = visible ? state.meetup : null;
    const list = element("roster-list");
    const rows = document.createDocumentFragment();
    const toggle = button("toggleRoster");
    toggle.hidden = !roster || roster.length <= 3;
    toggle.setAttribute("aria-expanded", String(rosterExpanded));
    setCopy(toggle, rosterExpanded ? "showLess" : "showAll");
    // Preserve signup order and keep the viewer in the three-row preview.
    const ownIndex = roster?.findIndex(runner => runner.self) ?? -1;
    roster?.forEach((runner, index) => {
      if (!rosterExpanded && !runner.self && index >= (ownIndex >= 3 ? 2 : 3)) return;
      const item = document.createElement("li");
      const name = document.createElement("bdi");
      name.className = "runner-name";
      name.textContent = runner.name + (runner.self ? ` · ${copy[language].you}` : "");
      item.append(name);
      const details = [
        runner.distance && `${runner.distance} ${runner.unit}`, runner.pace && `${runner.pace} /${runner.unit}`,
      ].filter(Boolean).join(" · ");
      if (details || runner.status !== "going") {
        const meta = document.createElement("div");
        meta.className = "runner-meta";
        if (details) {
          const detail = document.createElement("p");
          detail.className = "runner-detail";
          detail.textContent = details;
          meta.append(detail);
        }
        if (runner.status !== "going") {
          const status = document.createElement("span");
          status.className = "runner-status";
          status.dataset.status = runner.status;
          status.textContent = copy[language][runner.status];
          meta.append(status);
        }
        item.append(meta);
      }
      rows.append(item);
    });
    list.replaceChildren(rows);
    text("meetup-text", meetup ?? "");
    text("roster-count", roster ? `(${roster.length})` : "");
    hide("meetup", !meetup);
    hide("roster", !roster);
    hide("empty-roster", roster?.length !== 0);
    hide("private-board", !roster && !meetup);
    element("board-content").classList.toggle("has-private", Boolean(roster || meetup));
  }

  let claimTimer = 0;
  function clearClaim(): void {
    window.clearTimeout(claimTimer);
    hide("claim-panel", true);
    element("claim-link").removeAttribute("href");
    button("claim").hidden = false;
  }

  function invalidatePrivate(): void {
    clearClaim();
    needsRefresh = true;
    state = { ...state, roster: null, meetup: null };
    renderPrivate(false);
    renderControls();
  }

  function renderControls(): void {
    const locked = writing || needsRefresh;
    form.setAttribute("aria-busy", String(writing));
    form.querySelectorAll<HTMLInputElement | HTMLSelectElement | HTMLButtonElement>("input,select,button").forEach(control => {
      control.disabled = locked;
    });
    [...attendanceActions, "edit", "withdraw", "claim", "withdrawCompanions"].forEach(action => { button(action).disabled = locked; });
    button("refresh").disabled = writing || Boolean(read);
  }

  function render(): void {
    const unavailable = notice === "unavailable";
    const blocked = unavailable || notice === "forbidden";
    const strings = copy[language];
    const mine = state.mine;
    const editor = !state.linked && (!mine || editing);
    const when = schedule(state.startsAt, state.endsAt, state.timeZone, document.documentElement.lang);
    const meta = [state.groupName, state.city].filter(Boolean).join(" · ");
    const links = safeLinks(state.boardUrl, state.appUrl, state.emailUrl);
    const title = unavailable ? strings.unavailable : state.title;
    text("run-title", title);
    document.title = title + " · Plainstride";
    text("run-meta", unavailable ? "" : meta);
    hide("run-meta", unavailable || !meta);
    text("run-date", unavailable ? "" : when.date);
    element<HTMLTimeElement>("run-date").dateTime = unavailable ? "" : state.startsAt;
    text("run-times", unavailable ? "" : when.times);
    hide("run-when", unavailable);
    hide("count-values", unavailable);
    for (const key of ["going", "arrived", "finished"] as const) {
      text(`count-${key}`, unavailable ? "" : String(state.counts[key]));
    }
    hide("board-content", blocked);
    text("board-notice", notice && !unavailable ? strings[notice] : "");
    hide("board-notice", !notice || unavailable);
    hide("signup-editor", blocked || !editor);
    hide("personal", blocked || editor || Boolean(state.linked));
    hide("linked", blocked || !state.linked);
    button("withdrawCompanions").hidden = !state.linked || !state.remainingCompanions;
    if (!blocked && editor) {
      if (!fields.children.length) fillDraft();
      element("signup-heading").classList.toggle("sr-only", !editing);
      setCopy(element("signup-heading"), editing ? "edit" : "submitSection");
      setCopy(element("save-disclosure"), editing ? "editConsent" : "consent");
      setCopy(button("save"), editing ? "saveEdit" : "signup");
      button("cancel").hidden = !editing;
      renderFields();
    }

    const status = mine?.finished ? "done" : mine?.arrived ? "checkedIn" : "signedUp";
    text("personal-status", mine ? strings[status] : "");
    button("arrive").hidden = !mine || mine.arrived || !state.canArrive;
    button("finish").hidden = !mine?.arrived || mine.finished || !state.canFinish;
    hide("attendance", attendanceActions.every(action => button(action).hidden));
    const attendanceNote = mine && !mine.arrived && !state.canArrive
      ? Date.now() < Date.parse(state.startsAt) - 30 * 60_000 ? "arrivalWindow" : "arrivalClosed"
      : null;
    text("attendance-note", attendanceNote ? strings[attendanceNote] : "");
    hide("attendance-note", !attendanceNote);
    renderPrivate(!blocked && !needsRefresh && Boolean(mine));

    const email = element<HTMLAnchorElement>("email-link");
    if (links?.email) email.href = links.email;
    else email.removeAttribute("href");
    email.hidden = !links?.email || Boolean(mine) || unavailable;
    const app = element<HTMLAnchorElement>("app-link");
    if (links?.app) app.href = links.app;
    else app.removeAttribute("href");
    app.hidden = !links?.app || unavailable || Boolean(mine);
    hide("share-actions", unavailable);
    if (unavailable) hide("manual-copy", true);
    text("remember-error", rememberError ? strings[rememberError] : "");
    hide("remember-error", !rememberError);
    button("clear").hidden = !remembered && rememberError !== "clearFailed";
    renderControls();
  }

  function apply(next: RunBoardState): boolean {
    const occurrenceChanged = state.eventId !== next.eventId || state.startsAt !== next.startsAt;
    if (!next.mine || occurrenceChanged || (next.roster?.length ?? 0) <= 3) rosterExpanded = false;
    if (!next.mine || occurrenceChanged || state.revision !== next.revision) clearClaim();
    if (occurrenceChanged || state.revision !== next.revision || Boolean(state.mine) !== Boolean(next.mine)) {
      editing = false;
      resetDraft();
    }
    state = next;
    needsRefresh = false;
    notice = occurrenceChanged ? "newRun" : null;
    render();
    scheduleClock();
    return occurrenceChanged;
  }

  function scheduleClock(): void {
    window.clearTimeout(clockTimer);
    if (notice === "unavailable") return;
    const start = Date.parse(state.startsAt);
    const now = Date.now();
    const boundary = [start - 30 * 60_000, start, Date.parse(state.endsAt)].find(time => time > now);
    if (boundary === undefined || boundary - now >= 2_147_482_000) return;
    clockTimer = window.setTimeout(() => {
      if (document.visibilityState === "visible") void refresh();
      scheduleClock();
    }, boundary - now + 1000);
  }

  async function request(change: Change | "refresh", controller: AbortController, body?: string): Promise<BoardResponse> {
    const timeout = window.setTimeout(() => controller.abort("timeout"), 12_000);
    try {
      const headers: Record<string, string> = { "X-Plainstride-RSVP": "1" };
      const suffix = change === "arrive" ? "arrival"
        : change === "finish" ? "finish" : "rsvp";
      if (body) {
        headers["Content-Type"] = "application/json";
        headers["X-Plainstride-Invitation"] = invitation;
      }
      const path = body ? `/v1/social/activity-events/${encodeURIComponent(state.eventId)}/${suffix}` : `${boardPath}/state`;
      const response = await fetch(path, {
        method: !body ? "GET" : change === "withdraw" ? "DELETE" : "POST", body, headers, credentials: "same-origin",
        cache: "no-store", redirect: "error", signal: controller.signal,
      });
      if (!response.ok) {
        log(change, response.status);
        return { status: response.status, state: null };
      }
      const next = await response.json() as RunBoardState;
      if (!next || safeLinks(next.boardUrl, next.appUrl, next.emailUrl)?.path !== boardPath ||
        typeof next.eventId !== "string" || typeof next.title !== "string" ||
        !Number.isInteger(next.revision) || next.revision < 0 || !next.counts ||
        !Number.isFinite(Date.parse(next.startsAt)) || !Number.isFinite(Date.parse(next.endsAt))) {
        log(`${change} response`, response.status);
        return { status: 0, state: null };
      }
      return { status: response.status, state: next };
    } catch {
      if (!controller.signal.aborted || controller.signal.reason === "timeout") log(change);
      return { status: 0, state: null };
    } finally {
      window.clearTimeout(timeout);
    }
  }

  function hardFailure(status: number): boolean {
    if (status !== 403 && status !== 404) return false;
    clearClaim();
    const alreadyPublic = !state.mine && !state.roster && !state.meetup;
    state = { ...state, mine: null, roster: null, meetup: null, canArrive: false, canFinish: false };
    editing = false;
    // A blocked first signup can be retried after cookies are enabled. Discard an old private editor.
    if (!alreadyPublic || status === 404) resetDraft();
    needsRefresh = true;
    notice = statusMessage[status];
    render();
    return true;
  }

  function refresh(explicit = false): Promise<boolean> {
    if (writing) {
      refreshAfterWrite = true;
      return Promise.resolve(false);
    }
    if (read) return read.promise;
    const controller = new AbortController();
    lastRead = Date.now();
    const promise = request("refresh", controller).then(response => {
      if (read?.controller !== controller) return false;
      read = null;
      if (response.state) {
        const staleEditor = editing && response.state.revision !== state.revision;
        const changed = apply(response.state);
        if (!changed && staleEditor) alert("conflict");
        else if (explicit && !changed) alert("refreshed");
        return true;
      }
      if (!hardFailure(response.status)) {
        if (needsRefresh && !notice) notice = "refreshFailed";
        render();
        if (explicit || needsRefresh) alert(statusMessage[response.status] ?? "refreshFailed");
      }
      return false;
    });
    read = { controller, promise };
    renderControls();
    return promise;
  }

  function stopRead(): void {
    read?.controller.abort();
    read = null;
  }

  async function prepareLink(): Promise<void> {
    if (!state.mine || writing || needsRefresh) return;
    stopRead();
    writing = true;
    renderControls();
    clearClaim();
    const controller = new AbortController();
    const timer = window.setTimeout(() => controller.abort(), 12000);
    try {
      const { eventId, startsAt, revision } = state;
      const response = await fetch(boardPath + "/claim", {
        method: "POST", credentials: "same-origin", cache: "no-store", redirect: "error",
        headers: { "Content-Type": "application/json", "X-Plainstride-RSVP": "1" },
        body: JSON.stringify({ eventId, startsAt, revision }), signal: controller.signal,
      });
      if (!response.ok) {
        log("link signup", response.status);
        if (!hardFailure(response.status)) alert("linkFailed");
        if (response.status === 409) refreshAfterWrite = true;
        return;
      }
      const { url, expiresAt } = await response.json();
      if (!/^https:\/\/plainstride\.ai\/invite\/activity\/claim_[A-Za-z0-9_-]{43}$/.test(url)
          || !Number.isFinite(Date.parse(expiresAt))) throw new Error("invalid link");
      if (needsRefresh || document.visibilityState === "hidden") return;
      const link = element<HTMLAnchorElement>("claim-link");
      link.href = url;
      hide("claim-panel", false);
      button("claim").hidden = true;
      link.focus();
      claimTimer = window.setTimeout(clearClaim, Math.min(600000, Math.max(0, Date.parse(expiresAt) - Date.now())));
    } catch {
      log("link signup");
      alert("linkFailed");
    } finally {
      window.clearTimeout(timer);
      writing = false;
      renderControls();
      if (refreshAfterWrite) {
        refreshAfterWrite = false;
        void refresh();
      }
    }
  }

  async function mutate(action: Change): Promise<void> {
    if (writing || needsRefresh) return;
    const runners = action === "save" ? draftRunners() : null;
    if (action === "save" && !runners?.length) return;
    if (action === "withdraw" && !window.confirm(state.linked ? copy[language].confirmCompanions : copy[language].confirmWithdraw)) return;
    stopRead();
    writing = true;
    renderControls();
    clearClaim();
    const generation = rememberGeneration;
    const { eventId, startsAt, revision } = state;
    const body = JSON.stringify({ action, eventId, startsAt, revision, ...(runners ? { runners, share: true } : {}) });
    const response = await request(action, new AbortController(), body);
    writing = false;
    const queuedRefresh = refreshAfterWrite;
    refreshAfterWrite = false;

    if (response.state) {
      const sameRun = response.state.eventId === eventId && response.state.startsAt === startsAt;
      if (sameRun && action === "save" && response.state.mine?.runners[0] && generation === rememberGeneration) {
        saveRemembered(response.state.mine.runners[0]);
      }
      if (action === "save" || action === "withdraw") {
        editing = false;
        resetDraft();
      }
      apply(response.state);
      channel?.postMessage("changed");
      if (sameRun) alert(state.linked && action === "withdraw" ? "removedCompanions" : success[action]);
      const focus = attendanceActions.find(item => !button(item).hidden);
      if (!state.mine && !state.linked) field(fields, "name").focus();
      else if (state.linked) element("run-title").focus();
      else if (action === "save" || !focus) element("personal-title").focus();
      else button(focus).focus();
      if (queuedRefresh) void refresh();
      return;
    }

    if (hardFailure(response.status)) return;
    if (response.status === 409 || response.status === 0 || response.status >= 500) {
      notice = response.status === 409 ? "conflict" : "recoveryNeeded";
      invalidatePrivate();
      render();
      if (await refresh()) {
        alert(response.status === 409 ? "conflict" : "mutationUnknown");
      }
    } else {
      render();
      alert(statusMessage[response.status] ?? "invalid");
      if (queuedRefresh) void refresh();
    }
  }

  function clearRemembered(): void {
    rememberGeneration++;
    remembered = null;
    try {
      localStorage.removeItem(runnerKey);
      rememberError = null;
      channel?.postMessage("cleared");
      alert("cleared");
    } catch {
      rememberError = "clearFailed";
      log("clear remembered runner");
      alert("clearFailed");
    }
    resetDraft();
    render();
  }

  function resume(): void {
    if (document.visibilityState === "visible" && (needsRefresh || Date.now() - lastRead > 1500)) {
      void refresh();
    }
  }

  function manualCopy(): void {
    const input = element<HTMLInputElement>("share-url");
    input.value = initialLinks!.board;
    hide("manual-copy", false);
    input.focus();
    input.select();
  }

  async function shareLink(share: boolean): Promise<void> {
    try {
      if (share && navigator.share) {
        await navigator.share({ title: state.title, url: initialLinks!.board });
      } else if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(initialLinks!.board);
        alert("copied");
      } else {
        manualCopy();
      }
    } catch (error) {
      if (error instanceof DOMException && error.name === "AbortError") return;
      log(share ? "share link" : "copy link");
      manualCopy();
      if (share) alert("shareFailed");
    }
  }

  form.addEventListener("submit", event => event.preventDefault());
  form.addEventListener("input", event => {
    const input = event.target as HTMLElement;
    if (input.getAttribute("aria-invalid") !== "true") return;
    input.removeAttribute("aria-invalid");
    input.removeAttribute("aria-describedby");
    fieldError = null;
    renderFields();
  });
  document.addEventListener("click", event => {
    const node = (event.target as Element).closest<HTMLButtonElement>("button[data-action]");
    if (!node || node.disabled) return;
    const action = node.dataset.action!;
    if (action in success) {
      void mutate(action as Change);
    } else if (action === "toggleRoster" && state.mine && !needsRefresh) {
      rosterExpanded = !rosterExpanded;
      renderPrivate(true);
    } else if (action === "claim") {
      void prepareLink();
    } else if (action === "withdrawCompanions") {
      void mutate("withdraw");
    } else if (action === "refresh") {
      void refresh(true);
    } else if (action === "edit" || action === "cancel") {
      editing = action === "edit";
      resetDraft();
      render();
      (editing ? element("signup-heading") : button("edit")).focus();
    } else if (action === "addCompanion" && fields.children.length < 6) {
      const row = appendRunner();
      renderFields();
      field(row, "name").focus();
    } else if (action === "removeCompanion") {
      const row = node.closest("fieldset");
      if (row?.querySelector('[aria-invalid="true"]')) fieldError = null;
      row?.remove();
      renderFields();
      button("addCompanion").focus();
    } else if (action === "language") {
      language = node.dataset.language === "zh" ? "zh" : "en";
      try {
        localStorage.setItem(languageKey, language);
      } catch {
        // The selected language still applies to this page.
      }
      localize();
    } else if (action === "clear") {
      clearRemembered();
    } else if (action === "copy" || action === "share") {
      void shareLink(action === "share");
    }
  });

  window.addEventListener("storage", event => {
    if (event.key === runnerKey || event.key === null) {
      rememberGeneration++;
      remembered = readRemembered();
      if (!event.newValue || !remembered) resetDraft();
      render();
    }
    if (event.key === languageKey && (event.newValue === "en" || event.newValue === "zh")) {
      language = event.newValue;
      localize();
    }
  });
  if (channel) channel.onmessage = event => {
    if (event.data === "cleared" && remembered) {
      rememberGeneration++;
      remembered = readRemembered();
      if (!remembered) resetDraft();
      render();
    }
    if (event.data === "changed") {
      stopRead();
      invalidatePrivate();
      resume();
    }
  };

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "hidden" && state.mine) {
      stopRead();
      invalidatePrivate();
    } else {
      resume();
    }
  });
  window.addEventListener("focus", resume);
  window.addEventListener("online", resume);
  window.addEventListener("pageshow", event => { if (event.persisted) resume(); });
  window.addEventListener("pagehide", () => {
    stopRead();
    invalidatePrivate();
  });

  hide("language", false);
  button("refresh").hidden = false;
  button("share").hidden = typeof navigator.share !== "function";
  localize();
  scheduleClock();
}
