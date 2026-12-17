# Scoped Specialist Pilot

Use before assigning already-authorized real work to compare the existing one-worker workflow (A) with scope-selected specialists (B). This is a small prospective pilot, not proof that specialization helps. No trial results exist yet. Record setup time/usage separately, excluded from task benefit claims.

## Register before implementation

Choose three matched pairs of distinct real tasks (six tasks total); do each task once. Match expected size, risk, affected platforms, dependencies, and verification burden. Register each pair's matching criteria and cohort order before its first implementation, then each task's acceptance criteria before its own implementation. The partner can be the next eligible authorized task matching those criteria; do not pick partners or relabel cohorts based on observed results. The next approved feature can start as the first B run without waiting for six tasks. Fill remaining slots as normal work arrives rather than inventing tasks.

| Pair | Execution order | Task IDs / existing handoffs | Expected size, risk, platforms, dependencies | Acceptance criteria and identical quality/verification policy | Registration time |
| --- | --- | --- | --- | --- | --- |
| 1 | B then A | B: Today persistent top-aligned rail (`.codex/today-persistent-rail.md` task handoff); A: next eligible authorized matching task | iOS only; medium size/risk, account-local preference plus overlay/animation; existing SwiftUI ownership; no API dependency | B: explicit-toggle persistence, map pass-through, separate top-aligned rail, retained Photo/group flow; focused state/UI checks, inspected normal/narrow/large-text evidence, deep independent QA, signed Bruce main install. A registers its acceptance before implementation with the same applicable quality policy. | 2026-12-03, before implementation |
| 2 | A then B | TBD | TBD | TBD | TBD |
| 3 | B then A | TBD | TBD | TBD | TBD |

- A: one execution worker with the existing compact handoff. B: select relevant platform profiles; one-platform work uses one specialist. Use multiple specialists only for meaningful independent chunks after interface/UX agreement. Both retain a lead and required independent QA.
- Use the model and reasoning defaults in `AGENTS.md` for both cohorts. Keep lead/worker/QA settings, Standard tier, acceptance criteria, focused checks, device obligations, and QA policy comparable. Record actual settings and any fallback, ownership change, or capacity wait. Never skip a required check to improve time.
- Log complexity surprises, task-size mismatch, outages, cache warmth, prior context, human availability, concurrent work, and model/tier changes as confounders. Keep blocked/incomplete runs visible; they are not successes. Explain deviations rather than silently replacing unfavorable tasks.

## Task scorecard

Copy this into the existing handoff/task record. Use ISO timestamps with timezone, minutes for durations, and `unknown` for unavailable values. Freeze initial scope/criteria before implementation; record later changes explicitly.

| Field | Record |
| --- | --- |
| Task / pair / cohort; registered scope, size, risk, platforms | |
| Acceptance criteria / named required checks; preimplementation registration timestamp | |
| Approval timestamp (or already-authorized task reference and timestamp) | |
| Execution start / merge / basic-check completion / selected quality-evidence completion timestamps | |
| Approval-to-merge / approval-to-quality-evidenced elapsed | Headline endpoint includes selected checks, independent QA, and resulting fixes at the final revision |
| Wait minutes and intervals: pre-start queue, human, tool/build, capacity/QA, external block | Mark overlapping intervals; do not sum overlaps or subtract waits from headline elapsed |
| Human interruptions after approval | Count and reason; distinguish user scope changes from agent clarification/correction |
| Lead / worker(s) / QA: actual model, effort, tier, role route | Include any fallback or settings change and its cause |
| Usage completeness: unavailable / partial / complete | Which participants, turns, retries and units are covered or missing |
| Usage rows (one per participant/run) | See accounting below |
| Correction rounds / integration defects | Trigger, affected scope, time/usage included; zero only if observed |
| Selected-check evidence | Exact revision, named check/result, inspected screenshot/runtime evidence where applicable |
| Independent QA status / pending checks / blocked requirements | Pending QA is not a pass; merge time is not verified time |
| Escaped defects | Initially unknown; reports, severity, attribution, and observation window below |
| Confounders / scope changes / outcome | Complete, incomplete or blocked; reason |

