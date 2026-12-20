"use strict";

const demo = PlainstrideBrowserRsvp.createBrowserDemo({
  getStorage: () => window.localStorage,
  diagnose: (operation) => console.warn("RSVP demo: " + operation + " failed."),
});
let session = demo.open(window.location.hash.slice(1));
const root = document.querySelector("#rsvp");

function escapeText(text) {
  return String(text).replace(/[&<>"']/g, (character) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  })[character]);
}

function runnerFields(entry, error) {
  const mine = entry.id === "self";
  const fieldError = (field) => error && error.id === entry.id && error.field === field
    ? `<span class="error" role="alert" id="form-error">${escapeText(error.message)}</span>`
    : "";
  return `<fieldset>
    <legend>${entry.label}</legend>
    <div class="fields">
      <label>昵称
        <input id="${entry.id}-name" data-id="${entry.id}" name="name"
          value="${escapeText(entry.name)}" placeholder="填写虚构昵称" maxlength="24" autocomplete="off">
        ${fieldError("name")}
      </label>
      <div class="distance">
        <label id="${entry.id}-distance-label" for="${entry.id}-distance">距离（选填）</label>
        <div class="distance-control">
          <input id="${entry.id}-distance" data-id="${entry.id}" name="distance"
            value="${escapeText(entry.distance)}" placeholder="—" inputmode="decimal" maxlength="7">
          <select data-id="${entry.id}" name="unit" aria-label="${entry.label}距离单位">
            ${PlainstrideRsvp.UNITS.map((unit) =>
              `<option${unit === entry.unit ? " selected" : ""}>${unit}</option>`).join("")}
          </select>
        </div>
        ${fieldError("distance")}
      </div>
    </div>
    <label class="pace">配速（选填）
      <span class="pace-control">
        <input id="${entry.id}-pace" data-id="${entry.id}" name="pace" maxlength="5"
          value="${escapeText(entry.pace)}" placeholder="分:秒" autocomplete="off">
        <span data-pace-unit>${" / " + entry.unit}</span>
      </span>
      ${fieldError("pace")}
    </label>
    ${mine ? "" : `<button class="quiet remove" type="button" data-action="remove" data-id="${entry.id}"
      aria-label="移除${entry.label}">移除</button>`}
  </fieldset>`;
}

function render() {
  const state = session.snapshot();
  const { event, draft, mode, error } = state;
  const editing = mode === "editor";
  const chat = mode === "chat";
  const storageIssue = demo.storageIssue();

  root.innerHTML = `
    <header class="toolbar">
      ${editing ? '<button class="quiet" type="button" data-action="cancel">取消</button>' : "<span></span>"}
      <h2 id="screen-title" tabindex="-1">${chat ? "群聊预览" : "群接龙"}</h2>
      ${editing ? '<button class="send" type="button" data-action="send">发送</button>' : "<span></span>"}
    </header>
    <p class="local-note">本地模拟 · 不会发送到微信</p>
    <div class="demo-event">
      <label for="event-picker">演示场次</label>
      <select id="event-picker">
        ${PlainstrideBrowserRsvp.OCCURRENCES.map(({ id, label }) =>
          `<option value="${id}"${id === session.occurrenceId ? " selected" : ""}>${label}</option>`).join("")}
      </select>
    </div>
    <div class="screen">
      ${chat ? `
        <div class="chat">
          <div class="sender" aria-hidden="true">P</div>
          <div class="chat-content">
            <p class="sender-name">Plainstride 跑团</p>
            <button class="message" type="button" data-action="open">
              <span class="message-text">${escapeText(state.message)}</span>
              <span class="message-link">${state.signedUp ? "查看或修改报名" : "查看名单 · 报名"} <span aria-hidden="true">›</span></span>
            </button>
          </div>
        </div>
        <section class="arrival" aria-labelledby="arrival-title">
          <div class="section-heading">
            <h3 id="arrival-title">到场签到</h3>
            <span>已到场 ${state.arrivedCount} / ${state.roster.length} 人</span>
          </div>
          <p class="clock">${state.clock}</p>
          ${state.signedUp ? `
            <button class="${state.arrived ? "secondary" : "send"}" type="button" data-action="arrival"
              ${state.canCheckIn ? "" : "disabled"}>${state.arrived ? "撤销到场" : "我到了"}</button>
            ${state.arrived ? '<span class="arrived">我已到场</span>' : ""}
          ` : '<p class="clock">报名后可签到。</p>'}
        </section>
      ` : `
        <section class="run" aria-labelledby="run-title">
          <h3 id="run-title">${event.title}</h3>
          <p class="date">${event.date}</p>
          <p>${event.place}</p>
          <p>${event.plan}</p>
        </section>
        <section class="roster" aria-labelledby="roster-title">
          <div class="section-heading">
            <h3 id="roster-title">报名名单</h3>
            <span>已报名 ${state.roster.length} 人</span>
          </div>
          <ol>
            ${state.roster.map((entry) => `<li><span class="runner-name">${escapeText(entry.name)}</span>
              ${entry.detail ? `<span class="runner-distance">${escapeText(entry.detail)}</span>` : ""}</li>`).join("")}
          </ol>
        </section>
        ${editing ? `
          <form aria-label="编辑报名" autocomplete="off" novalidate>
            ${draft.map((entry) => runnerFields(entry, error)).join("")}
            <div class="form-actions">
              <button id="add-runner" class="secondary" type="button" data-action="add">＋ 添加同行跑友</button>
              ${state.signedUp ? '<button class="quiet danger" type="button" data-action="withdraw">取消报名</button>' : ""}
            </div>
          </form>
        ` : '<button class="send rejoin" type="button" data-action="open">继续报名</button>'}
      `}
    </div>
    <div class="demo-storage">
      <p${storageIssue ? ' role="status"' : ""}>${escapeText(storageIssue || "本浏览器会记住昵称、跑步偏好、报名和到场状态。")}</p>
      <button type="button" data-action="clear">清除本地演示数据</button>
    </div>`;

  if (error) {
    const input = document.getElementById(error.id + "-" + error.field);
    input.setAttribute("aria-invalid", "true");
    input.setAttribute("aria-describedby", "form-error");
    input.focus();
  }
}

function updateField(event) {
  const { dataset, name, value } = event.target;
  if (dataset.id) session.setField(dataset.id, name, value);
  if (name === "unit") {
    event.target.closest("fieldset").querySelector("[data-pace-unit]").textContent = " / " + value;
  }
}

function refreshAndFocus(id = "screen-title") {
  render();
  document.getElementById(id).focus();
}

// Replacing a focused text input can fire a blur-time change after the draft resets.
root.addEventListener("input", (event) => {
  if (event.target.matches("input")) updateField(event);
});
root.addEventListener("change", (event) => {
  if (!event.target.matches("select")) return;
  if (event.target.id === "event-picker") {
    window.location.hash = event.target.value;
  } else {
    updateField(event);
  }
});

window.addEventListener("hashchange", () => {
  const next = demo.open(window.location.hash.slice(1));
  if (next.occurrenceId === session.occurrenceId) return;
  session = next;
  hideStatus();
  refreshAndFocus("event-picker");
});

function renderWithoutToast() {
  hideStatus();
  render();
}

window.addEventListener("storage", (event) => {
  if (demo.handleStorageRemoval(event, session)) renderWithoutToast();
});

window.addEventListener("pageshow", (event) => {
  if (event.persisted && session.refreshIfCleared()) renderWithoutToast();
});

// Enter in a text field must never commit a roster update.
root.addEventListener("submit", (event) => event.preventDefault());

root.addEventListener("click", (event) => {
  const button = event.target.closest("[data-action]");
  if (!button) return;
  switch (button.dataset.action) {
    case "send":
      if (session.send()) {
        refreshAndFocus();
        notify(session.snapshot().announcement);
      } else {
        renderWithoutToast();
      }
      break;
    case "open":
      session.open();
      refreshAndFocus();
      break;
    case "cancel":
      session.cancel();
      refreshAndFocus();
      break;
    case "add": {
      const id = session.addCompanion();
      if (id) refreshAndFocus(id + "-name");
      break;
    }
    case "remove":
      session.removeCompanion(button.dataset.id);
      refreshAndFocus("add-runner");
      break;
    case "withdraw":
      if (session.withdraw()) {
        refreshAndFocus();
        notify(session.snapshot().announcement);
      } else {
        renderWithoutToast();
      }
      break;
    case "arrival":
      if (session.toggleArrival()) {
        render();
        root.querySelector('[data-action="arrival"]').focus();
        notify(session.snapshot().arrived ? "已到场" : "已撤销到场");
      } else {
        renderWithoutToast();
      }
      break;
    case "clear": {
      const cleared = demo.clear();
      session = demo.open(session.occurrenceId);
      refreshAndFocus();
      if (cleared) notify("已清除本地演示数据");
      else hideStatus();
      break;
    }
  }
});

const status = document.createElement("p");
status.className = "toast";
status.setAttribute("role", "status");
status.hidden = true;
root.after(status);
let statusTimeout;

function notify(message) {
  clearTimeout(statusTimeout);
  status.hidden = false;
  status.textContent = message;
  statusTimeout = setTimeout(hideStatus, 2000);
}

function hideStatus() {
  clearTimeout(statusTimeout);
  status.textContent = "";
  status.hidden = true;
}

render();
