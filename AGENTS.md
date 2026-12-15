# Project Instructions

This is a personal project.

Focused regression tests for changed business/state logic and named, bounded UI checks are permitted by default. Run the full test suite only when the user explicitly asks. Do not add tests that mirror trivial styling or copy changes; build-only compile checks remain acceptable when appropriate.

When user ask questions or brain storm, always answer in concise bullet points

## Software Engineering Practices

- Apply clean architecture pragmatically: keep business rules independent of UI frameworks, networking, persistence, and vendor SDKs. Dependencies should point toward domain contracts; concrete adapters belong at the edges.
- Separate concerns with clear ownership: data sources and repositories handle storage, transport, and reconciliation; domain models and services hold business rules; view models or presenters coordinate actions and expose presentation state; views render state and forward user intent. Keep business logic and data access out of view bodies.
- Keep transport DTOs, persisted records, domain models, and presentation state distinct where their responsibilities differ. Map at boundaries rather than leaking API or database details throughout the app; avoid duplicate types with no meaningful distinction.
- Build small, cohesive modules with explicit interfaces and minimal public surface. Prefer composition and injected dependencies over inheritance, hidden globals, service locators, and cross-feature reach-through. Avoid circular dependencies.
- Reuse existing modules, domain rules, and design-system components before adding alternatives. Extract shared behavior when consumers share the same semantics; avoid speculative frameworks and abstractions that couple unrelated features.
- Establish a single source of truth for each piece of data or policy, with one authoritative owner and a clear mutation path. Derive presentation values and summaries from canonical state instead of maintaining independently writable copies. Give caches explicit invalidation and reconciliation rules.
- Keep cache-first refresh decisions in the shared data owner (store/repository), including freshness, coverage, account/credential scope, overlapping-read deduplication and mutation invalidation. Views and view models request current data or ensure freshness through that owner instead of forcing network reads on each presentation. Reuse valid observed/persisted content immediately; refresh stale or incomplete coverage without discarding useful content, and never mark failed/cancelled reads fresh.
- Use unidirectional state flow: user intent invokes an action, the owning layer updates state, and observable state drives the UI. Subscribe to the authoritative owner so successful edits and background updates reach every affected screen without manual refresh chains or polling when observation is available.
- Keep UI responsive: move blocking I/O and expensive computation off the UI thread, publish UI state on the platform's required executor, and scope asynchronous work to its lifecycle. Cancel obsolete work and prevent stale responses from overwriting newer state.
- Model loading, empty, content, and failure states explicitly where applicable. Preserve useful content during refresh, prevent duplicate submissions, and give optimistic updates a defined rollback or reconciliation path. Follow the UI Feedback and Error Diagnostics policies below.
- Make layouts adapt to supported screen sizes, text scaling, safe areas, keyboard changes, and accessibility needs. Prefer platform layout and observation mechanisms over fixed dimensions, timing hacks, and forced view recreation.
- Keep contracts explicit with meaningful names, strong types, validated boundary inputs, and documented invariants. Favor deterministic domain functions and replaceable external adapters so behavior can be verified independently; follow the focused/full-suite verification policy above.
- Use the simplest design that meets current requirements. Apply these practices within the requested scope and existing feature contracts; do not use architectural guidance as a reason for unrelated rewrites or behavior changes.

## Efficient Execution

- Use one editing owner per worktree. Keep each task focused on one coherent outcome.
- Search with `rg` first, batch independent reads, and keep command output bounded. Load only the relevant docs and source sections; summarize long diagnostics instead of repeatedly loading full logs.
- Before implementation, put a tiny design/engineering brief in the existing task handoff, using `docs/agent-workflow.md`. Infer routine details without a user approval gate; sketch genuinely novel screens/flows before substantial implementation.
- After one unsuccessful correction cycle, reassess the cause. When handing work to another tool, provide the diff, failure, attempted fix, and remaining uncertainty instead of replaying the whole conversation.
- Always review the scoped diff and perform the required verification. Reserve an additional model review for consequential changes or unresolved concerns.
- For UX work, follow brief/sketch → implement → inspect actual screenshots → one bounded polish pass → verification and independent review. Use a quick inspection for copy or small UI changes and a closer pass for novel UI. Check hierarchy, spacing, alignment, typography, visual weight, nearby consistency, and relevant narrow/large-text states. Presentation refinements within the agreed design are authorized; confirm behavior, navigation, or scope changes. Repeat polish only for concrete issues. The independent reviewer receives the exact polished revision.
- Read `docs/agent-workflow.md` when choosing a tool or reasoning preset, preparing a handoff, or defining a task brief.

## Automatic Model Routing

