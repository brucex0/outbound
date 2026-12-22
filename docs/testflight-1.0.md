# TestFlight and App Store 1.7.25 Submission Sheet

Open this for the current TestFlight upload and public App Store release. Product behavior and release mechanics remain in `docs/app-store-release.md`.

## Build Identity

- App Store name: `Plainstride: AI Running Coach`.
- Developer: `Plainstride Labs Inc.`
- Bundle ID: `plainstride.outbound`
- Version: `1.7.25`
- Build: `81`
- SKU suggestion: `plainstride-outbound-ios`
- Primary language: English (U.S.)
- Primary category: Health & Fitness
- Secondary category: Sports
- Copyright: `2026 Plainstride Labs Inc.`
- Encryption: no non-exempt encryption; `ITSAppUsesNonExemptEncryption` is `false`.
- Customer-facing and installed app name: `Plainstride`.
- Internal Xcode target, scheme, storage, and backend names may remain `Outbound`.

## Submission Status

- Version 1.7.25 (81) passed unsigned Release compilation, signed archive and export, and packaged preflight on December 21, 2026 (Pacific). Preflight verified matching identities for the iPhone and Watch apps and three extensions. The 88,195,759-byte IPA is preserved at `~/Library/Application Support/Plainstride/Releases/1.7.25-81/Outbound.ipa`; SHA-256 `b59fb0b24dc2d7fb02eaebc8d24bbfa88d4d828904cbebc8592273879109d276`. Archive source `25b4cd7e1b94b00d4595e52dfb5174cacb11da92` (product cut `73fb61ff5`); archive `~/Library/Developer/Xcode/Archives/2026-12-21/Plainstride 1.7.25 (81) 22.25.04.xcarchive`.
- The development-signed Release app from that archive installed over 1.7.24 (80) on Bruce main and Rina’s iPhone. Both reported 1.7.25 (81) installed and running. Bruce main initially denied launch from the lock screen; a retry succeeded. Hands-on acceptance and paired Watch behavior remain unverified.
- Production served `outbound-api-00464-poc` at 100%. Health, Terms, Privacy, and Support returned HTTP 200, and the unauthenticated weigh-in endpoint returned HTTP 401.
- Apple accepted the same preserved IPA in all 17 chunks on December 21, 2026 at 22:32 Pacific. Upload `c2e70d9e-96c9-4a54-b8c6-b4944fd6b396` completed; processing finished at 22:35. Read-only status confirmed build `VALID`, upload `COMPLETE`, and the complete 88,195,759-byte asset. English (U.S.) beta notes were published and assignment to the existing `Plainstride Team` internal group was confirmed.
- Public App Store submission is pending. The automated submission attempt stopped before creating a version because Apple's API returned `403 FORBIDDEN_ERROR`: the configured Developer key cannot create App Store versions. Complete the documented signed-in App Store Connect UI flow or use an owner-provided App Manager/Admin key. The English (U.S.) Promotional Text on live 1.7.24 matched this sheet exactly. Bruce directed us to skip hands-on device acceptance for this release; paired Watch behavior was not checked.

### Previous Release: 1.7.24 (80)

