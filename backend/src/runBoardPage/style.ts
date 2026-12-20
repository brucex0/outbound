export const runBoardStyle = `
:root {
  color-scheme: dark;
  font: 1rem/1.5 system-ui, "PingFang SC", "Microsoft YaHei", sans-serif;
  background: #111613;
  color: #edf5ed;
  --surface: #1a211c;
  --raised: #232d26;
  --line: #3a493e;
  --input-line: #758779;
  --muted: #b2c0b5;
  --green: #83e6a7;
  --green-ink: #112b1a;
  --danger: #ffb4ab;
}

* { box-sizing: border-box; }
[hidden] { display: none !important; }
body, h1, h2, p, dl, dd { margin: 0; }
body { padding: 0 max(1rem, env(safe-area-inset-right)) max(.375rem, env(safe-area-inset-bottom)) max(1rem, env(safe-area-inset-left)); }
main { max-width: 57rem; margin: auto; }
button, input, select { font: inherit; }
button, a { -webkit-tap-highlight-color: transparent; }
button, summary { cursor: pointer; }
.sr-only, .runner-editor[data-runner="self"] legend { position: absolute; width: 1px; height: 1px; margin: -1px; padding: 0; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
button:disabled { cursor: default; opacity: .6; }
:focus-visible { outline: 2px solid var(--green); outline-offset: 3px; }
a { color: var(--green); text-underline-offset: .2em; overflow-wrap: anywhere; }
input, select { width: 100%; min-width: 0; min-height: 2.75rem; padding: .5rem .625rem; color: inherit; background: #131915; border: 1px solid var(--input-line); border-radius: .5rem; }
input[aria-invalid="true"] { border-color: var(--danger); }
input::placeholder { color: var(--muted); opacity: .85; }

.top { display: flex; justify-content: space-between; align-items: center; gap: .5rem 1rem; flex-wrap: wrap; padding: max(.25rem, env(safe-area-inset-top)) 0 .25rem; border-bottom: 1px solid var(--line); }
.brand { display: flex; align-items: center; gap: .625rem; font-weight: 750; letter-spacing: -.02em; }
.beta { color: var(--green); background: #263d2e; border-radius: .375rem; padding: .1rem .4rem; font-size: .75rem; letter-spacing: 0; }
.locale { display: flex; gap: .125rem; }
.locale button { min-width: 2.75rem; padding-inline: .5rem; color: var(--muted); }
.locale button[aria-pressed="true"] { color: #edf5ed; background: var(--raised); }

.hero { padding: clamp(.625rem, 3vw, 1.5rem) 0 .625rem; }
.hero h1 { font-size: clamp(1.6rem, 5.5vw, 2.5rem); line-height: 1.1; letter-spacing: -.035em; overflow-wrap: anywhere; }
.meta { color: var(--muted); font-size: .9375rem; margin-top: .1875rem; }
.meta, .when, #meetup-text { overflow-wrap: anywhere; white-space: pre-line; }
.when { display: flex; flex-wrap: wrap; margin-top: .375rem; gap: 0 .625rem; font-weight: 650; font-size: .9375rem; }
#run-times { color: var(--muted); font-weight: 450; }

.actions, .footer-links { display: flex; align-items: center; gap: .5rem .75rem; flex-wrap: wrap; }
h2 { font-size: 1.1rem; }
#run-counts { display: flex; flex-direction: row-reverse; align-items: center; gap: .25rem; container-type: inline-size; }
button[data-action="refresh"] { display: grid; place-items: center; min-width: 2.75rem; }
.counts { flex: 1; display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); border-radius: .75rem; background: var(--surface); padding: .55rem 0; }
.counts > div { display: flex; flex-direction: column-reverse; align-items: center; padding-inline: .2rem; }
.counts > div + div { border-inline-start: 1px solid var(--line); }
.counts dt { color: var(--muted); font-size: .8125rem; overflow-wrap: anywhere; }
.counts dd { font-size: clamp(1.15rem, 5vw, 1.6rem); font-weight: 700; line-height: 1.15; font-variant-numeric: tabular-nums; overflow-wrap: anywhere; max-width: 100%; }
.content { display: grid; grid-template-columns: minmax(0, 1fr); gap: .625rem; margin-top: .625rem; align-items: start; }
.panel { min-width: 0; background: var(--surface); border: 1px solid var(--line); border-radius: 1rem; padding: clamp(.75rem, 3vw, 1.25rem); }
.note { color: var(--muted); font-size: .875rem; }
.panel h2 + .note, .panel h2 + p { margin-top: .375rem; }
.panel h2 + .actions, .panel p + .actions, .actions + .note { margin-top: .75rem; }
.personal-status { color: var(--green); font-weight: 650; }
.manage { margin-top: .375rem; }
#claim-panel { border-top: 1px solid var(--line); padding-top: .5rem; }
#personal-title { font-size: 1rem; }
#personal-title + #attendance { margin-top: .5rem; }

button { background: transparent; border: 1px solid transparent; border-radius: .55rem; color: inherit; min-height: 2.75rem; padding: .45rem .7rem; font-weight: 650; text-align: start; overflow-wrap: anywhere; }
button:hover:not(:disabled) { background: var(--raised); }
button.primary { color: var(--green-ink); background: var(--green); padding-inline: 1rem; }
button.primary:hover:not(:disabled) { background: #a1f0bb; }
button.quiet { color: var(--muted); padding-inline: .375rem; }
button.danger { color: var(--danger); }
#signup-save { flex: 1 0 auto; text-align: center; }

#runner-fields { display: grid; gap: .625rem; }
#signup-heading:not(.sr-only) { margin-bottom: .5rem; }
.name-field label { display: block; margin-bottom: .375rem; font-weight: 650; }
summary { min-height: 2.75rem; padding-block: .65rem; font-size: .9375rem; font-weight: 550; color: var(--muted); }
.runner-options { margin-top: .25rem; }
.privacy { margin-top: .375rem; }
.privacy summary { font-size: .8125rem; text-align: center; }
.privacy p + p { margin-top: .5rem; }
#signup-form button.quiet { padding-inline: 0; font-size: .9375rem; }
#signup-form button[data-action="addCompanion"] { color: var(--green); }
#save-disclosure { line-height: 1.4; }
#attendance button { flex: 1 0 auto; max-width: 100%; text-align: center; }
#personal .manage button { padding-inline: 0; font-size: .9375rem; }
#personal .actions.manage { margin-top: .125rem; gap: 0 .5rem; justify-content: space-between; }
#personal .actions.manage button { min-width: 2.75rem; font-size: .84375rem; }
#personal .actions.manage:has(button[data-action="claim"][hidden]) { justify-content: start; }
#personal .actions.manage button[data-action="claim"] { color: var(--green); }
.runner-editor { min-inline-size: 0; border: 0; padding: 0; margin: 0; }
.runner-editor + .runner-editor { border-top: 1px solid var(--line); padding-top: .625rem; }
.runner-editor legend { padding: 0; margin-bottom: .35rem; font-size: .9375rem; font-weight: 650; }
.fields { display: grid; gap: .625rem; grid-template-columns: minmax(0, 1fr) minmax(0, .85fr); }
.fields label { display: block; font-size: .8125rem; color: var(--muted); margin-bottom: .2rem; }
.distance-fields { display: grid; gap: .375rem; grid-template-columns: minmax(0, 1fr) minmax(4rem, .75fr); align-items: end; }
#signup-form > .note { margin-top: .5rem; }
.field-error { color: var(--danger); font-size: .875rem; margin-top: .5rem; }

.private { display: grid; gap: .625rem; }
#meetup { display: flex; align-items: baseline; flex-wrap: wrap; gap: .125rem .625rem; padding-block: .625rem; }
#meetup-title { font-size: .875rem; color: var(--muted); }
#meetup-text { margin: 0; font-weight: 600; }
#roster-title { font-size: 1rem; }
.roster-header { display: flex; justify-content: space-between; flex-wrap: wrap; align-items: center; gap: 0 .375rem; }
.roster-header button { color: var(--green); font-size: .875rem; padding-inline: 0; margin-block: -.375rem; }
#roster-list li > div { display: flex; flex-wrap: wrap; gap: 0 .5rem; align-items: baseline; min-width: 0; }
#roster-list { padding: 0; margin: .125rem 0 0; list-style: none; }
#roster-count { color: var(--muted); font-weight: 550; }
#roster-list li { display: flex; flex-wrap: wrap; align-items: start; justify-content: space-between; gap: .125rem .5rem; padding: .25rem 0; border-bottom: 1px solid var(--line); }
#roster-list li:last-child { border-bottom: 0; padding-bottom: 0; }
.runner-name { font-weight: 650; overflow-wrap: anywhere; }
.runner-detail { color: var(--muted); font-size: .8125rem; }
.runner-status { color: var(--muted); font-size: .8125rem; padding-top: .1rem; }
.runner-status[data-status="arrived"], .runner-status[data-status="finished"] { color: var(--green); }

.footer { margin-top: .625rem; padding: .125rem 0; border-top: 1px solid var(--line); }
.footer-links { gap: 0 .875rem; }
.footer-links button { font-size: .875rem; padding-inline: 0; }
.footer .downloads, .footer .secondary-links { display: contents; }
.footer { display: flex; align-items: center; flex-wrap: wrap; column-gap: .875rem; }
.footer #manual-copy { flex-basis: 100%; }
.footer #share-actions { margin-inline-end: auto; }
.footer #app-link { color: var(--green); }
.footer-links a { display: inline-flex; align-items: center; min-height: 2.75rem; font-size: .875rem; }
.footer-links a + a { color: var(--muted); }
#manual-copy { margin-bottom: .75rem; }
.notice { margin-top: 1rem; }
#toast { position: fixed; z-index: 1; inset: auto 1rem max(1rem, env(safe-area-inset-bottom)); display: flex; justify-content: center; pointer-events: none; }
#toast span { color: #edf5ed; background: #26352a; border: 1px solid var(--input-line); border-radius: .6rem; padding: .625rem .875rem; overflow-wrap: anywhere; max-width: 33rem; }
#toast span:empty { display: none; }

@container (max-width: 16.75rem) {
  .counts { grid-template-columns: 1fr; }
  .counts > div { flex-direction: row; justify-content: space-between; gap: .5rem; padding: .125rem .625rem; }
  .counts > div + div { border: none; }
}
@media (min-width: 47rem) {
  body { padding-inline: 2rem; }
  .content.has-private { grid-template-columns: minmax(0, 1.08fr) minmax(0, 1fr); }
  main:has(.content:not(.has-private)) { max-width: 35rem; }
}
@media (max-width: 21rem) {
  .fields { grid-template-columns: minmax(0, 1fr); }
}
`;
