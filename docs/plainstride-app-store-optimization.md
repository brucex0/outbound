# Plainstride App Store Optimization

- **Date** 2026-12-17
- **Owner** Flint, marketing director for App Store SEO (assigned by Bruce, 2026-12-15)
- **App** Plainstride, App Store ID 6800191455, Health & Fitness, free
- **Scope** US iPhone, English (US), confirmed by Bruce
- **Status** Listing draft awaiting Bruce's approval

## Brief and decisions

- Improve discovery beyond exact-name search and show how people use routes, spoken pace updates, live sharing, activity voice messages and indoor console scanning.
- Bruce's positioning decision keeps routes in the lead, with dog walks in the supporting copy. AI coaching and training plans appear lower in the description.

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

The title makes the deprioritized promise. The subtitle misses route planning and tracking intent. Training/race keywords attract a different need; `fitness,health` duplicate category words. Existing copy also contains “run with with friends” and “Plainstride bring it all.” Replace the relevant fields with the clean copy below.

## Ready-to-paste US English listing

| Field | Proposed | Limit check |
|---|---|---|
| Title | **Plainstride: Run Route Planner** | 30/30 characters |
| Subtitle | **Pace Alerts & Live Location** | 27/30 characters |
| Keywords | `loop,map,running,walk,dog,bike,group,club,gps,tracker,share,voice,cadence,pacer,treadmill,indoor` | 96/100 UTF-8 bytes |
| Promotional text | Plan a route. Hear pace, distance and time updates. Share live location, send short voice messages during activities, and scan a treadmill display. | 147/170 characters |

The title leads with route planning and the subtitle highlights pace alerts and live location. Bruce chose the subtitle on December 17 and moved `gps` and `tracker` into Keywords. `voice` covers spoken guidance and voice messages, and `pacer` describes the cadence beats. The remaining keywords cover running, walking, dog outings, group activities and indoor workouts.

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

Optional AI coaching and training-plan features are also available alongside your tracking and route tools.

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
2. `running pace tracker`, `run tracker`
3. `treadmill run tracker`, `treadmill workout log`
4. `dog walk tracker`
5. Exploratory: `group running tracker`, `run club`, `share running location`, `running voice messages`, `cadence pacer`. Sharing and voice are strong conversion stories; demand for these exact queries is unproven.

Track `route planner`, `gps tracker`, `run` and `running` as broad diagnostic queries, not near-term success requirements. Earlier competitor rating counts and “winnable” dog-keyword claims are not validated demand/ranking evidence and should not drive the test.

A read-only [US iTunes software catalog](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/) sanity check on 2026-12-17 found Plainstride #1 for its brand and absent from up to 50 returned rows for the checked route, pace and treadmill queries. Route/loop, pace-tracker and treadmill-tracker probes returned relevant competing products. `treadmill scanner` returned document scanners; `running voice cues` returned general voice recorders; location-sharing probes also returned unrelated location/live-streaming apps. These results test wording coherence, not search volume, native iPhone rank or competitiveness.

Early success means repeatable organic appearance for at least one priority query in the native US iPhone App Store. Then compare US Search first-time downloads and conversion with the baseline; an appearance alone does not establish useful acquisition.

Before any release, record a dated US iPhone baseline for this fixed query set: device/iOS, storefront, organic position or “not found within first N results,” N inspected, and sponsored results separately. Do not convert an Apple web/API result into an iPhone App Store rank. Repeat with the same method after approval/indexing and weekly for 2–4 weeks. Label personalized/device variation and avoid daily metadata churn.

App Store Connect Metrics, **November 17–December 16, 2026 inclusive (UTC)**, **United States**, **App Store Search** source:

| Metric | Reported value |
|---|---:|
| First-time downloads | 3 total |
| Unique impressions | 2 daily average |
| Unique product-page views | 1 daily average |
| Conversion rate | 17.31% daily average |

Refresh the 30-day baseline immediately before the metadata change and compare the first 30 complete days after the updated listing appears. Keep the country, source and aggregation consistent. Use first-time downloads and organic appearance for the priority queries as primary measures. Report conversion as the dashboard displays it, since the daily averages use a different aggregation from period download totals. Log days with outreach or ads. App Store Search includes search ads and reports a source total across branded and non-brand searches. [Apple's acquisition guide](https://developer.apple.com/help/app-store-connect-analytics/acquisition/acquisition/) · [Metric definitions](https://developer.apple.com/help/app-store-connect-analytics/reference/metrics-definitions/)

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