- Read-only App Store Connect inspection on December 21, 2026 (Pacific) confirmed `READY_FOR_SALE`, automatic release after approval, and exact English (U.S.) Promotional Text. Build 81 is now valid and available to the internal TestFlight group; the public 1.7.25 version has not yet been submitted.
- Submitted 1.7.24 (80) for App Review at 07:57 Pacific on December 17, 2026. App Store Connect confirmed `WAITING_FOR_REVIEW` and automatic release after approval (`AFTER_APPROVAL`). Version ID `60cbacd7-286f-442d-b825-306730e1e907`, submission ID `772a3153-fcb5-4dfc-8809-aed7ef406f51`. English (U.S.) Promotional Text matched the live 1.7.23 listing and this sheet before and after saving the draft, before submission, and again after submission. Read-only API verification confirmed the exact promotional copy, What's New, attached build, and release setting.
- Version 1.7.24 (80) passed unsigned Release compilation, signed archive/export, and packaged validation on December 17, 2026 (Pacific). Packaged preflight verified matching identities for the iPhone app, Watch app, and Live Activity extension. Apple accepted all 17 upload chunks at 07:51:30 and processing completed at 07:54:33. Read-only status confirmed build `VALID`, upload `COMPLETE`, and the complete 85,830,798-byte app asset. English (U.S.) beta notes and existing membership in `Plainstride Team` were confirmed by setup-only reconciliation at 07:55:18; internal beta state is `IN_BETA_TESTING`.
- Preserved IPA/checkpoint: `~/Library/Application Support/Plainstride/Releases/1.7.24-80/`. Archive source `354d75763849351448ff99efd1b6db7fa3bb3f10` (product cut `ac147f07`); archive `~/Library/Developer/Xcode/Archives/2026-12-17/Plainstride 1.7.24 (80) 07.47.30.xcarchive`; upload/build ID `d0a689e5-f223-4d5b-bcbe-3aec9987fbdb`; IPA SHA-256 `64cf1f4c77c8bcd908f24798df649da5f042eb1a9ca6ba6970b658e461f09c20`. Initial group assignment and the first setup-only retry returned the documented relationship `404 NOT_FOUND`; read-only inspection then showed membership and a final setup-only run succeeded. No accepted upload was rebuilt or deleted.
- The development-signed 1.7.24 (80) from source `354d7576` installed on Bruce main and Rina’s iPhone with app data preserved. Both phones were locked (`FBSOpenApplicationErrorDomain` 7), blocking launch and hands-on acceptance.
- The earlier archive from product source `1a01a17f` was cancelled before export/delivery when the release cut advanced to `ac147f07`. Read-only inspection confirmed no build/upload reservation and no durable IPA/checkpoint before reusing 1.7.24 (80).
- The production Find endpoint was verified on `outbound-api-race-catalog-ce941236` at 100% traffic. It returned HTTP 401 without credentials. The rollout verified authenticated community and Saved searches with synthetic data. The race catalog awaits published courses. See the [backend deployment record](backend-deploy.md#race-catalog-and-unified-finder--2026-12-17).

### Previous Release: 1.7.23 (79)

- Read-only App Store Connect inspection on December 17, 2026 confirmed **Ready for Distribution**, version ID `741a88a4-f9a7-4a60-a1a1-9651b24254ed`, automatic release after approval, build 79 `VALID`, and upload `a873fb46-1d81-4499-bb15-269b5ee7f1a8` `COMPLETE`. Its preserved artifacts remain under `~/Library/Application Support/Plainstride/Releases/1.7.23-79/`.

### Previous Release: 1.7.22 (78)

- Version 1.7.22 (78) passed unsigned Release compilation, signed archive/export, and packaged-bundle validation. Apple accepted all 16 upload chunks at 07:11 Pacific on December 9, 2026 and processing was confirmed complete at 07:16. English (U.S.) beta notes and membership in `Plainstride Team` were confirmed at 07:17; the build is `VALID` and `IN_BETA_TESTING`.
- Submitted build 78 for App Review on December 9, 2026 (Pacific). App Store Connect confirmed `WAITING_FOR_REVIEW`, automatic release after approval, and version ID `a1027788-9506-4bd1-b790-9033645327f4`. English (U.S.) Promotional Text matched the live 1.7.20 listing and this sheet before saving, after reloading, immediately before submission, and after submission. Post-submission read-only API verification confirmed the attached build, release setting, Promotional Text, and What's New.
- The development-signed 1.7.22 (78) build installed and launched on Bruce main. Physical-device acceptance and paired-Watch behavior were not exercised in this release run.
- Preserved IPA/checkpoint: `~/Library/Application Support/Plainstride/Releases/1.7.22-78/`. Archive source `3a401dba995cec4790508a14877fc847c357c0c7`, upload ID `63d117a5-e050-4bfc-8fec-e65b07419c73`, 83,597,754-byte IPA SHA-256 `7bed5157c5c40777ee048acffff173a97d0fe4f64d38e094c482fe738aede644`. Initial group assignment returned 404 after processing; setup-only reconciliation later confirmed existing membership without another archive or upload. See the release runbook incident.

- Version 1.7.22 (77) passed unsigned Release compilation, signed archive and export, and packaged-bundle validation. Apple completed processing at 10:09 PM Pacific on December 8, 2026. English (U.S.) beta notes and assignment to `Plainstride Team` were confirmed.
- Build 78 was selected for the public 1.7.22 submission.
- The development-signed 1.7.22 (77) build installed and launched on Bruce main and Rina’s iPhone. Full physical-device acceptance and paired-Watch behavior were not verified in this release run.
- IPA and checkpoint: `~/Library/Application Support/Plainstride/Releases/1.7.22-77/`. Archive source `4e2ca73812a7dc5b36bb0e469ea7bde8fc660d8f`, upload ID `c931a720-2251-40fc-8c72-c1c6f29e29bb`, IPA SHA-256 `79c8f829af1d3f1e328765ade72c56de03c80f8917fd5a9693297d22d6f9047d`.

- Version 1.7.20 (74), release source `c38ea3addc0f7b9454a3aee34fbab97480a153ef` and product source `96b27de9`, completed unsigned Release compilation, signed archive/export, and packaged-bundle preflight. Apple accepted all 16 upload chunks at 00:25 Pacific and finished processing at 00:28 Pacific on December 4, 2026. English (U.S.) TestFlight notes and membership in `Plainstride Team` were confirmed.
- Submitted through App Store Connect at 00:30 Pacific on December 4, 2026. Reopened the submitted version and confirmed **Waiting for Review**, attached build `74`, and automatic release after approval. Verified the approved English (U.S.) What's New and exact 157-character Promotional Text before and after submission. Version 1.7.19 (73) was confirmed Ready for Distribution on December 3, 2026 (Pacific).
- Preserved IPA and upload checkpoint under `~/Library/Application Support/Plainstride/Releases/1.7.20-74/`. The 82,232,853-byte IPA SHA-256 is `0d5667e4dcb081c65e520cd4e21e8b06a157bee6043d87d53802aefb926ca09b`. Upload ID `aff5a706-cfee-4023-a604-dc98544ed986`.
- The named iPhone 17 Pro simulator check for Nearby, Generate, fallback, and keyboard interaction passed. The signed preview of the same product code installed on Bruce main. The locked phone prevented launch of that preview. System keyboard geometry, narrow and large-text layouts, and physical-device interaction remain unverified.

- Version 1.7.18 (72), release source `932229b3` (product source `9550610d`), completed unsigned Release compilation, signed archive/export, packaged-bundle preflight, and binary delivery on November 21, 2026 (Pacific). Apple processing completed at 07:29 Pacific; English beta notes and assignment to `Plainstride Team` were confirmed. Submitted through the signed-in App Store Connect UI on November 21, 2026 at 07:31 Pacific. Confirmed **Waiting for Review** with automatic release after approval (`AFTER_APPROVAL`); approval and public availability remain pending.
- Preserved IPA/checkpoint: `~/Library/Application Support/Plainstride/Releases/1.7.18-72/`; the 79,413,156-byte IPA SHA-256 is `11a5a99290875d867499999acd32554c6a537a18f5eb812d783973c2b4a89b0e`; upload ID `8cb42ff8-60a0-4ae6-a42f-be2f26326983`. Binary delivery accepted all 16 chunks at 07:26 Pacific without a reported transfer error.
- Public App Store version ID `5eca3249-3b41-4535-9c5b-76870df5e969`; review submission ID `81128fab-1a90-4c37-bd78-18c8d6b5e4dc`. Independent read-only API verification confirmed `WAITING_FOR_REVIEW`, attached build `72` (`VALID`), and `AFTER_APPROVAL`.
- English (U.S.) Description (2,596 characters) and Promotional Text (157 characters) were preserved exactly from live 1.7.17. UI checks passed before save, after save/reload, immediately before submission, and after submission. API comparisons independently confirmed both fields identical to live before and after submission; approved What's New also matched.
- No tests or physical-device acceptance were run for this release. Compilation and packaged validation do not establish runtime behavior.
- Current live version 1.7.17 (71) was confirmed **Ready for Distribution** by the read-only App Store Connect API on November 21, 2026 (Pacific). Its current English (U.S.) promotional text is preserved exactly in **App Store Promotional Text** below; this supersedes the older sheet copy. No screenshot or listing-copy change is intended.
- Fresh read-only production `/health` probe returned HTTP 200 with `{"status":"ok","version":"0.1.0"}` on November 21, 2026 at 07:28 Pacific. No authenticated scheduling behavior was exercised.
- Historical backend check from November 15, 2026: production routed 100% to `outbound-api-pa-10049c21`, with its additive plan-adjustment schema applied. Health and plan-change authentication-boundary probes returned HTTP 200 and 401 respectively; authenticated scheduling behavior was not exercised. The plan-change authentication-boundary probe and traffic allocation were not rechecked for this release.

### Previous Release: 1.7.17 (71)

- Confirmed **Ready for Distribution** by the read-only API on November 21, 2026. Build 71 is **VALID**, upload `32873ba9-d40d-48ff-a1af-e662f3e67be3` is **COMPLETE**. Preserved artifacts remain in `~/Library/Application Support/Plainstride/Releases/1.7.17-71/`.

### Previous Release: 1.7.16 (70)

- Version 1.7.16 (70) completed unsigned Release compilation, signed archive/export, packaged-bundle preflight, and binary delivery on November 13, 2026 (Pacific), from source `04755cff`. Apple processing completed at 22:31 Pacific; English beta notes and assignment to `Plainstride Team` were confirmed.
- Preserved IPA/checkpoint: `~/Library/Application Support/Plainstride/Releases/1.7.16-70/`; the 73,197,471-byte IPA SHA-256 is `1ffda84a5ad42aee935ce93591147b7fe73b85a12fb5f6621238a36ee0230f82`; upload ID `5c9def8c-97d6-4d4b-9223-a13b1fb75b32`. All 14 chunks were accepted after resuming the same IPA. See the runbook incident for recovered SSL/broken-pipe failures.
- Submitted 1.7.16 (70) through App Store Connect on November 13, 2026 at 22:32 Pacific. Confirmed **Waiting for Review**, submission `dd1f5155-c36a-455a-bbc6-5e94e7470929`, with automatic release after approval and immediate availability to all users configured. This is a public App Review submission; approval and public availability remain pending.
- English (U.S.) Promotional Text was initially blank, restored exactly from the live listing, and verified before saving, after saving/reload, immediately before submission, and after submission/reload. The read-only API also confirmed the exact promotional text, approved What's New, attached build, `AFTER_APPROVAL`, and `WAITING_FOR_REVIEW`.
- Version 1.7.15 (69) is confirmed **Ready for Distribution** in App Store Connect on November 13, 2026. Its live promotional text was preserved.
- No tests or physical-device acceptance were run for this release. Release compilation succeeded with existing compiler warnings; it does not confirm device behavior.

### Previous Release: 1.7.15 (69)

- Completed unsigned Release compilation, signed archive/export, packaged-bundle preflight, upload, and Apple processing on November 11, 2026 (Pacific), from source `c09174f241d1ed8cda17432f676cfb325e7b0a2b`. English beta notes were published and assignment to internal TestFlight group `Plainstride Team` was confirmed.
- Submitted November 11, 2026 at 2:34 PM Pacific, submission `bba96776-83c5-433b-ade3-f20c1d0733f3`, with automatic release after approval. Now **Ready for Distribution**.
- Preserved IPA/checkpoint: `~/Library/Application Support/Plainstride/Releases/1.7.15-69/`; the 72,804,550-byte IPA SHA-256 is `cea03b52ea341c4f409be05d237468743be5ae7d72a86290714635f6fb779f62`; upload ID `1364ffe8-bf1b-4749-aabd-5267ef5b1f86`.

### Previous Release: 1.7.14 (68)

- Version 1.7.14 (68) completed unsigned Release compilation, signed archive/export, packaged-bundle preflight, upload, and Apple processing on November 8, 2026 (Pacific), from source `5b837f2f82d91fa9be9769bda76bf8f1a765a233`. English beta notes were published and assignment to internal TestFlight group `Plainstride Team` was confirmed.
- Submitted through App Store Connect on November 8, 2026 at 11:20 PM Pacific. It was approved and is now **Ready for Distribution**.
- Preserved IPA/checkpoint: `~/Library/Application Support/Plainstride/Releases/1.7.14-68/`; the 71,746,744-byte IPA SHA-256 is `164870945774542dbb03ece6e0d742144498234c6399c308a66f0bbb24187aa4`; upload ID `fef02fad-345b-48c1-80fb-bf8a7230d389`.

### Previous Release: 1.7.13 (67)

- Version 1.7.13 (67) completed unsigned Release compilation, signed archive/export, packaged-bundle preflight, upload, and Apple processing on November 8, 2026, from source `bc44c81e` (product source `6e48ecb1`). English beta notes were published and assignment to internal TestFlight group `Plainstride Team` was confirmed.
- Submitted 1.7.13 (67) through App Store Connect at 9:08 AM Pacific on November 8. It was later approved and is now Ready for Distribution.
- Preserved IPA/checkpoint: `~/Library/Application Support/Plainstride/Releases/1.7.13-67/`; upload ID `7553ea8b-8d77-4671-a67c-22d66fc61e49`; IPA SHA-256 `5dde7f1f98a3b0d17edad990aaa245b2c3928a03d6f1e0982794a9c771a1b86c`.
- Production backend health returned HTTP 200. Public privacy, support, and Terms pages opened successfully in the browser from the configured `.ai` URLs; command-line requests returned HTTP 403, so association endpoints remain unverified.

## App Store Positioning Experiment

- Existing App Store localization: English (U.S.) only; in-app Spanish and Simplified Chinese support are unchanged.
- Subtitle: `Daily Plans & Live Guidance`. The requested `Daily Plans & Live Run Guidance` is 31 characters and Apple rejected it.
- Promotional text: use the approved **App Store Promotional Text** below.
- Description opens: “Know what to run today. Get a personalized workout, hear guidance during your run, and adjust your training when life changes.” The remaining walking, cycling, and social copy is retained.
- Keywords: `walk,hike,bike,GPS,tracker,race,workout,training,pace,marathon,5K,fitness,health,cadence,10K`. Inspected and replaced the previous field; no keyword-demand claim is implied.
- Eight screenshots lead with “Know What to Run Today,” live workout guidance, and race planning. Live sharing shows fictional Sage Runner with populated stats and voice Cheers.
- Minimum requirements remain iOS 18.0 and watchOS 11.0. Native review prompting is included from merged commit `703f42ba`; no duplicate implementation was added.
- Positioning is an experiment, with no guaranteed download or organic-search outcome.

## TestFlight Requirements

Screenshots are not required for TestFlight. Approved App Store screenshots can optionally appear in later invitations. External TestFlight requires the beta description, feedback email, review contact, and review notes below. Internal testing can start after processing and export-compliance confirmation.

### Beta App Description

Plainstride is a personalized running companion that helps runners decide what to do today, start with less friction, and build sustainable momentum. It combines adaptive training guidance, readiness-aware workout suggestions, GPS activity recording, live guidance, progress insights, Apple Health integration, optional Apple Music playback, local weather context, and private live-run sharing.

This beta focuses on the complete runner journey: signing in, setting a goal and realistic weekly rhythm, reviewing today's workout, recording and saving a run, and seeing progress afterward. Some guidance is generated or adapted automatically and should be treated as fitness guidance, not medical advice.

### What to Test

Please focus on:

- Sign in with Apple or Google, then complete runner onboarding.
- Open Terms and Privacy from sign-in and Settings; if a Terms-version gate is enabled for the build, confirm accept, sign-out, and account-deletion paths.
- Review Today's suggested workout and readiness adjustment.
- Start, pause, resume, finish, and save an outdoor run.
- Confirm GPS route, elapsed time, distance, pace, photos, and Live Activity behavior.
- Try Apple Health import/write access and optional Apple Music connection.
- Review Progress, recent activity details, goals, and guide guidance in Me.
- Try private live-run sharing only with someone you trust.
- In Settings, confirm sign-out and Delete Account are understandable and functional.

Please report crashes, permission loops, missing activity data, inaccurate state after relaunch, confusing guidance, or any screen that blocks completion.

For this build, pay extra attention to the redesigned activity launch flow:

- Confirm the map fills the setup area and the two compact control rows remain readable on a smaller iPhone.
- Switch among Planned, Freestyle, Distance, Time, and Calories; choosing a mode should not open an editor.
- Tap the goal value card to use presets or a custom target, then verify Start immediately enters countdown and live recording.
- Configure Music, Live Track, Shoes, Indoor/Outdoor, and Voice Guide directly from the dock.
- Verify the center Today position becomes Start during setup, and that calorie goals show estimated live progress.

### Beta Release Notes

- [iOS] Give the scale camera a 56-point ring shutter
- [iOS] Use an icon-only shutter for on-device scale reading
- [iOS] Put route preview actions on one row
- [iOS] Keep the scale shutter mode stable while the camera is open
- [iOS] Disclose scale photo sending on the shutter
- Plus 54 more fixes and improvements

### App Store What's New

Log private weigh-ins from Today and use your iPhone camera to read your scale. Track weekly activity streaks, see upcoming runs in your Group calendar, and share activity cards with photos or routes. Preview shared Apple Maps and Google Maps routes and import GPX files.

### App Store Promotional Text

Personalized training and race plans, live guidance, warm up and stretch routines, deep insights, run with with friends, share live location with loved ones.

### How to Report Feedback

When no activity is recording, shake your iPhone twice within three seconds to open **Send feedback**. Choose **Bug** or **Suggestion**, describe what happened, and optionally include app/device details and a privacy-filtered tail of recent Plainstride logs. Plainstride automatically captures the screen you were viewing; you can annotate it with the red marker, undo marks, or remove the screenshot. Tap **Submit report** to send it directly to the Plainstride team.

If shaking is inconvenient or unavailable, open **Me > Settings > Send feedback** instead.

### Feedback Email

Owner must confirm: `[SUPPORT_EMAIL]`

Suggested temporary value if no support inbox exists: `bruce.xia74@gmail.com`.

### TestFlight Review Contact

- First name: `Jiahe`
- Last name: `Xia`
- Email: `[REVIEW_EMAIL]`
- Phone: `[REVIEW_PHONE_WITH_COUNTRY_CODE]`

### Sign-In Information

- Sign-in is required.
- Sign in with Apple and Google are available.
- Preferred review path: Sign in with Apple; no shared test password is required.
- If Apple requests a dedicated account, create a reviewer-owned account through the normal provider flow. Do not share a personal Apple or Google password.

### Review Notes

Plainstride is an iPhone running and fitness beta. A reviewer can sign in with Apple, complete the short runner intake, and use the Today and Me areas without granting optional permissions.

Location is requested when the reviewer starts an outdoor activity, chooses an exact meetup point for a Social activity event, or enables local weather context. Precise/background location records an active route and keeps the session accurate while the screen is locked or the app is backgrounded. Choosing a meetup point stores one exact latitude/longitude pair with that event so participants can find the marker; it is not continuous location collection. Location is not continuously collected when an activity, meetup selection, or explicit live share is not active.

Camera access captures optional still photos during an activity. Microphone and speech recognition support optional short voice activity commands. Apple Health read/write access imports workouts and saves completed workouts. Apple Music access provides optional workout playback. WeatherKit uses a one-shot location request for local running conditions. Live Activities show active workout status on the Lock Screen and Dynamic Island.

Private live-run sharing is user-initiated. The runner explicitly arms sharing, receives a private link through the system Share Sheet, and can stop sharing. The default beta build does not enable the broader social feed.

Account deletion is available from Me > Settings > Delete Account. It requires provider reauthentication when needed, deletes server account data, clears local Plainstride data, and signs the user out.

Plainstride provides general fitness guidance and is not a medical service. All permission-dependent features remain optional unless the reviewer actively enters that feature.

## App Store Product Copy

The current live description below is the source for preserving listing copy. The early subtitle and keyword drafts are historical, not instructions to overwrite live fields.

- Subtitle: `Your adaptive running guide`
- Promotional text: preserve the exact approved **App Store Promotional Text** above; this early draft is not a source for overwriting current listing copy.
- Keywords: `running,run tracker,training plan,AI guide,GPS,workout,fitness,pace,marathon,5K`

### Description

Current live English (U.S.) copy, preserved exactly from App Store Connect on November 21, 2026:

Tired of juggling between multiple apps for tracking, training, stretching, and countless paywalls?
Plainstride bring it all, completely free!

Get a personalized workout, hear guidance during your run,  adjust your training when life changes.
Run with your group, share live location with your loved ones!

MEET YOUR AI ACTIVITY BUDDY
Your AI buddy helps you decide what to do today based on your goals, fitness, schedule, readiness, and recent training. Set smart, flexible goals based on distance, time, or calories, and explore a robust library of prebuilt plans and curated workouts. When life changes the plan, Plainstride adapts your workout and explains why, so you can spend less time guessing and more time moving.
GO SOLO OR BRING THE CREW
During a group run, walk, or ride, track your distance, time, pace, and route, capture shared moments with photos, and enjoy optional spoken guidance and Apple Music playback. When someone can’t join, share a private live link so they can follow along and cheer you on from wherever they are.
CELEBRATE & TRACK PROGRESS
Afterward, celebrate the miles together and see how far you’ve come. Review recent activities, weekly progress, trends, personal records, race predictions, and shoe mileage. Optional Apple Health and local weather integrations keep the experience connected while leaving you in control.
KEY FEATURES:
• Multi-Sport Tracking: Full support for running, walking, and biking
• AI Activity Buddy: Personalized, adaptive guidance for your workouts
• Smart Goal Setting: Flexible targets based on distance, time, or calories
• Curated Workouts: A wide variety of prebuilt training plans and guided sessions
• Group Sessions: Fun, social tracking for group runs, walks, or rides
• Smart Adjustments: Readiness-aware daily plans that fit real life
• Live Tracking: Private live-activity sharing with friends and family
• Memories: Capture photos of memorable miles together
• Audio Integration: Optional Apple Music playback and spoken guidance
• Versatile Tracking: Outdoor GPS and indoor activity recording
• In-Motion Controls: Pause, resume, goal-tracking, and Live Activities support
• Deep Analytics: Activity history, weekly trends, records, and progress insights
• Apple Health: Optional Health import and manual workout logging
• Smart Context: Local weather insights for planning your route
Move for the goal. Stay for the good company.
—
Disclaimer: Plainstride provides fitness guidance, not medical advice. Availability of Apple services and device features varies by region, subscription, hardware, and operating system.

## URLs and Ownership Blockers

The following must be publicly reachable before App Store submission. They are not needed for the first internal TestFlight build.

- Support URL: `https://plainstride.ai/support`
- Terms of service URL: `https://plainstride.ai/terms`
- Privacy policy URL: `https://plainstride.ai/privacy`
- Marketing URL (optional): `[PUBLIC_MARKETING_URL]`
- Privacy choices/account deletion URL (optional): `[PUBLIC_PRIVACY_CHOICES_URL]`

The support, Terms, and privacy pages are served by the same Cloud Run service as the marketing homepage and live/invitation functionality. Deploy the current backend before entering these URLs in App Store Connect.

## App Privacy Working Draft

Do not publish these answers until production retention and third-party processing are confirmed. Data stored only on the device is not “collected” for Apple's label.

Likely collected and linked to identity:

- Contact Info: email address returned by Apple or Google sign-in.
- Identifiers and account metadata: provider identifiers plus the current accepted Terms version and acceptance time.
- Fitness: onboarding profile, plan/readiness inputs, workout/activity data, and guidance feedback sent to the backend.
- Precise Location: one exact meetup coordinate pair for Social activity events, active live-share coordinates, and any uploaded route/activity coordinates.
- User Content: assistant messages, activity reflections, and user-submitted live-share/contact fields; include photos only if the production build uploads them.

Confirm before selecting:

- Diagnostics: in-app feedback can send optional app/device details and a privacy-filtered recent-log attachment linked to the authenticated account. Confirm the exact App Store Connect diagnostic subtype against the submitted build and final privacy policy.
- Health: Apple Health values that remain on device are not collected; select Health only if they are sent to the backend.
- Contacts: do not select merely because a user manually enters or shares with a trusted person; review what the backend retains.
- Photos: local activity photos are not collected unless upload is enabled.
- Tracking: current privacy manifest says no tracking; do not declare tracking unless cross-company advertising or tracking is added.

Expected purposes are App Functionality and, where the companion uses runner data to personalize guidance, Product Personalization. Do not select Third-Party Advertising or Developer Advertising unless product behavior changes.

## Final Upload Checklist

- Confirm an Apple Distribution identity with its private key is usable in Keychain.
- Confirm automatic signing for both the app and Live Activity extension under team `WT54K7D7VH`.
- Confirm App Store Connect app record, agreements, and capabilities.
- Fill the support email, reviewer email, and reviewer phone above.
- Run the physical-device acceptance list in `docs/app-store-release.md`.
- Build `1.7.18 (72)` was archived, validated, and uploaded with the repository helper. Apple processing completed; the helper populated **What to Test** and confirmed the build in the `Plainstride Team` internal group.
- Version `1.7.18 (72)` is **Waiting for Review**, submitted with automatic release after approval; approval and public availability remain pending.
- For external testing, enter the prepared Test Information and submit the first build for TestFlight App Review; group assignment does not bypass that review.
