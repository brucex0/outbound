# Plainstride UX QA

Every UX change receives an independent review. UX includes visual layout and components, strings/localization, interaction/navigation/forms/keyboard, accessibility, themes/shared components, and visible behavior, including backend-driven states. Review runs in parallel with basic verification, device installation, and merge/completion; `AGENTS.md` defines this workflow and reviewer routing. QA is required but does not gate merge/completion.

## Reviewer setup

- The canonical custom-agent definition is `config/codex/agents/plainstride-ux-qa.toml`. Install it in personal Codex configuration with:

  ```sh
  python3 scripts/install-plainstride-ux-qa.py
  ```

- The installer uses Python 3.11 or newer for the standard-library `tomllib` parser.
- Installation targets `~/.codex/agents/plainstride-ux-qa.toml`, is repeatable, and refuses to replace different content unless explicitly passed `--force`. Use `--destination /tmp/agents` to inspect or verify an isolated installation.
- Start a fresh Codex session so it discovers the personal agent definition. If the named agent is unavailable, the coordinator may spawn a configured GPT-6.1 Sol reviewer at Medium reasoning with this same contract. Record the actual model and reviewer path. If that model is unavailable, report the review limitation and leave review outstanding; do not substitute or claim an independent review. Continue the authorized implementation/merge workflow.
- Spawn with `fork_turns="none"`, `model="gpt-6.1-sol"`, and `reasoning_effort="medium"`. Supply a self-contained handoff and the tracked agent instructions if using the fallback. Verify the actual session model/effort: a full-history fork can inherit the coordinator's settings even when a custom role was selected.

## Review scope

Every UX change gets independent review; choose depth from the changed behavior rather than running an exhaustive matrix by default.

- **Focused (ordinary changes):** inspect the exact diff, relevant supplied contracts/reference screens, and evidence for the changed screen/critical interaction. Check hierarchy, primary/secondary actions, affected states, and relevant accessibility/localization risks. Select a failure case when applicable. A small styling/copy change does not require a full theme/device/navigation sweep or new mirroring tests.
- **Deep:** new navigation, genuinely novel flows, shared components, recording, persistence, consequential behavior, or unresolved risk. Expand coverage to affected consumers and relevant save/cancel/retry/restart/offline, keyboard, text scaling, theme, or accessibility cases. State the risk driving each expansion; deep review does not automatically mean every device, state, or suite.

The table below is a selection aid, not a mandatory exhaustive checklist. Record selected checks and results; omit unrelated areas without a paragraph for each `N/A`. Briefly explain material exclusions or unsupported behavior. Spanish-specific translation and validation remain paused; preserve existing resources and localizable strings.

| Risk area | Select when relevant |
| --- | --- |
| Project contracts | Shared components/tokens, semantic colors, typography, spacing, hierarchy, feature contracts, localization, design-system guardrail. |
| Layout/themes | Changed layout at narrow width or large text; affected appearance/theme pair and reactive changes; clipping, wrapping, scrolling, reachable actions. Shared styles merit broader consumer/theme coverage. |
| Accessibility | Affected names/labels, focus, touch targets, contrast, non-color meaning. Runtime screen-reader claims need runtime evidence. |
| Keyboard/input | Edited forms: focus, scrolling/dismissal, save/cancel reachability, draft retention. |
| State/interaction | Changed navigation, loading/empty/error; authoritative state/mutation/persistence; relevant duplicate save, cancel, retry, restart, offline or stale response. |

## Evidence and runtime checks

Narrow simulator/emulator inspection of the changed screen and critical interaction is authorized by default. Use a dedicated simulator/emulator and isolated synthetic/local data; preserve existing user simulator state. Include a relevant failure case, using a named bounded UI test if useful. Focused regression tests for changed business/state logic are permitted; the full test suite still requires an explicit request. Do not add tests that merely mirror trivial styling/copy. See `docs/build-test-device.md` for commands and isolation details.

The implementation owner normally supplies inspected screenshots/results and identifies the runtime owner. Reuse adequate evidence from the exact revision; the reviewer inspects it independently and runs only a missing targeted check that resolves a concrete risk. Do not repeat environment discovery, load unrelated contracts, or duplicate runtime runs. Capturing a screenshot is not visual verification: inspect the image and report what it supports. Broaden runtime checks only for the selected risks. Unsupported camera/GPS/audio/paired-device or other hardware behavior remains explicitly unverified; simulator fixtures cannot establish it.

## Handoff and report

Dispatch after implementation reaches a stable exact revision, in parallel with build/diff verification, device installation, and merge/completion. Supply exact base/review revision, worktree or durable commit, diff fingerprint, affected platforms/screens, tiny brief/reference, selected review level/risks/checks, relevant contracts, and available evidence with what was inspected and by whom. The reviewer inspects the exact diff rather than relying on the summary. Keep one editing owner; the reviewer does not edit application code, recursively delegate, change production data, or run the full suite. Targeted UI checks and `python3 scripts/check-design-system.py --base <pre-change-commit>` are permitted.

Prefer committed revisions so review can finish after worktree removal. For a dirty snapshot, fingerprint staged/unstaged changes and new untracked source files, and preserve the snapshot until review finishes. Later UX edits require re-review of the affected part at its new exact revision; they do not delay merge. Record both reviewed and merge commits for traceability.

Return one status, scoped explicitly to the selected review/checks:

- `Issues found`: any actionable defect or source-level risk remains, even when evidence is missing. Distinguish observed defects from source-level risks; give severity, reproduction/trigger, expected and actual behavior.
- `Incomplete`: no actionable finding, but evidence for a selected applicable check is missing. Name the missing check and blocker.
- `Pass`: no unresolved findings and adequate evidence for all selected applicable checks. Name the reviewed scope; this is never a universal UX/runtime claim.

Include base/revision and diff fingerprint, affected screens/platforms, review level/risks and contracts, inspected evidence, concise selected check results, findings, and material unchecked behavior. Source review/builds alone never prove runtime, visual, accessibility, keyboard, or device behavior. An unperformed selected runtime check remains `Not run`, not passed from source.

Review does not gate merge/completion: pending review, missing evidence, `Incomplete`, findings, or reviewer unavailability require no wait or waiver. Basic build/diff verification, design-system checks, and applicable device-installation obligations still apply. At handoff the coordinator reports the available status (`Pending` is a progress label, not a reviewer verdict) and unchecked behavior. Keep outstanding review running and surface its report when it arrives. Address actionable findings promptly in this task when practical or an identified follow-up, then independently re-review affected fixes; delivery never converts missing evidence into `Pass`.

## Setup dry run — 2026-11-09

- A fresh Codex CLI session discovered the installed `plainstride_ux_qa` custom role. The reviewer session recorded `gpt-6.1-sol` with `medium` effort.
- The first full-history fork inherited Luna/Low. The corrected fresh-context spawn with explicit model/effort was verified; use that launch pattern above.
- An isolated editing-sheet fixture returned `Issues found`: Save only dismissed, fixed dimensions and disabled keyboard avoidance risked reachability, text/control sizing risked accessibility, and translations were missing. No fixture was added to application code.
- A retrospective source review of iOS Today change `ce2cdc29..aa406891` also returned `Issues found`, flagging shared-primary-button reuse and step-level pace-removal disclosure. Those concerns remain follow-up items; runtime reachability was not established and this setup did not change that implementation.
- Both reports explicitly marked applicable device/layout/keyboard checks unperformed. This verified reviewer discovery, routing, and source-review reporting, not runtime UX correctness. No app builds, test suite, device changes, production access, or CI changes were performed.
