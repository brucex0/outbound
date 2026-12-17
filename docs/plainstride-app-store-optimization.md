# Plainstride App Store Optimization

- **Date** 2026-12-17
- **Owner** Flint, marketing director for App Store SEO (assigned by Bruce, 2026-12-15)
- **App** Plainstride, App Store ID 6800191455, Health & Fitness, free
- **Scope** US iPhone, English (US), confirmed by Bruce
- **Status** Listing draft awaiting Bruce's approval

## Brief and decisions

- Increase relevant US App Store Search impressions beyond exact-name search. Show how people use routes, spoken pace updates, live sharing, activity voice messages and indoor console scanning.
- Routes lead the listing. Training plans are part of keyword discovery and sit alongside dog walks in the supporting copy. AI coaching remains optional in the description.

Bruce reports that the US app did not appear in the visible results for `run`, `running` or `ai running coach`.

Apple lists title, subtitle, keywords and primary category as relevance signals alongside downloads, ratings and reviews. Use those fields to improve relevance and use description, promotional text and screenshots to explain the features. [Apple's search guidance](https://developer.apple.com/app-store/search/)

## Current baseline

- [US public listing](https://apps.apple.com/us/app/plainstride-ai-running-coach/id6800191455), checked 2026-12-17: **1.7.23**, **5.0 from 7 ratings**. Its What's New already mentions scheduled-run routes and Garmin send.
- Read-only App Store Connect API check on 2026-12-17: **1.7.23 Ready for Distribution; 1.7.24 Waiting for Review with automatic release**. Both have only **en-US** localization and the same legacy keywords. Repository release record identifies 1.7.24 as build 80; see [testflight-1.0.md](testflight-1.0.md). Recheck state before choosing the editable version.
- Current title/subtitle below were supplied by Bruce on 2026-12-17; verify their exact saved values before editing. The keyword value was confirmed by the read-only API check.

| Field | Current |
|---|---|
| Title | Plainstride: AI Running Coach |
| Subtitle | Daily Plans & Live Guidance |
| Keywords | `walk,hike,bike,GPS,tracker,race,workout,training,pace,marathon,5K,fitness,health,cadence,10K` |

The current title and subtitle emphasize coaching and daily plans. The proposed title adds route planning and the proposed subtitle makes tracking and pace feedback explicit. The keyword test includes specific training goals and removes category terms `fitness,health`. The new copy fixes “run with with friends” and “Plainstride bring it all.”

## Ready-to-paste US English listing

| Field | Proposed | Limit check |
|---|---|---|
| Title | **Plainstride: Run Route Planner** | 30/30 characters |
| Subtitle | **Running Tracker & Pace Coach** | 28/30 characters |
| Keywords | `loop,walk,dog,gps,voice,cadence,pacer,treadmill,marathon training,mile,workout,5k plan,race` | 91/100 UTF-8 bytes |
| Promotional text | Plan a route. Hear pace, distance and time updates. Share live location, send short voice messages during activities, and scan a treadmill display. | 147/170 characters |

The title leads with route planning. Bruce chose `Running Tracker & Pace Coach` on December 17 to highlight run recording and spoken pace feedback. `loop`, `treadmill`, `voice`, `cadence` and `pacer` cover the app's distinctive features. `workout` and `mile` extend coverage to `treadmill workout` and `mile tracker`. Live sharing stays visible in the promotional text, description and screenshots.

Test `marathon training` and `5k plan`. The August 2026 US Apple Ads dataset scored the related `couch to 5k` query at 58/100, `workout` at 63/100 and `mile tracker` at 54/100. It provided no comparable scores for the exact `marathon training` and `10k training` queries. September web estimates for the longer phrases `marathon training plan` and `10k training plan` were 49,500 and 8,100 per month, respectively. The December 17 Apple catalog check also found a lower top-10 median rating count for `marathon training` (about 21,100 versus 29,200), so marathon goes in the first test. [Apple Ads data coverage](https://apprevs.com/docs/api/#most-searched) · [September web keyword report](https://analytics.explodingtopics.com/website/trainingpeaks.com)

The keyword list follows Apple's rule on other companies' names. The description names Apple Watch and Garmin Connect in context. [Apple's keyword-field rules](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/)

### Description

```text
Find your next route, hear your progress and stay connected while you move. Plainstride brings route planning, GPS tracking and live activity features together for runs, walks and rides.

FIND AND SHAPE YOUR ROUTE
Explore nearby routes, revisit saved favorites or create a loop for your target distance. Customize waypoints to shape the route you want to follow.

HEAR YOUR PROGRESS
Hear your time, distance, split pace and average pace during your run. Pace alerts help you notice changes without checking the screen. On eligible runs, cadence beats help you settle into a rhythm. Choose your audio updates in Voice settings.

SHARE THE MOMENT
Invite connections to follow your live location and cheer you on. Exchange short voice clips with invited connections or eligible participants during a group activity.

BRING INDOOR TOTALS INTO YOUR LOG
After a treadmill or stationary-bike workout, take or choose a photo of the console. Review the suggested distance, workout time and calories, then edit the readings or enter your totals manually before saving.

MAKE EVERYDAY MOVEMENT COUNT
Track a solo run, a walk with your dog or a ride. Keep your activity history and progress together, and organize group runs with friends.

CONNECT YOUR DEVICES
Record with Apple Watch. Link Garmin Connect to import supported activities and send eligible routes to compatible Garmin devices.

Build toward a 5K, 10K, half marathon or marathon with a running plan. Optional AI coaching is available alongside your tracking and route tools.

Live location sharing is optional and requires your consent. Invited connections need Plainstride accounts. Audio requires Voice to be enabled; cadence beats depend on measured cadence and workout conditions. Some features require internet access and permissions.
```

## Screenshot sequence

The first three screenshots should explain the core offer when seen together in search. Use current iPhone UI and synthetic data; keep captions readable at search-thumbnail size. Do not render a beat or a voice message as a live phone call or a safety guarantee.

| Order | Caption | Actual screen/evidence to show |
|---|---|---|
| **1** | **Plan your next run route** | Route finder/map with a believable loop and target distance; enough map visible to make route planning obvious. |
| **2** | **Hear your pace. Find your rhythm.** | Live dashboard with pace/time/distance and Voice enabled. Small supporting line: “Spoken updates + cadence beats on eligible runs.” Beats are cadence, not a GPS target-pace guarantee. |
| **3** | **Share your run. Send a voice boost.** | Live sharing invitation/authorized follower or active group UI and the real voice-message control/card. Small supporting line: “Live location + short activity messages.” Avoid depicting an always-open public map. |
| 4 | Scan your indoor workout totals | Show the treadmill photo and totals editor in two genuine captures, or use the totals editor with the caption “Review before saving.” |
| 5 | Make the route your own | Waypoint customization and saved-route reuse. |
| 6 | Walk together. Keep the memories. | Dog/walking activity, then optional progress/history. Dog mode supports the brand; do not imply a pet GPS collar, pet health tracking or pee/poo logs. |

Capture and inspect this exact sequence before upload. Confirm the public shipping build contains the demonstrated screens; current main and a passing build alone do not prove App Store availability. A later product-page optimization test can compare screenshot variants. [Custom product pages](https://developer.apple.com/app-store/custom-product-pages/) may support focused route/indoor outreach later; they are not an independent rank guarantee.

## Target queries and measurement

Priority reflects product fit and specificity, not measured search volume or difficulty:

1. `run route planner`, `running loop route`
2. `running tracker`, `running pace tracker`, `run tracker`
3. `treadmill run tracker`, `treadmill workout log`
4. `dog walk tracker`
5. Training tests: `marathon training`, `5k plan`. Track `10k training` as a comparator.
6. Exploratory: `cadence pacer`, `live run tracking`, `mile tracker`. Sharing and voice are strong conversion stories. The weekly skill keeps their catalog checks alongside the route and training terms.

Track `route planner`, `gps tracker`, `run` and `running` as broad diagnostic queries, not near-term success requirements. Earlier competitor rating counts and “winnable” dog-keyword claims are not validated demand/ranking evidence and should not drive the test.

A read-only [US iTunes software catalog](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/) sanity check on 2026-12-17 found Plainstride #1 for its brand and absent from up to 50 returned rows for the checked route, pace and treadmill queries. Route/loop, pace-tracker and treadmill-tracker probes returned relevant competing products. `treadmill scanner` returned document scanners; `running voice cues` returned general voice recorders; location-sharing probes also returned unrelated location/live-streaming apps. These results test wording coherence, not search volume, native iPhone rank or competitiveness.

The first fixed weekly catalog snapshot, also on December 17, found Plainstride at #1 for the brand and #41 of 41 for `running tracker`. Plainstride was absent within the observed depth for the other 11 fixed queries. The skill keeps the exact query depths in `history/catalog/2026-W51.json`.

Early success means repeatable organic appearance for at least one priority query in the native US iPhone App Store. Compare US App Store Search impressions with the pre-release baseline and use first-time downloads and conversion as secondary checks.

Before any release, record a dated US iPhone baseline for this fixed query set: device/iOS, storefront, organic position or “not found within first N results,” N inspected, and sponsored results separately. Do not convert an Apple web/API result into an iPhone App Store rank. Repeat with the same method after approval/indexing and weekly for 2–4 weeks. Label personalized/device variation and avoid daily metadata churn.

App Store Connect Metrics, **November 17–December 16, 2026 inclusive (UTC)**, **United States**, **App Store Search** source:

| Metric | Reported value |
|---|---:|
| First-time downloads | 3 total |
| Unique impressions | 2 daily average |
| Unique product-page views | 1 daily average |
| Conversion rate | 17.31% daily average |

Refresh the 30-day baseline immediately before the metadata change and compare the first 30 complete days after the updated listing appears. Keep the country, source and aggregation consistent. Report conversion as the dashboard displays it, since daily averages use a different aggregation from period download totals. Log days with outreach or ads. App Store Search includes search ads and reports a source total across branded and non-brand searches. [Apple's acquisition guide](https://developer.apple.com/help/app-store-connect-analytics/acquisition/acquisition/) · [Metric definitions](https://developer.apple.com/help/app-store-connect-analytics/reference/metrics-definitions/)

Run `$plainstride-aso-research` weekly for catalog snapshots, comparable App Store Search metrics when available, and dated notes. The skill keeps its research sources and weekly history under `~/.codex/skills/plainstride-aso-research/`.

## Claims to verify before submission

- Generate and customize a representative route and confirm the route finder in the release build. OpenRouteService documents a standard Directions allowance of **2,000 requests per day and 40 per minute**. Confirm the deployed provider quota before a promotion. [Route planning](route-planning.md) · [Provider quota](https://giscience.github.io/openrouteservice/v9.10.0/frequently-asked-questions)
- Listen to spoken stats and pace alerts on a supported iPhone workout. Stat announcements have their own setting. Cadence beats depend on valid measured cadence, the workout phase and audio priority. [Live coach operations](live-coach-operations.md) · [Activity launch and live recording](activity-launch-live-ux.md)
- Check location sharing with an invited connection and short audio playback during an eligible activity. Personal live shares use authenticated invitations. Group voice and group location sharing have separate controls. [Live sharing](safety-live-tracking.md) · [Voice messages](live-voice-messages.md)
- Verify the iPhone scan and review flow with supported treadmill and stationary-bike console photos. Use distance, workout time and calories for the examples. [Indoor equipment](indoor-equipment.md)
- Confirm Garmin delivery if a screenshot shows a route reaching a device. [Garmin integration](garmin-integration.md)

## Implementation and approval

1. Get Bruce's approval for the exact copy and screenshot direction. Recheck the active submission, then use the next eligible editable iOS version for the English (US) listing.
2. Record the approved promotional text in the submission sheet and match it exactly in App Store Connect. Apple allows promotional text updates independently of a new version. Enter name and subtitle under localized App Information, and keywords, description and screenshots under the version localization. [Plainstride release runbook](app-store-release.md) · [Apple's version-field reference](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/)
3. Verify the saved fields, screenshots and release behavior before submission. Record the approved values, version, storefront effective date and baseline. Confirm the new listing in the public US storefront and start the measurement window.

## Revision log

Append a dated entry for a material change to the ASO draft or its measurement. Record the decision and the evidence that prompted it. Record the public version and effective date when a change is verified live.

| Date | Draft decision | Reason |
|---|---|---|
| 2026-12-17 | Chose **Plainstride: Run Route Planner** with **GPS Tracker & Pace Alerts** as the first revised subtitle. | Routes lead and spoken pace feedback supports the title. Live sharing, short clips and indoor scans get space in the description and screenshot sequence. |
| 2026-12-17 | Tried **Pace Alerts & Live Location** and moved `gps` and `tracker` into the keyword field. | The subtitle highlighted two features. The US catalog later showed family and phone trackers dominating the exact `live location` query. |
| 2026-12-17 | Chose **Running Tracker & Pace Coach**. | Running trackers were more relevant to Plainstride, and `running tracker` had an August US Apple Ads popularity score of 55/100. [Running tracker data](https://apprevs.com/us/keyword/running-tracker/) |
| 2026-12-17 | Drafted `marathon training` and `5k plan` as search tests and added `mile`, `workout` and `race`. Established the weekly research skill and made US search impressions the primary outcome. | Bruce confirmed training plans are in scope. Search intent and directional demand support testing marathon before 10K. See the keyword rationale and weekly research record for the evidence. |
