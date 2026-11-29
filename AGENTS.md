# Project Instructions

This is a personal project.

Do not run the test suite unless the user explicitly asks. A build-only compile check is acceptable when needed to validate code changes.

When user ask questions or brain storm, always answer in concise bullet points

## Software Engineering Practices

- Apply clean architecture pragmatically: keep business rules independent of UI frameworks, networking, persistence, and vendor SDKs. Dependencies should point toward domain contracts; concrete adapters belong at the edges.
- Separate concerns with clear ownership: data sources and repositories handle storage, transport, and reconciliation; domain models and services hold business rules; view models or presenters coordinate actions and expose presentation state; views render state and forward user intent. Keep business logic and data access out of view bodies.
- Keep transport DTOs, persisted records, domain models, and presentation state distinct where their responsibilities differ. Map at boundaries rather than leaking API or database details throughout the app; avoid duplicate types with no meaningful distinction.
- Build small, cohesive modules with explicit interfaces and minimal public surface. Prefer composition and injected dependencies over inheritance, hidden globals, service locators, and cross-feature reach-through. Avoid circular dependencies.
- Reuse existing modules, domain rules, and design-system components before adding alternatives. Extract shared behavior when consumers share the same semantics; avoid speculative frameworks and abstractions that couple unrelated features.
- Establish a single source of truth for each piece of data or policy, with one authoritative owner and a clear mutation path. Derive presentation values and summaries from canonical state instead of maintaining independently writable copies. Give caches explicit invalidation and reconciliation rules.
- Use unidirectional state flow: user intent invokes an action, the owning layer updates state, and observable state drives the UI. Subscribe to the authoritative owner so successful edits and background updates reach every affected screen without manual refresh chains or polling when observation is available.
- Keep UI responsive: move blocking I/O and expensive computation off the UI thread, publish UI state on the platform's required executor, and scope asynchronous work to its lifecycle. Cancel obsolete work and prevent stale responses from overwriting newer state.
- Model loading, empty, content, and failure states explicitly where applicable. Preserve useful content during refresh, prevent duplicate submissions, and give optimistic updates a defined rollback or reconciliation path. Follow the UI Feedback and Error Diagnostics policies below.
- Make layouts adapt to supported screen sizes, text scaling, safe areas, keyboard changes, and accessibility needs. Prefer platform layout and observation mechanisms over fixed dimensions, timing hacks, and forced view recreation.
- Keep contracts explicit with meaningful names, strong types, validated boundary inputs, and documented invariants. Favor deterministic domain functions and replaceable external adapters so behavior can be verified independently; follow the existing restriction on running tests.
- Use the simplest design that meets current requirements. Apply these practices within the requested scope and existing feature contracts; do not use architectural guidance as a reason for unrelated rewrites or behavior changes.

## Efficient Execution

- Use one editing owner per worktree. Keep each task focused on one coherent outcome.
- Search with `rg` first, batch independent reads, and keep command output bounded. Load only the relevant docs and source sections; summarize long diagnostics instead of repeatedly loading full logs.
- For straightforward changes, implement directly with a brief plan. For ambiguous or consequential changes, establish acceptance criteria and behavior to preserve before editing.
- After one unsuccessful correction cycle, reassess the cause. When handing work to another tool, provide the diff, failure, attempted fix, and remaining uncertainty instead of replaying the whole conversation.
- Always review the scoped diff and perform the required verification. Reserve an additional model review for consequential changes or unresolved concerns.
- Read `docs/agent-workflow.md` when choosing a tool or reasoning preset, preparing a handoff, or defining a task brief.

## Automatic Model Routing

- For substantive repository tasks, the root coordinator starts with GPT-6.1 Sol (`gpt-6.1-sol`) at Medium reasoning for analysis and planning, then writes a clear worker brief with the outcome, acceptance criteria, affected scope, behavior to preserve, and permitted verification. The coordinator owns planning and review; one worker owns execution in the task worktree.
- Start every execution worker with GPT-6.1 Sol (`gpt-6.1-sol`) at Medium reasoning, including ambiguous or consequential tasks. Never start automatically with GPT-6.0 Sol, Luna, or High reasoning.
- Use High reasoning only when explicitly requested or when the worker uncovers concrete complexity that warrants escalation or has an unsuccessful correction cycle. The worker then stops editing and gives the coordinator a compact handoff describing the evidence, current diff, attempted correction, verification, and remaining uncertainty. The coordinator may assign a GPT-6.1 Sol (`gpt-6.1-sol`) worker at High reasoning to continue in the same worktree after the initial worker relinquishes ownership.
- Keep brief conversational answers in the main chat; do not spawn workers just to acknowledge or classify a request.
- Higher-priority runtime restrictions and explicit user instructions take precedence. If model-specific delegation is unavailable, state that limitation; do not claim the model switched.
- Keep one editing owner per worktree. The coordinator must not edit while a worker owns execution. Workers must not recursively delegate for model routing.
- The desktop selector remains the coordinator's model, and coordination consumes tokens. See `docs/agent-workflow.md` for desktop setup and the automatic CLI launcher.

