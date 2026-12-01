# Live voice messages

Open when changing active-run private replies, participant messages, leader broadcasts, or their privacy/audio lifecycle.

## Contract

- Invited cheering retains accepted-connection invitations, original AAC cheers, delivery/heard receipts and explicit heart acknowledgment. The runner's private reply target comes from the original cheer record; supporters can reply to that runner only. No general message inbox.
- Group voice is independent of precise-location sharing. Opening voice never joins a live map. Both ends must have a canonical event recording (`startedAt`, no outcome/resolution/voice-ended marker, no left status), current group eligibility and no applicable blocks. RSVP/membership alone never grants voice.
- Host-owned `live_cheer_voice` capability gates both kinds. For groups, only the active creator or an explicitly designated currently active leader can broadcast. A designation is bound to the participant's recording start, not group-admin status. The host can revoke it immediately.
- A voice room has an immutable ID and expiry. Safety rooms cannot outlive the share. Adhoc rooms cannot outlive the event. Scheduled rooms expire eight hours after the earliest active recording's start, independently of the planned finish time. Individual recordings older than eight hours are ineligible. Room tombstones remain so a stale event/map activation cannot reopen old voice or leadership.
- Messages expire after two minutes. Every audio fetch and played receipt reauthorizes current participants, blocks, closure and leader grants. Broadcast recipients are a snapshot of eligible active runners, with separate delivery/heard receipts; users starting later do not receive old broadcasts.
- Dedicated `voice_room` realtime channels grant subscribe-only tokens after the same canonical room authorization. REST publishes an empty `voice.available` hint for both group and cheer messages. Channels carry only wake-up metadata, never audio, recipient lists or sender identity. Clients must treat events as untrusted hints and fetch authenticated REST. Four-second coalesced recovery fetches cover reconnects without a map transport; opening voice never authorizes a location channel.
- Uploads are capped at 160 KB, one AAC-LC `mp4a` audio track and 15 seconds of user recording/presentation. AAC priming and final-packet padding may extend the encoded media by at most **four codec frames and 200 ms** (the smaller bound). ASC and version-zero sample-entry rates must agree; packet count, codec frame length, `stts`, `mdhd`, and `stsz` must remain consistent. A forged short timeline cannot bypass the independent packet-count duration bound.
- A single nonnegative, unit-rate version-zero/one edit is supported and must trim only that bounded overhead. Without an edit list, the submitted recording duration must agree within the same bounded overhead (and cannot exceed 15 seconds); returned `durationMs` is the lesser of that submitted duration and encoded timeline. With an edit it is the validated presentation duration. Free-form gapless tags such as Apple `iTunSMPB` are not trusted. This is bounded container validation, not an audio decode or proof of exactly 15 seconds of audible speech.
- Native app capture remains 22,050 Hz and new clients stop at 14.5 seconds; valid existing 15-second native uploads remain accepted. Unsupported edit lists, program-config-element channel layouts, and version-zero sample rates outside 7,350–65,535 Hz are rejected. The absolute 200 ms bound can reject low-rate clips whose AAC padding exceeds it; an 8,000 Hz ffmpeg 15-second fixture is one such case. Manual ffmpeg clips at 11,025/22,050/44,100/48,000 Hz and macOS Apple-framework clips at 22,050 Hz were accepted at the 15-second boundary. These synthetic probes do not establish actual iOS/Android recorder interoperability.
- Per-room limits: 128 fresh messages, 12 messages per sender per minute, at most 256 broadcast recipients. Broadcast cooldown is 15 seconds, enforced by a transactional compare-and-update. Serializable transactions reject concurrent authorization changes with retryable 409.
- Automatic playback defaults on for cheering. Per-run tap-to-listen and mute controls apply to social audio, alongside the master Voice switch. Only successful, uninterrupted playback earns Heard. Workout/navigation cues have priority. Recording cancels on disposal/account/context changes; temporary files and audio routing are restored.

## Backend setup and cleanup

Production rollout is complete; see [backend-deploy.md](backend-deploy.md#live-voice-rollout--2026-11-30) for the exact image, preserved configuration, atomic schema/initializer proof and verification limits. The production initializer has already run once; do not rerun it. The commands below are for a new environment. Production used targeted additive DDL rather than a general schema push.

Apply the current schema before deploying clients:

```sh
cd backend
npm run db:generate
npm run build
npm run db:push
node dist/scripts/initializeVoiceParticipation.js
```

Run the initializer once before enabling this feature. It marks **every existing started participation** voice-ended, including currently active recordings, because historical completed/deleted recordings cannot reliably be distinguished from unresolved ones. Those recordings do not gain group voice; subsequent event recordings can use it. Do not rerun the initializer after rollout. Recording end has an independent `voiceEndedAt` tombstone that deletion of a saved activity or RSVP changes cannot clear.

No existing audio data is migrated. `LiveVoiceRoom`, `LiveVoiceLeader`, `LiveVoiceMessage`, and `LiveVoiceReceipt` are additive tables.

`npm run planning:maintenance` deletes expired voice-message audio/receipts and legacy cheers older than two minutes. Keep the existing maintenance schedule running; without a maintenance invocation, expiry prevents access but does not establish physical byte deletion. New sends also sweep expired room messages. Immutable room tombstones contain context/expiry metadata only and intentionally remain. Leadership references belong to the immutable room.

## Verification limits

Build/static review does not establish microphone gesture behavior, AAC decoder interoperability, cross-device delivery, background execution, Bluetooth/music restoration, interruptions, large text, theme rendering or physical latency. Verify with two authenticated devices in an active event, including a runner who never enables precise-location sharing. Check finish/leave/block/revoke and room expiry during recording and playback, automatic/manual/mute/master Voice, and interruption by a workout/navigation cue. Do not run simulator/emulator checks or suites unless explicitly requested.

## Client ownership

- iOS `LiveVoiceMessageStore` is scoped to the active recording or invited follower screen; `VirtualGuide` owns the speech lane and preempts social recording/playback for guide cues. Each authorized room observes its own metadata-only transport and coalesces recovery refreshes.
- Android `LiveVoiceViewModel` coordinates the authenticated room state; `LiveShareCoordinator.voicePolicy` is the observable per-run automatic/mute owner shared with original cheering. `VoiceClipRecorder` is shared by original cheers and new messages. `LiveSpeechArbiter` owns the process speech lane; guide output preempts social recording/playback. MediaPlayer requests transient ducking focus and releases it on success, failure or cancellation.
- Both platforms present explicit named private audience or active-runner broadcast audience before recording. Hold/release/slide-cancel has a start/send/cancel button alternative. Leader changes and delivery results use temporary feedback; per-recipient receipt counts distinguish Sent, Delivered and Heard.
- Lock/background transitions cancel microphone capture. Active recording runners retain social playback when the OS audio session/focus permits, including phone-in-pocket use; follower screens pause background playback and fetching until foreground. Actual audio interruptions cancel playback without Heard.