Basic-check completion covers required basic checks and applicable installation obligations. Independent UX QA remains required and nonblocking for delivery. The pilot's separate quality-evidence endpoint requires adequate evidence for all selected checks, completed independent QA where applicable, and resolution plus verification/re-review of resulting material findings at the final revision. If later QA finds a defect, move this endpoint to after its fix and affected rechecks; the earlier build or merge timestamp cannot hide that rework. Pending selected evidence has no quality-evidenced timestamp and cannot support a pilot gain claim. This measurement does not change merge/completion policy.

### Usage accounting

For each lead, execution worker, and QA run, record source/run identifier, model/tier, input tokens, cached input tokens, output tokens, reasoning tokens, actual attributable currency/credits if available, and completeness. Include corrections, retries, integration and later QA/fixes within the observation window. Snapshot usage at merge and quality-evidence completion, then update at the window close.

- Record subset semantics from the source: cached input is normally a subset of input; reasoning output may be a subset of output. Mark each relationship `subset`, `disjoint`, or `unknown`. Do not add subsets twice. Do not combine fields with unknown relationships into a fabricated total.
- Aggregate lead + workers + QA only when coverage is complete and nonoverlapping. A parent total may include child usage: establish that from the source or leave the combined total unknown. Keep partial participant rows useful without labeling them complete.
- Desktop per-participant usage may be unavailable: use `unknown`. An optional CLI source is the `turn.completed` usage event from `codex exec --json`, when already using CLI for authorized work; it reports input/cached-input/output/reasoning-output fields. Preserve its run boundaries and verify subset/child aggregation semantics before totaling. Do not launch extra model calls merely to measure usage. See [official noninteractive documentation](https://learn.chatgpt.com/docs/non-interactive-mode).
- Local session token counters, if available, require start/end deltas for this task; whole-chat cumulative totals are not task usage. Establish child coverage and field semantics before aggregation. Do not expose transcript contents while collecting counters.
- ChatGPT account limits and global percentage changes are not attributable task costs. Raw tokens are a usage proxy affected by model, caching and tier; report categories/settings alongside them. Claim dollars/credits only from actual attributable data, with units/source. Do not price account-plan tokens as API dollars.

## Observation and provisional decision

Use equal seven-day escaped-defect observation windows starting at each task's quality-evidence completion. Record start/end and actual reports; until the window closes, defects are unknown, not zero. At close, “none reported during this window” means only that; unobserved hardware or users remain unverified. Record fixes for subsequently reported defects as additional rework and usage, without restarting the window to erase the report. Keep windows incomplete if selected verification never completes.

After all three pairs, compare within-pair and aggregate approval-to-quality-evidenced elapsed time and nonoverlapping total usage only for complete, commensurate metrics with adequate selected-check/QA evidence and closed equal windows. Report all excluded/incomplete tasks and why; do not use a favorable subset to call the whole pilot a success. Also show approval-to-merge, basic-check completion, waits, corrections, interruptions, and reported defect severity/count so fast merges cannot hide missing checks.

Predeclare a tentative preference for B only if quality and human interruptions do not worsen, and either:

- Aggregate elapsed time is about 20% lower with no more than 10% higher aggregate usage; or
- Aggregate usage is about 20% lower with no more than 10% higher aggregate elapsed time.

If time or total usage is missing/noncommensurate, either threshold is unevaluable; report available evidence and retain the default rather than assert savings. Model or reasoning changes can make a pair noncommensurate. Three pairs cannot establish statistical certainty or erase task mismatch/learning effects. Any routing preference is provisional and reversible; preserve one-worker execution when extra coordination is not justified.