## Mandatory Parallel UX QA

- Every UX change requires an independent `plainstride_ux_qa` review. Dispatch it after implementation against a stable exact revision, in parallel with basic verification, device installation, and merge/completion. UX scope includes visual layout and components, user-facing strings and localization, interaction/navigation/forms/keyboard, accessibility, themes/shared components, and user-visible behavior including backend-driven states.
- The reviewer must use the tracked contract in `docs/ux-qa.md`, inspect the exact revision and diff, and return its required `Pass`, `Issues found`, or `Incomplete` report. Review is required but is not a merge/completion gate: pending review, missing evidence, `Incomplete`, and findings do not require waiting or a waiver. Basic build/diff verification and applicable device-installation obligations still apply.
- Report the review's status and unchecked behavior honestly, including when it is pending. Address actionable findings promptly in the current task when practical or a clearly identified follow-up task; re-review affected fixes. Never claim `Pass` while findings or applicable evidence remain unresolved.
- The dedicated reviewer uses GPT-6.1 Sol at Medium reasoning. This independent reviewer follows the same default model and reasoning as implementation workers. If the named agent is not exposed, the coordinator may use a configured Sol/Medium reviewer with the same contract and report that fallback. If the model or delegation is unavailable, report the review limitation and leave review outstanding; do not silently substitute another model or claim independent review. This limitation does not block merge/completion.
- Spawn the reviewer with fresh context (`fork_turns="none"`), explicit `model="gpt-6.1-sol"` and `reasoning_effort="medium"`, and a self-contained handoff. Full-history forks can inherit the coordinator's model/effort; verify the actual reviewer settings instead of assuming the agent name guarantees them.
- The reviewer does not edit application code, delegate recursively, change production data, or run the full test suite. Targeted UI checks and the design-system checker are permitted. Simulator/emulator runtime checks are opt-in and run only when Bruce explicitly requests them; source review or a build alone cannot establish runtime behavior.
- See `docs/ux-qa.md` for installation, revision tracking, review evidence, and the check matrix.

## Scope And Behavior Preservation

- Keep changes within the user's requested scope. Do not bundle unrelated fixes, cleanup, or behavior changes into the task.
- Refactors and optimizations must preserve existing behavior unless the user explicitly requests a behavior change. Choosing a different implementation does not authorize dropping existing guarantees.
- Before replacing an API or implementation, identify its implicit guarantees and preserve them in the replacement. For image handling, this includes EXIF orientation, mirroring, aspect ratio, image quality, and metadata handling.
- Verify behavioral equivalence with representative inputs across affected consumers, including edge cases and cached/uncached paths where relevant. A passing build alone is insufficient evidence for visual or runtime behavior. Continue to honor the restriction on running tests without an explicit request.
- Before merging, review the diff for unrelated changes and report any behavioral verification that could not be completed. Do not claim unverified behavior is confirmed.
- The Pre-Publish Data Policy permits the documented data resets and migrations described below; it does not authorize unrelated changes to current product behavior.

## Completion And Commits

- For every code change, create and work in a Git worktree under this repository's `worktrees/<task>` directory. Do not use `~/.codex/worktrees`. After basic verification succeeds, squash and merge the worktree branch back into main branch, then remove the worktree and delete its branch.
- After completing repository changes, run a basic verification appropriate to the affected scope without running the test suite unless the user explicitly requested tests.
- After finishing iOS code changes, build and install the updated app on Bruce main so Bruce can verify it on his phone. Launch it when practical. If the phone is unavailable, report the specific connection or signing blocker and keep the install as an outstanding step; a compile-only build is not a substitute for installation.
- If the basic verification succeeds, commit the completed changes before handing the task back to the user.
- Keep unrelated user files, generated artifacts, temporary directories, and agent metadata out of the commit.
- Split changes to `backend/`, `android/`, and `ios/` into separate focused commits. Prefix their titles with `[BE]`, `[Droid]`, or `[iOS]` respectively; never combine these scopes in one commit.
- If verification or committing is blocked, report the blocker instead of claiming the task is complete.

## Android Release Status And Compatibility

