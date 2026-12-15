# Coding Agent Workflow

Use this for tool selection, Codex reasoning presets, task briefs, and handoffs. `AGENTS.md` remains the canonical project policy.

## Tool Ownership

| Work | Starting tool |
| --- | --- |
| Coordinator and general implementation | GPT-6.1 Sol at Medium reasoning |
| Standalone automated testing (running/debugging tests as the primary task) | GPT-6 Luna (`gpt-6-luna`) at Medium reasoning, Standard service |
| Browser-control execution, with the required browser tool available | GPT-6 Luna (`gpt-6-luna`) at Medium reasoning, Standard service |
| Independent UX QA review | GPT-6.1 Sol at Medium reasoning |
| Explicit or evidence-based escalation | GPT-6.1 Sol at High reasoning, using a compact handoff when ownership changes |

The root coordinator starts at Medium for analysis and planning, then gives the worker an outcome, acceptance criteria, behavior to preserve, and permitted verification. Start general implementation workers with Sol/Medium regardless of initial ambiguity; route standalone testing and browser-control execution to Luna/Medium/Standard. Never start automatically with GPT-6.0 Sol or High reasoning. Use High only when explicitly requested or after concrete complexity or an unsuccessful correction cycle warrants escalation.

- Keep one editing owner per worktree. Do not send every task through every tool.
- OpenCode uses the root `AGENTS.md`; `CLAUDE.md` directs Claude-compatible tools to the same rules. OpenCode is optional; this setup adds no provider credentials or paid plan.
- Give a new tool the specific task and a compact handoff. After one failed correction cycle, reassess or escalate instead of repeating blind retries.
- Use Standard service normally. Choose Fast explicitly when the saved waiting time justifies its additional usage.

## Local Codex Presets

The named Sol CLI profiles are separate from the personal root/default model setting. They use these profile files:

- `~/.codex/simple.config.toml`: GPT-6.1 Sol, Medium reasoning, Standard service; initial execution preset.
- `~/.codex/routine.config.toml`: GPT-6.1 Sol, Medium reasoning, Standard service; equivalent routine/coordinator preset.
- `~/.codex/deep.config.toml`: GPT-6.1 Sol, High reasoning, Standard service; reserve for explicit or evidence-based escalation.
- CLI: `codex --profile simple`, `codex --profile routine`, or (after escalation) `codex --profile deep` from the project directory.
- Use Simple or Routine for initial execution. Move to Deep only when explicitly requested or after concrete complexity or an unsuccessful correction cycle warrants it; pass a compact handoff if ownership changes.
- In the desktop app, select the equivalent model, reasoning, and Standard speed in the chat controls. Existing chats may retain their settings; CLI profiles are not desktop preset buttons.

These personal settings are outside Git. Other contributors can create equivalent profile files using:

```toml
model = "gpt-6.1-sol"
model_reasoning_effort = "medium" # Use "high" only for the deep escalation preset.
service_tier = "default"
```

