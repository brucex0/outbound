# Documentation Index

Read this after `AGENTS.md`. Open only the route needed for the current task.

## Common Routes

| Task | Open |
| --- | --- |
| Coding workflow, scoped specialist setup/routing, tiny design/engineering brief, handoffs | `docs/agent-workflow.md` |
| Prospective scoped-specialist pilot: matched tasks, speed/usage/quality scorecard, decision rule | `docs/agent-workflow-evaluation.md` |
| Required parallel independent UX review, focused/deep scope, evidence, reviewer setup | `docs/ux-qa.md` |
| Current product flow and terminology | `docs/product-overview.md` |
| iOS source layout, recording, camera, persistence, guide | `docs/ios-architecture.md` |
| iOS build, focused regression/runtime commands, simulator isolation, signing, device install | `docs/build-test-device.md` |
| iOS publishing, upload retry or stalled delivery | `docs/app-store-release.md` — read before every release/recovery |
| US iPhone App Store search, listing copy, screenshots, and measurement | `docs/plainstride-app-store-optimization.md` |
| Android architecture, parity, release gates | `docs/android-port.md` |
| Android build, toolchain, variants | `docs/android-build.md` |
| Android icon semantics, iOS parity inventory and retained platform exceptions | `docs/android-icon-parity.md` |
| Android navigation and Back behavior | `docs/android-navigation.md` |
| Garmin priority, cloud API access prerequisites, import/export phases and deferred Connect IQ options | `docs/garmin-integration.md` |
| Isolated Garmin App Engine gateway / private Cloud Run probe deployment, verification and rollback | `docs/garmin-edge-pilot.md` |
| COROS MCP/Partner evidence, proposed single-workout export, OAuth, retry safety and deferred import | `docs/coros-integration.md` |
| Muse-first assistant integration proposal, scoped tools, account consent, route planning and native recording handoff | `docs/muse-integration.md` |
| Backend architecture and boundaries | `docs/backend-architecture.md` |
| Backend deployment and Cloud Run | `docs/backend-deploy.md` |
| Production logs and database diagnostics | `docs/production-diagnostics.md` |
| Firebase configuration and remaining services | `docs/firebase.md` |
| Localization and translation | `docs/localization.md` |
| Analytics events and privacy | `docs/product-analytics.md` |
| Any iOS or Android UI change | `docs/design-system.md` — design contracts, review checklist, automated checks |
| Android Today workout card, goal/route parity audit and remaining device checks | `docs/android-today-parity.md` |
| Indoor recording, corrected totals and generic equipment scan API | `docs/indoor-equipment.md` |
| iOS and Android weight journal, private weigh-in API, scale and equipment photo retention | `docs/weight-tracking.md` |
| Activity launch dock and live recording UX | `docs/activity-launch-live-ux.md` |
| Onboarding and plan setup | `docs/new-user-onboarding.md` |
| iOS and Android plan move/swap, temporary weekdays, pause/return and canonical preview/apply | `docs/plan-adjustments.md` |
| Direct iOS workout editing, Apply/audit contract, durable session linkage | `docs/workout-edits.md` |
| iOS and Android activity repository ownership, durable upload/read reconciliation and observable plan/statistics projections | `docs/activity-repository.md` |
| Exact issued-workout receipts, offline activity reconciliation and private completion association | `docs/performed-workout-sync.md` |
| Guidance plans and adaptation | `docs/guidance-plans.md`, `docs/adaptive-planning-engine.md` |
| Reproducible synthetic running-plan matrix and bounded AI judging | `docs/running-plan-quality.md` |
| Explicit running benchmarks, estimated pace policy and correction/removal contract | `docs/running-benchmarks.md` |
| Five-stage running implementation, decisions and verification | `docs/running-planning-implementation.md` |
| External reference for Runna training-plan behavior | `docs/runna-training-plan-research.md` — public descriptions and limits of available evidence |
| Active-run voice replies, private participant audio and leader broadcasts | `docs/live-voice-messages.md` |
| Live coaching operations and audio | `docs/live-coach-operations.md` |
| iPhone Nutrition beta guidance, sources, local food logs and privacy | `docs/nutrition-beta.md` |
| Stretch catalog, editor, generation | `docs/stretch-routines.md` |
| Groups, membership approval, member invitations, weekly recurrence, and Social | `docs/run-groups.md`, `docs/social.md` |
| Shared browser run signups, arrival and finish, WeChat demo and Chat Tools probe | `docs/wechat-rsvp.md` |
| Account-local Monday weeks, timezone initialization, partial plan weeks and cached calendar context | `docs/account-calendar.md` |
| Account preferences and statistics | `docs/account-preferences.md`, `docs/account-statistics.md` |
| Git transport problems | `docs/git-transport.md` |
| Operator-only grounded AI route comparison, budgets, replay and held-out evaluation | `docs/ai-route-comparison.md` |
| Distance-targeted loop planner, provider setup, API and attachment contract | `docs/route-planning.md` |
| Unified Find/Create route API and mobile integration | `docs/route-finder-api.md` |
| Race catalog acquisition, evidence/rights review, publication and withdrawal | `docs/race-course-catalog.md` |
| Laptop-only US and Canadian marathon course geometry acquisition, coverage reports and listing discovery | `docs/race-collection-service.md` |
| Public route source comparison, Nearby browsing, catalog import and feature control | `docs/public-route-catalog.md` |
| iOS and Android private route suggestion cache, 50 m reuse, expiry, account isolation | `docs/route-suggestion-cache.md` |
| Dog-shaped walking-route prototype, CLI usage and limitations | [`scripts/dog-route-generator/README.md`](../scripts/dog-route-generator/README.md) |
| Any other feature, historical plan, prototype, or handoff | Search `docs/reference-map.md` |

## Find a Specific Route

The detailed map retains all feature routes and descriptions. Search it before opening a matching document; do not load the whole map by default.

```sh
rg -n -i 'route|subscription|notification' docs/reference-map.md
```

Replace the example keywords with the task's terms. If a route is missing, use `rg --files docs` to locate a specific file.

## Documentation Rules

- Add new documents here with when to open them and what they contain; use the detailed map for less common routes.
- Keep this entry point concise. Keep product facts and implementation detail in their focused documents.
- Update docs with code when behavior, commands, setup, architecture, or ownership changes.
- Document commands and expected results instead of pasted logs.