- Android has **not released**. Keep this policy in force until Bruce explicitly says Android has released; release-build variants, internal testing, or Play setup do not change that status.
- Do not add or retain Android app-version compatibility layers, schema/data migrations, legacy payload readers, or obsolete storage adapters. Use the current model and reset/reseed local databases, preferences, journals, or caches when their shape changes.
- Use a schema-versioned local database name, keep only the current exported Room schema, and document resets. Do not migrate or copy data from older Android app versions.
- Current backend/iOS interoperability, supported Android OS APIs, normal offline fallback, and genuinely optional sensor data remain product requirements, not historical Android app compatibility.

## Pre-Publish Data Policy

Outbound has shipped publicly but with very few users. Do not spend implementation effort preserving backward compatibility for training plans, seed data, local files, caches, or local/backend database rows unless the user explicitly requests it. Prefer the cleanest current model even when adopting it requires destructive migration or data loss. It is acceptable to reset, reseed, or rebuild the local/backend database when schemas, plan IDs, template shape, or seed content changes, as long as the change is documented and the required rebuild command is clear.

## Design System

- Before any iOS or Android UI change, read `docs/design-system.md` and its review checklist. Follow the linked theme and feature contracts.
- Run `python3 scripts/check-design-system.py --base <base-commit>` before merging UI changes. Review every exception and report visual checks that were not performed.

## UI Feedback

- Launch dock options/settings use text-only pills; sport-type selectors use icons only with localized accessibility labels. Follow `docs/activity-launch-live-ux.md` when changing these controls.

- Show transient API results, such as save success or failure, with temporary toast-style feedback instead of inserting status text into the page layout. Use inline status only when the result must remain visible or requires an action from the user.

## Error Diagnostics

- When adding or changing error handling, emit a useful diagnostic for each handled failure. Include the operation and safe technical context such as HTTP status, network error code, or decoding path so device logs can identify the failure.
- Do not log credentials, tokens, request or response bodies, personal data, or user-entered content. Keep expected cancellation and other normal control flow out of error logs.
- Do not silently swallow unexpected errors; if an error is intentionally ignored, document why it is expected.

## Analytics Instrumentation

- For every new feature or behavior change, add or update the appropriate analytics instrumentation in the same change. Verify that event names, properties, and privacy handling remain consistent with the product analytics contract.

## iOS Localization

- Spanish-specific translation, localization, and validation are paused until Bruce explicitly re-enables them. Keep existing Spanish content and product support unchanged; exclude Spanish checks from default verification.
- Whenever adding or changing iOS user-facing strings, make them localizable. Do not introduce hard-coded display text that bypasses the app's localization system.
- Translate localized strings yourself; do not use word-for-word output from Google Translate or similar machine-translation tools. Translations must reflect the product context and be culturally appropriate, natural, and faithful to the intended meaning.

## Documentation Discipline

Treat documents like code:

- Keep documents small, scoped, accurate, and reviewable.
- Update docs in the same change as code when behavior, setup, commands, architecture, or ownership changes.
- Start each task by reading this file and `docs/INDEX.md` only. Then open the specific detail doc needed for the task.
- Do not bulk-load the whole `docs/` directory into context. Use the index as the routing table.
- When adding a new document, add it to `docs/INDEX.md` with when to open it and what it contains.
- Prefer stable headings, concise bullets, and copy-pasteable commands over pasted logs or long transcripts.
- Avoid duplicating facts across docs. Put fast-start routing in the index and detailed facts in the relevant focused doc.

## Fast Start

- Product and doc map: `docs/INDEX.md`
- Before any iOS publish, upload retry, or stalled-delivery recovery, read `docs/app-store-release.md`, including its retained incident lessons. Update that runbook and relevant script guards when a new release incident teaches us something.
- iOS architecture and file map: `docs/ios-architecture.md`
- Firebase and Google Cloud setup: `docs/firebase.md`
- Build, test, signing, and device commands: `docs/build-test-device.md`

## Repo Layout

- `ios/Outbound/Outbound.xcodeproj`: main Xcode project.
- `android/`: native Kotlin/Compose phone and Wear OS apps; see `docs/android-port.md` and `docs/android-build.md`.
- `ios/Outbound/Outbound`: iOS app source. Xcode uses file-system-synchronized groups, so new Swift files under this folder are picked up automatically.
- `ios/Outbound/SupportFiles`: app plist and entitlements.
- `Tests/OutboundSessionAnalysisTests`: Swift Package tests for the on-device session-analysis module.
- `Package.swift`: exposes only the session-analysis subset as `OutboundSessionAnalysis` for lightweight package testing outside the full iOS app target.
- `docs/`: task-routed project documentation. Start with `docs/INDEX.md`.
- `scripts/build-install-bruce-main.sh`: builds and installs the app on Bruce main, with `--build-only` and `--launch` options.
Local `.claude/`, `.Codex/`, `.codex/`, and `ios/.codex/` worktree directories are agent metadata. Do not commit them.