Profile syntax: [official Codex configuration](https://developers.openai.com/codex/config-reference/).

## Automatic Routing

The routing criteria and worker ownership rules live in `AGENTS.md`. The coordinator and general implementation workers start with Sol/Medium; standalone automated testing and browser-control execution use Luna/Medium/Standard. Escalate to Sol/High only when explicitly requested or after evidence of concrete complexity or an unsuccessful correction cycle. Instructions do not change the desktop model selector.

For mixed work, keep Sol coordination and implementation, then give a fresh-context Luna worker (`fork_turns="none"`, explicit `model="gpt-6-luna"` and `reasoning_effort="medium"`, Standard service) a separate testing or browser execution handoff with the exact revision, bounded checks/actions, existing evidence, and required tools. Routine verification commands remain in scope for implementation workers; do not create a handoff for every test command. A browser handoff requires the browser tool in the receiving session: selecting Luna or using the CLI browser route does not install or expose browser control. If a delegated Luna worker lacks the tool, use a Luna chat with the required surface when available. Report any model/tool-access blocker; do not silently substitute another model or claim Luna executed unavailable work. Routing applies to sessions/phases, with no automatic model switch per tool call.

Independent UX QA is a required parallel task, not a merge/completion gate: dispatch `plainstride_ux_qa` against a stable exact implementation revision while basic build/diff verification, device installation, and merge proceed. Pending review, missing evidence, `Incomplete`, findings, or reviewer unavailability do not require waiting or a waiver. Report status and unchecked behavior honestly; address actionable findings promptly in the current task when practical or an identified follow-up, and re-review affected fixes. Basic verification and the connected-phone installation policy in `AGENTS.md` still apply.

`plainstride_ux_qa` uses GPT-6.1 Sol at Medium reasoning as documented in `AGENTS.md`. Focused review is the default; deep review is reserved for higher-risk changes. Narrow simulator/emulator checks are authorized under `AGENTS.md`. Follow `docs/ux-qa.md` for setup and the evidence-based review contract. The agent's TOML template is tracked at `config/codex/agents/plainstride-ux-qa.toml`; install it in personal Codex configuration with `scripts/install-plainstride-ux-qa.py` (use `--force` after reviewing a differing installed definition). Start a fresh Codex session to discover it. If it is not exposed, a configured Sol/Medium reviewer can be spawned using the same contract; report the actual model and path. If model/delegation is unavailable, report the review limitation and leave review outstanding. Do not replace this independent reviewer with an implementation worker or self-review.

The Sol reviewer evaluates exact-revision evidence and may request additional Luna testing/browser execution through the coordinator, without recursively delegating. Routine bounded checks remain permitted for the reviewer. Luna execution does not replace independent UX review.

Use a fresh-context reviewer with explicit model/effort, as described in `docs/ux-qa.md`; a full-history fork can inherit the coordinator's settings. Confirm the actual session settings before accepting the review.

### Platform-scoped specialists

One execution worker remains the default. For a scoped task, select `plainstride_backend`, `plainstride_android`, or `plainstride_ios`; multi-platform work merits multiple specialists only when meaningful chunks are independent after interface/UX agreement. Profiles narrow instructions and discovery, not filesystem permissions. The coordinator owns the end-to-end result, API/shared resource decisions, integration order, and final verification. Assign each shared contract/resource to exactly one owner; dependent clients receive its agreed contract before editing.

Tracked definitions live in `config/codex/agents/`. Install all four profiles, including independent UX QA, with Python 3.11+:

```sh
python3 scripts/install-plainstride-agents.py --destination /tmp/plainstride-agents-preview
python3 scripts/install-plainstride-agents.py
```

The installer validates all inputs and existing targets before writing; identical files are unchanged and differing definitions require review plus explicit `--force`. It does not edit root model settings. The existing UX-only installer remains available. Start a fresh Codex session to discover roles. Roles specify Sol/Medium; service tier follows the root, so confirm Standard there. Installation alone does not demonstrate runtime discovery.

In an already-running session without the new roles, use a configured Sol/Medium worker with fresh context (`fork_turns="none"`), explicit model/effort, the selected profile's exact instructions, and a compact task handoff. Report this fallback and actual settings rather than claiming a named role was available or the coordinator model switched. If the required model/delegation is unavailable, report the limitation.

- Give each specialist one worktree and explicit files/responsibility, base, outcome, acceptance criteria, preserved behavior, shared contract owner, and permitted checks. Workers do not recursively delegate. The lead does not edit in owned worktrees.
- Use compact results with exact revisions/diffs, selected verification/evidence, corrections, and unresolved issues. Integrate in dependency order; preserve platform-scoped commits and the existing squash/cleanup policy. Do not replay broad discovery for each worker.
- Reserve capacity for independent UX QA as workers finish. At a four-agent limit, a lead plus three specialists fills capacity: dispatch required QA as a slot becomes free against a stable exact diff, alongside remaining verification/integration. Do not exceed capacity or treat waiting for a slot as a QA pass. QA remains required and nonblocking under the policy above.
- Coordinate one runtime evidence owner per affected flow. Reviewer inspection stays independent; adequate exact-revision evidence can be reused. Required checks and honest pending/unchecked status stay the same for one worker and multiple specialists.

Use [the prospective pilot](agent-workflow-evaluation.md) to evaluate this routing before making it the default for broader work. Setup is not evidence of a speed or cost improvement.

### Desktop

1. Open this repository in the app and start a new chat so the updated project instructions load.
2. Start the coordinator with GPT-6.1 Sol at Medium reasoning.
3. For substantive tasks, provide a clear brief and dispatch general implementation to Sol/Medium; use Luna/Medium/Standard for standalone automated testing and browser-control execution, including separate execution phases in mixed tasks when the necessary tools are available. Use High only when explicitly requested or after concrete complexity emerges or a correction attempt fails; pass a compact handoff and let the initial worker relinquish worktree ownership first.
4. Inspect the worker activity to confirm the requested model was used. If the runtime disallows delegation or lacks model access, it must report the limitation. A higher-priority runtime restriction can override this project policy.

The coordinator still consumes tokens. Short conversational answers stay in the main chat to avoid worker overhead. Current chats may retain earlier instructions; this is an instruction-driven workflow, not guaranteed product-level automatic routing.

### Terminal launcher

From the repository root:

```sh
./scripts/codex-auto.py "Fix the typo in the setup instructions"
./scripts/codex-auto.py "Investigate why offline sessions fail to sync"
./scripts/codex-auto.py --task-file /path/to/task.txt
./scripts/codex-auto.py --route testing "Run and debug the named regression tests"
./scripts/codex-auto.py --route browser "Check the specified flow in the browser"
```

- Requires Python 3 and the signed-in Codex CLI. The launcher checks `PATH`, then the standard ChatGPT app CLI paths on macOS. Existing account model access and usage limits apply; no separate API key is added.
- Select `--route testing` or `--route browser` to start GPT-6 Luna (`gpt-6-luna`) at Medium reasoning with Standard service. Default/general launches retain GPT-6.1 Sol at Medium/Standard. There is no classifier call or keyword heuristic. Include necessary task context because the new session does not carry this chat's history.
- The launcher prints the route and opens interactive Codex with explicit model, reasoning effort, and service tier. Existing authentication and permission settings remain in force. Repository worktree/commit rules still apply.
- The browser route selects the model only; it requires browser tools to be exposed in that CLI session. Use a Luna desktop chat with the required surface if the needed tool is desktop-only; report any model/tool-access blocker rather than silently substituting another model.
- Legacy `--route auto`, `--route simple`, and `--route complex` arguments are retained; all use the same Sol/Medium initial settings. An unavailable execution model is reported by Codex; the launcher does not silently substitute another model.
- Routing happens once per launch. Follow-ups remain in that interactive session. If escalation is explicitly requested or concrete complexity or a failed correction warrants it, prepare a compact handoff before changing ownership. The launcher does not change the primary session's model automatically.
- To inspect a decision without executing the task or making any model call: `./scripts/codex-auto.py --route-only "your task"`.
- Use `codex resume` for an existing CLI conversation. Run the launcher again for a new, independently routed task.

The launcher passes model settings explicitly, so it works without installing profile files. Luna routes use `gpt-6-luna`; legacy routes retain the Sol preset settings.

Official reference: [model-specific subagents](https://learn.chatgpt.com/docs/agent-configuration/subagents#choosing-models-and-reasoning).

## Task Brief

Keep this in the existing worker handoff or task record; routine changes do not need a separate design document.

```text
Outcome, affected component/files, acceptance criteria:
Behavior to preserve:
UX (if affected): entry -> action -> result; primary action when a next step is needed;
  exact good existing screen/component reference; relevant loading/error/cancel states.
Engineering preflight (where applicable): authoritative state owner -> mutation path;
  persistence boundary; async cancellation/stale-response handling.
Verification: selected review level and risk; changed screen/critical interaction;
  relevant duplicate-save/cancel/retry/restart/offline case; focused test identifiers.
```

Infer routine details from the repository; ask only for missing decisions that materially affect the result. Name an exact source/component or inspected screen as the reference, rather than “follow existing UI.” For a genuinely novel screen or flow, make a quick visual sketch or native preview before substantial implementation; use it to resolve hierarchy and interaction choices without adding a routine approval gate. Reuse the simple UI defaults in `docs/design-system.md`. The engineering preflight is a short ownership check, not a new architecture document or permission for unrelated rewrites. Select only applicable edge cases.

### Bounded visual polish

For UX work: **brief/sketch → implement → inspect actual screenshots → bounded polish → verify and independently review**.

- Use a quick visual inspection for copy or small UI changes; give novel screens and controls a closer pass. Inspect rendered screenshots rather than relying on source or capture alone.
- Check hierarchy, spacing, alignment, typography, visual weight and consistency with nearby controls. Include relevant narrow-width and large-text states.
- Make one deliberate presentation pass within the agreed design. Repeat only to correct a concrete issue revealed by inspection or review; avoid open-ended aesthetic iteration.
- Presentation refinements within the agreed design are authorized. Confirm changes to behavior, navigation, or scope before implementing them.
- Verify the polished screen and send its exact revision and evidence to the independent reviewer. Prior evidence remains useful for unchanged behavior; it does not prove the new layout.

Keep follow-ups for the same outcome in the same chat. Start a fresh chat when the objective changes.

## Verification and Handoff

- Follow the worktree and scoped-commit rules in `AGENTS.md`. Review the scoped diff and run appropriate build/static checks. Docs/config-only changes need no app runtime run.
- For UI changes, inspect the changed screen and critical interaction in an isolated simulator/emulator with synthetic/local data. Choose a relevant failure case and inspect screenshots. Use focused regression tests for changed business/state logic; avoid tests that mirror trivial styling/copy. Full-suite execution still requires an explicit user request. `docs/build-test-device.md` owns commands and isolation guidance; `docs/ux-qa.md` owns independent review levels and evidence.
- Supply exact revision, selected risks/checks, relevant contracts, reference screens, and inspected evidence to the independent reviewer. Reuse that evidence; arrange one runtime owner rather than repeating setup/runs. Report checks that could not be performed; compilation alone does not establish behavior or appearance.
- Install each affected mobile platform on Bruce’s connected matching phone as soon as its suitable build passes basic verification, in parallel with remaining QA/review. Proceed independently per platform. Use [iOS device installation](build-test-device.md#device-build-and-install) for Bruce main and [Android development installation](android-build.md#development-phone-install) for the matching signed Debug variant. Preserve app data, keep fixture UI tests on isolated simulators/emulators, and launch when practical. Report the installed revision/variant and actual install/launch outcome, or the precise blocker and outstanding step.
- Use an additional strong-model review for consequential changes or unresolved concerns. Do not repeat completed verification without a new change, failure, or concern.
- A handoff includes branch/worktree, outcome, changed files or diff, decisions, verification results, review status/limits, and any unresolved issue. Omit full conversation history and redundant logs.

## Workflow evaluation

The previous unfilled three-feature trial is superseded by the prospective matched-pair protocol in [agent-workflow-evaluation.md](agent-workflow-evaluation.md). Keep records in existing task handoffs; do not create extra feature work or repeat implementations just to fill the pilot. No feature results have been recorded.

Historical observation below predates pilot registration and is not a pilot result or evidence of savings.

| Feature / task record | Elapsed time | Correction rounds | Subsequently reported defects |
| --- | --- | --- | --- |
| Today expandable action rail (2026-12-02) | ≈40 min combined worktree execution; coordinator planning excluded | 5 corrective rounds and 1 requested polish pass; 3 additional rendering diagnostics were withdrawn after PNG pixel verification disproved apparent glyph loss | None subsequently reported yet; the confirmed issues were found during implementation/QA |