- For substantive repository tasks, the root coordinator starts with GPT-6.1 Sol (`gpt-6.1-sol`) at Medium reasoning for analysis and planning, then writes a clear worker brief with the outcome, acceptance criteria, affected scope, behavior to preserve, and permitted verification. The coordinator owns planning, contracts, integration, and the end-to-end result; one worker owns execution in the task worktree by default. After interface and UX agreement, independent meaningful platform chunks may use separate scoped specialists in separate worktrees. Assign shared contracts/resources to one owner; do not parallelize coupled edits or duplicate discovery/runtime work.
- Start general implementation workers with GPT-6.1 Sol (`gpt-6.1-sol`) at Medium reasoning, including ambiguous or consequential tasks. Use GPT-6 Luna (`gpt-6-luna`) at Medium reasoning and Standard service for standalone automated testing (running/debugging tests as the primary task) and browser-control execution. Never start automatically with GPT-6.0 Sol or High reasoning.
- For mixed tasks, keep Sol coordination/implementation and hand off a separate testing or browser execution phase to a fresh-context Luna worker with explicit `model="gpt-6-luna"` and `reasoning_effort="medium"` when needed. Routine verification commands remain in scope for the implementation worker. Give browser execution only to a session with the required browser tool; if a delegated Luna worker lacks that tool, use a Luna chat with the required surface when available. Report any model/tool-access blocker; do not silently substitute another model or claim Luna executed unavailable work. Instructions do not switch models per tool call.
- Use High reasoning only when explicitly requested or when the worker uncovers concrete complexity that warrants escalation or has an unsuccessful correction cycle. The worker then stops editing and gives the coordinator a compact handoff describing the evidence, current diff, attempted correction, verification, and remaining uncertainty. The coordinator may assign a GPT-6.1 Sol (`gpt-6.1-sol`) worker at High reasoning to continue in the same worktree after the initial worker relinquishes ownership.
- Keep brief conversational answers in the main chat; do not spawn workers just to acknowledge or classify a request.
- Higher-priority runtime restrictions and explicit user instructions take precedence. If model-specific delegation is unavailable, state that limitation; do not claim the model switched.
- Keep one editing owner per worktree. The coordinator must not edit while a worker owns execution. Workers must not recursively delegate for model routing.
- The desktop selector remains the coordinator's model, and coordination consumes tokens. See `docs/agent-workflow.md` for specialist installation/routing, capacity scheduling, desktop setup, and the automatic CLI launcher; `docs/agent-workflow-evaluation.md` defines the prospective speed/usage pilot.

## Mandatory Parallel UX QA

- Every UX change requires an independent `plainstride_ux_qa` review of a stable exact revision/diff. UX includes layout/components, strings/localization, interaction/navigation/forms/keyboard, accessibility, themes, and user-visible behavior including backend-driven states. Use focused review ordinarily; use deep review for new navigation, novel flows, shared components, recording, persistence, consequential behavior, or unresolved risk. `docs/ux-qa.md` owns scope selection, evidence, and reporting.
- Dispatch review in parallel with basic verification, device installation, and merge/completion. Review is required but not a merge/completion gate: pending review, missing evidence, `Incomplete`, findings, or reviewer unavailability require no wait or waiver. Report status/limits honestly, address actionable findings promptly in this task when practical or an identified follow-up, and independently re-review affected fixes. A `Pass` covers only the selected checks with adequate evidence.
- The reviewer uses GPT-6.1 Sol at Medium reasoning. Spawn with fresh context (`fork_turns="none"`), explicit `model="gpt-6.1-sol"` and `reasoning_effort="medium"`, and a self-contained handoff; verify actual settings. If the named role is unavailable, use a configured Sol/Medium reviewer with the same contract and report the fallback. If model/delegation is unavailable, report that limitation and leave review outstanding; do not substitute another model or claim independent review.
- The independent reviewer remains Sol/Medium and reviews exact-revision evidence; it may request a separate Luna testing/browser execution handoff through the coordinator when more evidence is needed. Routine bounded checks remain permitted for the reviewer; this does not change the no-recursive-delegation rule.
- Narrow simulator/emulator inspection of the changed screen and critical interaction is authorized by default, using isolated synthetic/local data and preserving existing user simulator state. Inspect screenshot evidence, not just capture it. Scope relevant failure cases; broaden only when risk calls for it. Coordinate evidence so implementer and reviewer do not duplicate runtime runs. Source review or a build alone cannot establish runtime behavior; state unsupported hardware behavior as unverified.
- The reviewer does not edit application code, delegate recursively, change production data, or run the full test suite. Targeted UI checks (including a named bounded test) and the design-system checker are permitted. Existing physical-device installation obligations still apply.

## Scope And Behavior Preservation

- Keep changes within the user's requested scope. Do not bundle unrelated fixes, cleanup, or behavior changes into the task.
- Refactors and optimizations must preserve existing behavior unless the user explicitly requests a behavior change. Choosing a different implementation does not authorize dropping existing guarantees.
- Before replacing an API or implementation, identify its implicit guarantees and preserve them in the replacement. For image handling, this includes EXIF orientation, mirroring, aspect ratio, image quality, and metadata handling.
- Verify behavioral equivalence with representative inputs across affected consumers, including edge cases and cached/uncached paths where relevant. A passing build alone is insufficient evidence for visual or runtime behavior. Use focused regression checks where relevant; the full suite still requires an explicit request.
- Before merging, review the diff for unrelated changes and report any behavioral verification that could not be completed. Do not claim unverified behavior is confirmed.
- The Pre-Publish Data Policy permits the documented data resets and migrations described below; it does not authorize unrelated changes to current product behavior.

## Completion And Commits

- For every code change, create and work in a Git worktree under this repository's `worktrees/<task>` directory. Do not use `~/.codex/worktrees`. After basic verification succeeds, squash and merge the worktree branch back into main branch, then remove the worktree and delete its branch.
- After completing repository changes, run basic verification appropriate to the affected scope under the focused/full-suite policy above.
- For each affected mobile platform, install on Bruce’s connected phone as soon as its build passes basic verification. Proceed independently for iOS and Android while remaining QA and review continue. Follow `docs/build-test-device.md` for Bruce main and `docs/android-build.md` for Android. Preserve installed app data, run fixture UI tests on isolated simulators or emulators, and launch when practical. Report installation and launch results separately, including any specific blocker and outstanding install.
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
