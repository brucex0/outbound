import { startRunBoard } from "./runBoardPage/client.js";
import { runBoardCopy, runBoardLinks, runBoardSchedule, validateRunBoardRunner } from "./runBoardPage/content.js";
import { runBoardStyle } from "./runBoardPage/style.js";

export type RunBoardRunner = {
  name: string;
  distance: string;
  pace: string;
  unit: "mi" | "km";
};

export type RunBoardState = {
  eventId: string;
  startsAt: string;
  endsAt: string;
  timeZone: string;
  title: string;
  groupName: string | null;
  city: string | null;
  meetup: string | null;
  appUrl: string;
  boardUrl: string;
  emailUrl: string | null;
  canArrive: boolean;
  canFinish: boolean;
  counts: { going: number; arrived: number; finished: number };
  roster: (RunBoardRunner & { status: "going" | "arrived" | "finished"; self: boolean })[] | null;
  mine: { runners: RunBoardRunner[]; arrived: boolean; finished: boolean } | null;
  revision: number;
  linked?: boolean;
  remainingCompanions?: number;
};

function escapeHtml(value: string): string {
  const replacements: Record<string, string> = {
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  };
  return value.replace(/[&<>"']/g, char => replacements[char]);
}

function scriptJson(value: unknown): string {
  return JSON.stringify(value).replace(/[<>&\u2028\u2029]/g, char =>
    "\\u" + char.charCodeAt(0).toString(16).padStart(4, "0"));
}

// Serialize only the board contract, even if the service passes a wider object.
function pageState(state: RunBoardState): RunBoardState {
  const runner = ({ name, distance, pace, unit }: RunBoardRunner) => ({ name, distance, pace, unit });
  const { eventId, startsAt, endsAt, timeZone, title, groupName, city, appUrl, boardUrl,
    emailUrl, counts, revision, mine, canArrive, canFinish } = state;
  return {
    eventId, startsAt, endsAt, timeZone, title, groupName, city, appUrl, boardUrl, emailUrl, revision,
    linked: Boolean(state.linked), remainingCompanions: state.remainingCompanions ?? 0,
    counts: { going: counts.going, arrived: counts.arrived, finished: counts.finished },
    canArrive: Boolean(mine && canArrive),
    canFinish: Boolean(mine && canFinish),
    meetup: mine ? state.meetup : null,
    roster: mine && state.roster ? state.roster.map(row => ({
      ...runner(row), status: row.status, self: row.self,
    })) : null,
    mine: mine && { runners: mine.runners.map(runner), arrived: mine.arrived, finished: mine.finished },
  };
}

// These self-contained browser functions are emitted by the normal backend TypeScript build.
const browserScript = `(${startRunBoard.toString()})(${scriptJson(runBoardCopy)},(${runBoardSchedule.toString()}),(${runBoardLinks.toString()}),(${validateRunBoardRunner.toString()}));`;

export function runBoardPage(state: RunBoardState, nonce: string): string {
  const safeState = pageState(state);
  const safeNonce = escapeHtml(nonce);
  const title = escapeHtml(state.title);
  const meta = escapeHtml([state.groupName, state.city].filter(Boolean).join(" · "));
  const { date, times } = runBoardSchedule(state.startsAt, state.endsAt, state.timeZone, "en");
  const links = runBoardLinks(state.boardUrl, state.appUrl, state.emailUrl);
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="dark">
<meta name="robots" content="noindex,nofollow">
<meta name="referrer" content="no-referrer">
<title>${title} · Plainstride</title>
<style nonce="${safeNonce}">${runBoardStyle}</style>
</head>
<body>
<main>
  <header class="top">
    <div class="brand">Plainstride <span class="beta" data-copy="beta">Beta</span></div>
    <div id="language" class="locale" role="group" aria-label="Language" hidden>
      <button type="button" class="quiet" data-action="language" data-language="en" lang="en" aria-pressed="true" aria-label="English">EN</button>
      <button type="button" class="quiet" data-action="language" data-language="zh" lang="zh-Hans" aria-pressed="false" aria-label="简体中文">中文</button>
    </div>
  </header>
  <section id="run-summary" class="hero" aria-labelledby="run-title">
    <h1 id="run-title" tabindex="-1">${title}</h1>
    <p id="run-meta" class="meta"${meta ? "" : " hidden"}>${meta}</p>
    <p id="run-when" class="when">
      <time id="run-date" datetime="${escapeHtml(state.startsAt)}">${escapeHtml(date)}</time>
      <span id="run-times">${escapeHtml(times)}</span>
    </p>
  </section>
  <section id="run-counts" aria-labelledby="counts-title">
    <h2 id="counts-title" class="sr-only" data-copy="webCounts">All participants</h2>
    <button type="button" class="quiet" data-action="refresh" hidden>
      <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
        <path d="M20 4v6h-6M20 10a8 8 0 1 0-.6 6"/>
      </svg>
      <span class="sr-only" data-copy="refresh">Refresh</span>
    </button>
    <dl id="count-values" class="counts">
      <div><dt data-copy="going">Going</dt><dd id="count-going">${escapeHtml(String(safeState.counts.going))}</dd></div>
      <div><dt data-copy="arrived">Arrived</dt><dd id="count-arrived">${escapeHtml(String(safeState.counts.arrived))}</dd></div>
      <div><dt data-copy="finished">Finished</dt><dd id="count-finished">${escapeHtml(String(safeState.counts.finished))}</dd></div>
    </dl>
  </section>
  <p id="board-notice" class="panel notice" role="status" hidden></p>
  <div id="board-content" class="content" hidden>
    <section id="action-panel" class="panel" aria-label="Your signup">
      <div id="linked" hidden>
        <h2 data-copy="linked">Your signup is linked</h2>
        <p class="note" data-copy="managed">Manage your signup in Plainstride.</p>
        <button type="button" data-action="withdrawCompanions" class="quiet danger" data-copy="withdrawCompanions" hidden>Withdraw companions</button>
      </div>
      <div id="personal" hidden>
        <h2 id="personal-title" tabindex="-1" class="personal-status"><span id="personal-status"></span></h2>
        <div id="attendance" class="actions">
          <button type="button" class="primary" data-action="arrive" data-copy="arrive" hidden>I'm here</button>
          <button type="button" class="primary" data-action="finish" data-copy="finish" hidden>I'm done</button>
        </div>
        <p class="note" id="attendance-note" hidden></p>
        <div class="actions manage">
          <button type="button" class="quiet" data-action="edit" data-copy="edit">Edit signup</button>
          <button type="button" class="quiet danger" data-action="withdraw" data-copy="withdraw">${runBoardCopy.en.withdraw}</button>
          <button type="button" class="quiet" data-action="claim" data-copy="claim">Link account</button>
        </div>
        <div id="account-transfer">
          <div id="claim-panel" hidden>
            <p id="claim-hint" class="note" data-copy="claimHint"></p>
            <div class="footer-links"><a id="claim-link" aria-describedby="claim-hint" rel="noreferrer" data-copy="reviewLink">Review in Plainstride</a></div>
          </div>
        </div>
      </div>
      <div id="signup-editor" hidden>
        <h2 id="signup-heading" tabindex="-1" data-copy="submitSection">Sign up for this run</h2>
        <form id="signup-form" method="post" autocomplete="off" novalidate>
          <div id="runner-fields"></div>
          <p class="note" id="companion-note" hidden data-copy="companionNote"></p>
          <button type="button" class="quiet" data-action="addCompanion" data-copy="addCompanion">Add a companion</button>
          <p id="field-error" class="field-error" role="alert" hidden></p>
          <p id="save-disclosure" class="note" data-copy="consent">${runBoardCopy.en.consent}</p>
          <div class="actions">
            <button type="button" class="quiet" data-action="cancel" data-copy="cancel" hidden>Cancel</button>
            <button type="button" id="signup-save" class="primary" data-action="save" data-copy="signup" aria-describedby="save-disclosure">Sign up</button>
          </div>
        </form>
        <details class="privacy">
          <summary data-copy="privacyTitle">Privacy</summary>
          <p class="note" data-copy="privacy">${runBoardCopy.en.privacy}</p>
          <p class="note" data-copy="remember">${runBoardCopy.en.remember}</p>
        </details>
      </div>
      <p id="remember-error" class="note" role="status" hidden></p>
    </section>
    <div id="private-board" class="private" hidden>
      <section id="meetup" class="panel" aria-labelledby="meetup-title" hidden>
        <h2 id="meetup-title" data-copy="meetup">Meetup</h2>
        <p id="meetup-text"></p>
      </section>
      <section id="roster" class="panel" aria-labelledby="roster-title" hidden>
        <div class="roster-header">
          <h2 id="roster-title"><span data-copy="roster">${runBoardCopy.en.roster}</span> <span id="roster-count"></span></h2>
          <button type="button" class="quiet" data-action="toggleRoster" aria-controls="roster-list" aria-expanded="false" hidden>${runBoardCopy.en.showAll}</button>
        </div>
        <p id="empty-roster" class="note" data-copy="noRunners" hidden>${runBoardCopy.en.noRunners}</p>
        <ul id="roster-list"></ul>
      </section>
    </div>
  </div>
  <noscript><p class="panel notice">Enable JavaScript to sign up or refresh the run board.</p></noscript>
  <footer class="footer">
    <div class="footer-links" id="share-actions" hidden>
      <button type="button" class="quiet" data-action="copy" data-copy="copy">Copy run link</button>
      <button type="button" class="quiet" data-action="share" data-copy="share" hidden>Share run link</button>
    </div>
    <div id="manual-copy" hidden>
      <label for="share-url" class="note" data-copy="manualCopy">Select and copy this run link.</label>
      <input id="share-url" type="text" readonly>
    </div>
    <div class="footer-links downloads">
      <a id="app-link"${links?.app ? ` href="${escapeHtml(links.app)}"` : " hidden"} rel="noreferrer" data-copy="openApp">Open Plainstride</a>
      <a href="https://apps.apple.com/app/id6800191455" rel="noreferrer">App Store</a>
      <a href="https://play.google.com/store/apps/details?id=com.plainstride.outbound" rel="noreferrer">Google Play</a>
    </div>
    <div class="footer-links secondary-links">
      <a id="email-link"${links?.email ? ` href="${escapeHtml(links.email)}"` : " hidden"} rel="noreferrer" data-copy="email">Sign up by email instead</a>
      <button type="button" class="quiet" data-action="clear" data-copy="clear" hidden>Clear saved details</button>
    </div>
  </footer>
</main>
<div id="toast" role="status" aria-live="polite"><span></span></div>
<template id="runner-template">
  <fieldset class="runner-editor">
    <legend></legend>
    <div class="name-field">
      <label data-copy="nickname">Nickname</label>
      <input type="text" data-field="name" maxlength="24" required autocomplete="off" enterkeyhint="done" dir="auto">
    </div>
    <details class="runner-options">
      <summary data-copy="optionalFields">Distance &amp; pace</summary>
      <div class="fields">
        <div class="distance-fields">
          <div>
            <label data-copy="distance">Distance</label>
            <input type="text" data-field="distance" maxlength="7" inputmode="decimal" autocomplete="off" placeholder="5">
          </div>
          <div>
            <label data-copy="unit">Unit</label>
            <select data-field="unit"><option value="mi">mi</option><option value="km">km</option></select>
          </div>
        </div>
        <div>
          <label data-copy="pace">Pace</label>
          <input type="text" data-field="pace" maxlength="5" autocomplete="off" placeholder="9:30">
        </div>
      </div>
    </details>
    <button type="button" class="quiet" data-action="removeCompanion" data-copy="remove" hidden>Remove</button>
  </fieldset>
</template>
<script nonce="${safeNonce}" id="run-board-state" type="application/json">${scriptJson(safeState)}</script>
<script nonce="${safeNonce}">${browserScript}</script>
</body>
</html>`;
}
