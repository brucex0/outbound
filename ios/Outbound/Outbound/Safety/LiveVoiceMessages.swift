import Ably
import AVFoundation
import Combine
import SwiftUI
import UIKit

struct LiveVoiceContext: Equatable { let kind: String; let id: String }
struct InlineVoiceItem: Identifiable {
    let id: String; let roomID: String; let contextID: String; let kind: String
    let senderID: String; let name: String; let avatarURL: URL?; let audience: String
    let createdAt: Date; let expiresAt: Date; let audio: Data; let durationMs: Int; let original: Bool
}
struct InlineVoiceTarget {
    let roomID: String; let kind: String; let contextID: String; let recipientID: String?; let name: String
    let audience: String; let cardID: String?; let expiresAt: Date
    var usesParticipantPopover = false
}

/// Sole owner of both original Cheers and room audio, queue, current card and pinned capture.
@MainActor
final class LiveVoiceMessageStore: NSObject, ObservableObject, @preconcurrency AVAudioRecorderDelegate {
    @Published private(set) var unavailableRooms: Set<String> = []
    @Published private(set) var rooms: [String: LiveVoiceRoomDTO] = [:]
    @Published private(set) var current: InlineVoiceItem?
    @Published private(set) var speaking: InlineVoiceItem?
    private var guidePlaybackObservation: AnyCancellable?
    @Published private(set) var outgoing: InlineVoiceTarget?
    @Published private(set) var isRecording = false
    @Published private(set) var isPermissionPending = false
    @Published private(set) var isSending = false
    @Published private(set) var acknowledgedID: String?
    @Published private(set) var receipted: Set<String> = []
    @Published var feedback: String?
    private var contexts: [LiveVoiceContext] = []
    private var queue: [InlineVoiceItem] = []
    var retainsEventState = false
    private var isPresentationFixture = false
    private(set) var coachPresentation = false
    private var needsCoachBaseline = false
    private var visibilityGeneration = UUID()
    private var manualIDs: Set<String> = []
    @Published private(set) var missedClips: [InlineVoiceItem] = []

#if DEBUG
    func seedCoachFixture() {
        isPresentationFixture = true
        rooms["group"] = .init(id: "fixture", kind: "group", expiresAt: Date().addingTimeInterval(3600), isHost: true, canBroadcast: true, participants: [.init(id: "rina", displayName: "Rina", isLeader: false, avatarUrl: nil)])
        contexts = [.init(kind: "group", id: "coach-fixture")]
        if ProcessInfo.processInfo.arguments.contains("-CoachFixtureRecording") {
            outgoing = .init(roomID: "fixture", kind: "group", contextID: "coach-fixture", recipientID: nil, name: String(localized: "voice.audience_all"), audience: "broadcast", cardID: nil, expiresAt: Date().addingTimeInterval(3600))
            isRecording = true
        }
    }
#endif
    func setCoachPresentation(_ enabled: Bool) {
        guard coachPresentation != enabled else { return }
        cancelPlayback(); cancelRecording()
        coachPresentation = enabled
        if enabled { needsCoachBaseline = true; manualIDs.formUnion(queue.map(\.id)) }
        else { needsCoachBaseline = false; manualIDs = []; missedClips = [] }
    }
    func suspendEvent() {
        visibilityGeneration = UUID()
        cancelPlayback(); cancelRecording(); foreground = false
        transports.values.forEach { $0.close() }; transports = [:]
        queue = []; missedClips = []; needsCoachBaseline = coachPresentation
    }
    func playMissed(_ item: InlineVoiceItem) {
        guard foreground, coachPresentation, !busy, item.expiresAt > Date() else { return }
        track("manual_play_requested", audience: item.audience)
        manualIDs.remove(item.id); pump(preferredID: item.id)
    }

    private var suppressed: [String: Date] = [:]
    private var completedIDs: [String: Date] = [:]
    private var receiptRetries: [String: InlineVoiceItem] = [:]
    private var frozen: InlineVoiceTarget?
    private var refreshing = false
    private var authorizing = false
    private var retryingReceipts = false
    private var foreground = true
    private var transports: [String: AblySessionTransport] = [:]
    private var accountID: String?
    private var revision = UUID()
    private var permissionRevision = UUID()
    private var recorder: AVAudioRecorder?
    private var recordingLimit: Task<Void, Never>?
    private var playingID: String?
    private var playbackDeadline: Task<Void, Never>?
    private var priorAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private let standalonePlayer = GuideAudioPlayer()
    weak var guide: VirtualGuide?
    var analyticsManager: AnalyticsManager?
    var voiceEnabled = true { didSet { if !voiceEnabled { cancelPlayback(); cancelRecording() } } }
    var pinnedTarget: InlineVoiceTarget? { frozen }
    var busy: Bool { frozen != nil || isSending }
    var hasGroup: Bool { rooms["group"] != nil }

    func configure(_ values: [LiveVoiceContext], guide: VirtualGuide?, enabled: Bool) {
        let account = AuthStore.currentUserId
        if accountID != account { stop(); accountID = account }
        else if contexts != values {
            let removed = contexts.filter { !values.contains($0) }
            if !removed.isEmpty {
                revision = UUID(); isSending = false; cancelPlayback(); cancelRecording()
                for context in removed {
                    if let room = rooms.removeValue(forKey: context.kind) { unavailableRooms.remove(room.id); transports.removeValue(forKey: room.id)?.close() }
                    transports.removeValue(forKey: "original:" + context.id)?.close()
                    queue.removeAll { $0.kind == context.kind && $0.contextID == context.id }
                    receiptRetries = receiptRetries.filter { !($0.value.kind == context.kind && $0.value.contextID == context.id) }
                    if current?.kind == context.kind && current?.contextID == context.id { current = nil }
                    if outgoing?.kind == context.kind && outgoing?.contextID == context.id { outgoing = nil }
                }
            }
        }
        contexts = values
        self.guide = guide; voiceEnabled = enabled
        guidePlaybackObservation = guide?.$isSocialAudioPlaying.sink { [weak self] playing in
            if !playing { self?.speaking = nil }
        }
    }
    func expire() {
        if let guide {
            if !guide.isPlayingSocialAudio { speaking = nil }
        } else if !standalonePlayer.isSpeaking { speaking = nil }
        sweep(); pump()
    }
    func tick() async {
        sweep()
        await refresh()
    }
    private func sweep() {
        let now = Date()
        suppressed = suppressed.filter { $0.value > now }
        completedIDs = completedIDs.filter { $0.value > now }
        receiptRetries = receiptRetries.filter { $0.value.expiresAt > now }
        receipted = receipted.intersection(suppressed.keys)
        queue.removeAll { $0.expiresAt <= now || suppressed[$0.id] != nil || completedIDs[$0.id] != nil }
        missedClips = queue.filter { manualIDs.contains($0.id) }.sorted { $0.createdAt < $1.createdAt }
        if (current?.expiresAt ?? .distantFuture) <= now, !busy { current = nil }
        if (outgoing?.expiresAt ?? .distantFuture) <= now { outgoing = nil }
        if let frozen, frozen.expiresAt <= now, !isSending { cancelRecording() }
    }
    func refresh() async {
        guard !isPresentationFixture else { return }
        guard foreground || (!coachPresentation && guide != nil), !refreshing, !authorizing, accountID != nil, accountID == AuthStore.currentUserId else { return }
        refreshing = true; defer { refreshing = false }
        let token = revision
        let visibility = visibilityGeneration
        var establishedGroupBaseline = false
        for context in contexts {
            do {
                let room = try await APIClient.shared.liveVoiceContext(kind: context.kind, id: context.id)
                guard token == revision, visibility == visibilityGeneration, !Task.isCancelled else { return }
                rooms[context.kind] = room
                unavailableRooms.remove(room.id)
                if let outgoing, outgoing.roomID == room.id, !valid(outgoing), !busy { self.outgoing = nil }
                if let frozen, frozen.roomID == room.id, !valid(frozen), !isSending { cancelRecording() }
                if let current, current.roomID == room.id, !room.participants.contains(where: { $0.id == current.senderID }) { dismissCurrent() }
                if transports[room.id] == nil {
                    transports[room.id] = AblySessionTransport(kind: "voice_room", sessionID: room.id, api: APIClient.shared) { [weak self] message in
                        guard message.name == "voice.available" else { return }; Task { @MainActor [weak self] in await self?.refresh() }
                    }
                }
                if context.kind == "cheer", room.isHost, transports["original:" + context.id] == nil {
                    transports["original:" + context.id] = AblySessionTransport(kind: "live_share", sessionID: context.id, api: APIClient.shared) { [weak self] message in
                        guard message.name == "cheer.available" else { return }; Task { @MainActor [weak self] in await self?.refresh() }
                    }
                }
                let feed = try await APIClient.shared.liveVoiceMessages(roomID: room.id)
                guard token == revision, visibility == visibilityGeneration, accountID == AuthStore.currentUserId, !Task.isCancelled else { return }
                complete(feed.completed)
                var incoming = feed.messages.compactMap { m -> InlineVoiceItem? in
                    guard let data = Data(base64Encoded: m.audioBase64) else { ActivityDiagnosticLog.error(.sync, "Inline voice operation=decode_payload category=invalid_base64"); return nil }
                    return .init(id: m.id, roomID: room.id, contextID: context.id, kind: context.kind, senderID: m.sender.id, name: m.sender.displayName, avatarURL: m.sender.avatarUrl, audience: m.audience, createdAt: m.createdAt, expiresAt: m.expiresAt, audio: data, durationMs: m.durationMs, original: false)
                }
                if context.kind == "cheer", room.isHost {
                    let cheers = try await APIClient.shared.fetchVoiceCheers(shareID: context.id).cheers
                    guard token == revision, visibility == visibilityGeneration, accountID == AuthStore.currentUserId, !Task.isCancelled else { return }
                    incoming += cheers.compactMap { m in
                        guard let data = m.audioData else { ActivityDiagnosticLog.error(.sync, "Inline voice operation=decode_cheer category=invalid_base64"); return nil }
                        return .init(id: m.id, roomID: room.id, contextID: context.id, kind: "cheer", senderID: m.sender.id, name: m.sender.displayName, avatarURL: m.sender.avatarUrl, audience: "private", createdAt: m.createdAt, expiresAt: min(room.expiresAt, m.createdAt.addingTimeInterval(120)), audio: data, durationMs: m.durationMs, original: true)
                    }
                }
                guard token == revision, visibility == visibilityGeneration, !Task.isCancelled else { return }
                if let playingID, queue.contains(where: { $0.id == playingID && $0.roomID == room.id }), !incoming.contains(where: { $0.id == playingID }) { cancelPlayback() }
                if coachPresentation && needsCoachBaseline { manualIDs.formUnion(incoming.map(\.id)) }
                queue.removeAll { $0.roomID == room.id }; queue += incoming
                if context.kind == "group" { establishedGroupBaseline = true }
            } catch is CancellationError { return }
            catch {
                log("refresh", error)
                guard token == revision, visibility == visibilityGeneration else { return }
                handleReadFailure(context, error: error)
            }
        }
        retryReceipts()
        if coachPresentation, establishedGroupBaseline { needsCoachBaseline = false }
        sweep(); refreshing = false; pump()
    }
    private func terminal(_ error: Error) -> Bool {
        guard case let APIError.http(status, _, _) = error else { return false }
        return [401, 402, 403, 404, 410].contains(status)
    }
    private func handleReadFailure(_ context: LiveVoiceContext, error: Error) {
        guard let room = rooms[context.kind] else { return }
        unavailableRooms.insert(room.id); cancelPlayback()
        if frozen?.roomID == room.id, !isSending { cancelRecording() }
        guard terminal(error) else { return } // Keep the played card until canonical expiry across network/5xx failures.
        rooms.removeValue(forKey: context.kind); transports.removeValue(forKey: room.id)?.close()
        queue.removeAll { $0.roomID == room.id }
        if current?.roomID == room.id { current = nil }; if outgoing?.roomID == room.id { outgoing = nil }
    }
    private func retryReceipts() {
        guard !retryingReceipts else { return }; retryingReceipts = true
        let token = revision; let items = Array(receiptRetries.values)
        Task { @MainActor [weak self] in
            guard let self else { return }; defer { self.retryingReceipts = false }
            guard token == self.revision, self.accountID == AuthStore.currentUserId else { return }
            for item in items where item.expiresAt > Date() {
                do {
                    if item.original { _ = try await APIClient.shared.markVoiceCheerPlayed(shareID: item.contextID, cheerID: item.id) }
                    else { _ = try await APIClient.shared.markLiveVoicePlayed(roomID: item.roomID, messageID: item.id) }
                    guard token == self.revision else { return }; self.receiptRetries.removeValue(forKey: item.id); self.receipted.insert(item.id)
                } catch { self.log("played_receipt", error) }
            }
        }
    }
    private func pump(preferredID: String? = nil) {
        guard !refreshing, !authorizing, !busy, voiceEnabled, (foreground || (!coachPresentation && guide != nil)), playingID == nil else { return }
        if let guide, !guide.canPlayVoiceCheers { return }
        guard let item = queue.filter({ $0.expiresAt > Date() && suppressed[$0.id] == nil && completedIDs[$0.id] == nil && !unavailableRooms.contains($0.roomID) && !manualIDs.contains($0.id) && (preferredID == nil || $0.id == preferredID) }).min(by: { $0.createdAt < $1.createdAt }) else { return }
        playingID = item.id; authorizing = true; let token = revision
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.authorizing = false }
            guard token == self.revision, self.accountID == AuthStore.currentUserId else { return }
            do {
                let room = try await APIClient.shared.liveVoiceContext(kind: item.kind, id: item.contextID)
                guard token == self.revision, self.accountID == AuthStore.currentUserId, self.playingID == item.id, !self.busy else { return }
                let authorized: Bool
                if item.original { authorized = try await APIClient.shared.fetchVoiceCheers(shareID: item.contextID).cheers.contains { $0.id == item.id } }
                else { authorized = try await APIClient.shared.liveVoiceMessages(roomID: item.roomID).messages.contains { $0.id == item.id } }
                guard token == self.revision, self.accountID == AuthStore.currentUserId, self.playingID == item.id, !self.busy, self.voiceEnabled else { return }
                guard authorized, room.id == item.roomID, room.participants.contains(where: { $0.id == item.senderID }), item.expiresAt > Date() else { self.playingID = nil; self.queue.removeAll { $0.id == item.id }; return }
                self.startAuthorized(item, token: token)
            } catch { self.log("play_authorization", error); if token == self.revision { self.playingID = nil; self.handleReadFailure(.init(kind: item.kind, id: item.contextID), error: error) } }
        }
    }
    private func startAuthorized(_ item: InlineVoiceItem, token: UUID) {
        guard !busy, (foreground || (!coachPresentation && guide != nil)), voiceEnabled else { playingID = nil; return }
        if let guide, !guide.canPlayVoiceCheers { playingID = nil; return }
        let completion: () -> Void = { [weak self] in
            guard let self, self.revision == token, self.playingID == item.id, self.voiceEnabled else { return }
            self.playingID = nil; self.speaking = nil; self.playbackDeadline?.cancel()
            self.suppressed[item.id] = item.expiresAt; self.receiptRetries[item.id] = item
            self.track("played", audience: item.audience); if item.original { self.trackLegacy(.liveVoiceCheerPlayed) }; self.retryReceipts(); self.pump()
            Task { @MainActor [weak self] in await self?.refresh() }
        }
        let started = guide.map { $0.playVoiceCheer(item.audio, completion: completion) } ?? standalonePlayer.playSequence([item.audio], completion: completion)
        guard started else { playingID = nil; return }
        // Only actual audio start replaces the visible card. Receipt remains completion-only.
        if let previous = current, previous.id != item.id { suppressed[previous.id] = previous.expiresAt }
        current = item; speaking = item; acknowledgedID = nil
        playbackDeadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(min(item.durationMs + 1000, max(1, Int(item.expiresAt.timeIntervalSinceNow * 1000))))) } catch { return }
            guard let self, self.playingID == item.id else { return }; self.cancelPlayback(); self.pump()
        }
    }
    func replyTarget() -> InlineVoiceTarget? {
        guard let item = current else { return nil }
        return .init(roomID: item.roomID, kind: item.kind, contextID: item.contextID, recipientID: item.senderID, name: item.name, audience: "private", cardID: item.id, expiresAt: rooms[item.kind]?.expiresAt ?? item.expiresAt)
    }
    var defaultTarget: InlineVoiceTarget? {
        guard let room = rooms["cheer"], !room.isHost, let person = room.participants.first, let context = contexts.first(where: { $0.kind == "cheer" }) else { return nil }
        return .init(roomID: room.id, kind: "cheer", contextID: context.id, recipientID: person.id, name: person.displayName, audience: "private", cardID: nil, expiresAt: room.expiresAt)
    }
    func choose(_ person: LiveVoicePersonDTO, room: LiveVoiceRoomDTO, broadcast: Bool = false) {
        guard !busy, let context = contexts.first(where: { $0.kind == room.kind }) else { return }
        outgoing = .init(roomID: room.id, kind: room.kind, contextID: context.id, recipientID: broadcast ? nil : person.id, name: broadcast ? String(localized: "voice.audience_all") : person.displayName, audience: broadcast ? "broadcast" : "private", cardID: nil, expiresAt: room.expiresAt)
    }
    func participantTarget(_ userID: String) -> InlineVoiceTarget? {
        let preferredKind = current?.senderID == userID ? current?.kind : "group"
        guard voiceEnabled, let room = rooms.values.sorted(by: {
            if ($0.kind == preferredKind) != ($1.kind == preferredKind) { return $0.kind == preferredKind }
            return $0.kind < $1.kind
        }).first(where: { !unavailableRooms.contains($0.id) && $0.expiresAt > Date() && $0.participants.contains { $0.id == userID } }),
              let person = room.participants.first(where: { $0.id == userID }),
              let context = contexts.first(where: { $0.kind == room.kind }) else { return nil }
        return .init(roomID: room.id, kind: room.kind, contextID: context.id, recipientID: person.id, name: person.displayName, audience: "private", cardID: nil, expiresAt: room.expiresAt, usesParticipantPopover: true)
    }
    func canChooseParticipant(_ userID: String) -> Bool {
        !busy && participantTarget(userID) != nil
    }
    func selectParticipantForCard(_ userID: String) {
        guard !busy else { return }
        // The participant card owns presentation; never create a second outgoing composer.
        clearOutgoing()
        guard canChooseParticipant(userID) else { return }
        track("participant_selected", audience: "private")
    }
    private func valid(_ target: InlineVoiceTarget) -> Bool {
        guard !unavailableRooms.contains(target.roomID), target.expiresAt > Date(), let room = rooms[target.kind], room.id == target.roomID, room.expiresAt > Date() else { return false }
        return target.audience == "broadcast" ? room.canBroadcast : room.participants.contains { $0.id == target.recipientID }
    }
    func beginRecording(_ target: InlineVoiceTarget?) {
        guard !isPresentationFixture else { return }
        guard let target, !busy, foreground, voiceEnabled, valid(target) else { return }
        if let guide, !guide.canPlayVoiceCheers, playingID == nil { return }
        cancelPlayback(); frozen = target; isPermissionPending = true
        let request = UUID(); permissionRevision = request
        guide?.setSocialRecording(true, onInterruption: { [weak self] in self?.cancelRecording() })
        let microphoneReady = AVAudioSession.sharedInstance().recordPermission == .granted
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self, self.permissionRevision == request, self.accountID == AuthStore.currentUserId, self.frozen?.roomID == target.roomID else { return }
                guard granted, self.foreground, self.voiceEnabled, self.valid(target) else { self.feedback = String(localized: "voice.microphone"); self.cancelRecording(); return }
                guard microphoneReady else { self.feedback = String(localized: "voice.microphone_ready"); self.cancelRecording(); return }
                do {
                    let audio = AVAudioSession.sharedInstance(); self.priorAudio = (audio.category, audio.mode, audio.categoryOptions)
                    try audio.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP]); try audio.setActive(true)
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
                    let recorder = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 22_050, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000])
                    recorder.delegate = self; guard recorder.record(forDuration: 14.5) else { throw CocoaError(.fileWriteUnknown) }
                    self.recorder = recorder; self.isPermissionPending = false; self.isRecording = true
                    self.recordingLimit = Task { @MainActor [weak self] in do { try await Task.sleep(for: .milliseconds(14_500)) } catch { return }; self?.finishRecording(send: true) }
                } catch { self.log("record", error); self.feedback = String(localized: "voice.record_failed"); self.cancelRecording() }
            }
        }
    }
    func finishRecording(send: Bool) {
        permissionRevision = UUID(); recordingLimit?.cancel(); recordingLimit = nil
        guard let recorder, let target = frozen else { if !isSending { releaseCapture() }; return }
        let duration = Int(recorder.currentTime * 1000); recorder.stop(); self.recorder = nil; isRecording = false; restoreAudio()
        defer { do { try FileManager.default.removeItem(at: recorder.url) } catch { log("temporary_cleanup", error) } }
        guard send, duration >= 250, valid(target), accountID == AuthStore.currentUserId else { releaseCapture(); return }
        do {
            let data = try Data(contentsOf: recorder.url); isSending = true; let token = revision
            let sendsCheer = target.kind == "cheer" && rooms["cheer"]?.isHost == false
            Task { @MainActor [weak self] in
                guard let self, self.revision == token, self.accountID == AuthStore.currentUserId else { return }
                do {
                    let completion = try await APIClient.shared.sendLiveVoice(roomID: target.roomID, request: .init(clientId: UUID().uuidString, audience: target.audience, recipientId: target.recipientID, audioBase64: data.base64EncodedString(), durationMs: min(duration, 14_500))).completed
                    guard self.revision == token else { return }
                    self.complete(completion)
                    if sendsCheer { self.trackLegacy(.liveVoiceCheerSent, result: "success") }
                    self.feedback = String(localized: "voice.sent"); self.track("sent", audience: target.audience)
                } catch { self.log("send", error); if self.revision == token { self.feedback = String(localized: "voice.send_failed"); self.track("failed", audience: target.audience); if sendsCheer { self.trackLegacy(.liveVoiceCheerSent, result: "failure") } } }
                guard self.revision == token else { return }; self.isSending = false; self.releaseCapture(); await self.refresh()
            }
        } catch { log("read_recording", error); feedback = String(localized: "voice.record_failed"); releaseCapture() }
    }
    func cancelRecording() {
        guard !isSending else { return }; permissionRevision = UUID(); recordingLimit?.cancel(); recordingLimit = nil
        if let recorder { recorder.stop(); do { try FileManager.default.removeItem(at: recorder.url) } catch { log("temporary_cleanup", error) } }
        recorder = nil; isRecording = false; restoreAudio(); releaseCapture()
    }
    private func releaseCapture() { frozen = nil; isPermissionPending = false; guide?.setSocialRecording(false); Task { @MainActor [weak self] in await self?.refresh() } }
    private func complete(_ completion: LiveVoiceCompletionDTO) {
        let ids = Set(completion.messageIds + completion.cheerIds); for id in ids where completedIDs[id] == nil { completedIDs[id] = queue.first(where: { $0.id == id })?.expiresAt ?? (current?.id == id ? current?.expiresAt : nil) ?? Date().addingTimeInterval(120) }
        for item in queue where ids.contains(item.id) { suppressed[item.id] = item.expiresAt }
        queue.removeAll { ids.contains($0.id) }
        if let current, ids.contains(current.id) { suppressed[current.id] = current.expiresAt; self.current = nil }
    }
    func closeParticipantComposer() { cancelRecording(); outgoing = nil }
    func clearOutgoing() { if !busy { outgoing = nil } }
    func dismissCurrent() { if let current { suppressed[current.id] = current.expiresAt }; current = nil }
    func acknowledge() async {
        guard let item = current, item.original, receipted.contains(item.id) else { return }
        do { _ = try await APIClient.shared.acknowledgeVoiceCheer(shareID: item.contextID, cheerID: item.id); if current?.id == item.id { acknowledgedID = item.id }; track("acknowledged", audience: "private"); trackLegacy(.liveVoiceCheerAcknowledged, result: "success") }
        catch { log("acknowledge", error); trackLegacy(.liveVoiceCheerAcknowledged, result: "failure"); feedback = String(localized: "voice.action_failed") }
    }
    func setLeader(_ person: LiveVoicePersonDTO) async {
        guard let room = rooms["group"], room.isHost, !busy else { return }; let token = revision
        do { _ = try await APIClient.shared.setLiveVoiceLeader(roomID: room.id, userID: person.id, enabled: person.isLeader != true); guard token == revision else { return }; track("leader_changed", audience: "broadcast"); await refresh() }
        catch { log("leader", error); if token == revision { feedback = String(localized: "voice.action_failed") } }
    }
    func setForeground(_ visible: Bool) {
        foreground = visible
        if !visible {
            if coachPresentation { suspendEvent() }
            else { if !isPermissionPending { cancelRecording() }; if guide == nil { cancelPlayback() } }
        }
    }
    func interrupt() { cancelPlayback(); cancelRecording() }
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) { guard self.recorder === recorder else { return }; if let error { log("encode_recording", error) } else { ActivityDiagnosticLog.error(.lifecycle, "Inline voice operation=encode_recording category=encoding_failure") }; feedback = String(localized: "voice.record_failed"); cancelRecording() }
    func stop() {
        revision = UUID(); contexts = []; queue = []; rooms = [:]; transports.values.forEach { $0.close() }; transports = [:]; isSending = false; cancelPlayback(); cancelRecording()
        coachPresentation = false; needsCoachBaseline = false; manualIDs = []; missedClips = []; visibilityGeneration = UUID()
        contexts = []; rooms = [:]; unavailableRooms = []; queue = []; current = nil; outgoing = nil; suppressed = [:]; receiptRetries = [:]; completedIDs = [:]; receipted = []; acknowledgedID = nil
    }
    private func cancelPlayback() { playingID = nil; speaking = nil; guide?.stopSocialAudio(); standalonePlayer.stopSpeaking(at: .immediate); playbackDeadline?.cancel(); playbackDeadline = nil }
    private func restoreAudio() { guide?.setSocialRecording(false); guard let priorAudio else { return }; self.priorAudio = nil
        do { let audio = AVAudioSession.sharedInstance(); try audio.setActive(false, options: .notifyOthersOnDeactivation); try audio.setCategory(priorAudio.0, mode: priorAudio.1, options: priorAudio.2) } catch { log("restore_audio", error) }
    }
    private func log(_ operation: String, _ error: Error) { if !(error is CancellationError) { ActivityDiagnosticLog.error(.sync, "Inline voice operation=\(operation) error=\(ActivityDiagnosticLog.errorCategory(error))") } }
    private func trackLegacy(_ event: ProductEventName, result: String? = nil) {
        let properties: [ProductPropertyKey: AnalyticsValue] = result.map { [.result: .string($0)] } ?? [.countBucket: .string(ProductAnalyticsBucket.count(1))]
        Task { await analyticsManager?.track(.init(event, properties: properties)) }
    }
    private func track(_ result: String, audience: String) { Task { await analyticsManager?.track(.init(.liveVoiceMessage, properties: [.result: .string(result), .selectionType: .string(audience), .sourceType: .string("inline")])) } }
}

struct LiveVoiceControls: View {
    @ObservedObject var store: LiveVoiceMessageStore
    let contexts: [LiveVoiceContext]
    var guide: VirtualGuide? = nil
    var voiceEnabled = true
    var showsContent = true
    var coachMode = false
    @Environment(\.analyticsManager) private var analyticsManager
    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            if showsContent, let item = store.current {
                InlineVoiceCard(item: item, recording: store.isRecording, pending: store.isPermissionPending, sending: store.isSending, heartEnabled: store.receipted.contains(item.id), heartSelected: store.acknowledgedID == item.id, allowsReply: store.outgoing == nil && store.pinnedTarget?.usesParticipantPopover != true, canRecord: voiceEnabled && !store.unavailableRooms.contains(item.roomID), canDismiss: !store.busy,
                    begin: { store.beginRecording(store.replyTarget()) }, send: { store.finishRecording(send: true) }, cancel: store.cancelRecording, heart: { Task { await store.acknowledge() } }, dismiss: store.dismissCurrent)
            }
            HStack(alignment: .center, spacing: OutboundSpacing.compact) {
                if showsContent, !store.rooms.isEmpty {
                    Menu {
                        ForEach(Array(store.rooms.values).sorted(by: { $0.kind < $1.kind }), id: \.id) { room in
                            if !room.participants.isEmpty {
                                ForEach(room.participants) { person in Button(person.displayName) { store.choose(person, room: room) } }
                                if room.canBroadcast { Button(String(localized: "voice.audience_all")) { store.choose(.init(id: "", displayName: "", isLeader: nil, avatarUrl: nil), room: room, broadcast: true) } }
                                if room.kind == "group", room.isHost {
                                    Menu(String(localized: "voice.leaders")) { ForEach(room.participants) { person in Button(person.displayName + (person.isLeader == true ? " ✓" : "")) { Task { await store.setLeader(person) } } } }
                                }
                            }
                        }
                    } label: { Image(systemName: "person.2.wave.2").outboundTapTarget() }.disabled(store.busy)
                    .accessibilityLabel(String(localized: "voice.choose_runner"))
                }
                if showsContent, let target = store.outgoing ?? (store.current == nil ? (store.pinnedTarget ?? store.defaultTarget) : nil), !target.usesParticipantPopover {
                    InlineVoiceComposer(store: store, target: target, canRecord: voiceEnabled && !store.unavailableRooms.contains(target.roomID), close: store.clearOutgoing)
                }
            }
        }
        .task(id: contexts.map { $0.kind + $0.id }.joined() + (AuthStore.currentUserId ?? "")) {
            store.analyticsManager = analyticsManager; store.configure(contexts, guide: guide, enabled: voiceEnabled)
            store.setCoachPresentation(coachMode)
            store.setForeground(true)
            var beat = 0
            while !Task.isCancelled { store.expire(); if beat % 4 == 0 { await store.tick() }; beat += 1; do { try await Task.sleep(for: .seconds(1)) } catch { break } }
        }
        .onChange(of: store.isRecording) { _, active in if active && UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: String(localized: "voice.recording")) } }
        .onChange(of: store.isSending) { _, active in if active && UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: String(localized: "voice.sending")) } }
        .onChange(of: voiceEnabled) { _, enabled in store.voiceEnabled = enabled }
        .onChange(of: coachMode) { _, enabled in store.setCoachPresentation(enabled) }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in store.interrupt() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in store.setForeground(false) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in store.cancelRecording() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in store.setForeground(true) }
        .overlay(alignment: .bottom) { if let feedback = store.feedback { Text(feedback).font(.subheadline).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control)) } }
        .task(id: store.feedback) { guard store.feedback != nil else { return }; do { try await Task.sleep(for: .seconds(3)) } catch { return }; store.feedback = nil }
        .onDisappear { if store.retainsEventState { store.suspendEvent() } else { store.stop() } }
    }
}

/// Shared named capture control for the roster and participant card.
struct InlineVoiceComposer: View {
    @ObservedObject var store: LiveVoiceMessageStore
    let target: InlineVoiceTarget
    var canRecord = true
    var allowsCloseDuringCapture = false
    let close: () -> Void

    var body: some View {
        HStack(spacing: OutboundSpacing.compact) {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                Text(target.audience == "broadcast" ? String(localized: "voice.to_group") : target.name).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                if store.busy {
                    Text(String(localized: store.isSending ? "voice.sending" : store.isPermissionPending ? "voice.permission_pending" : "voice.recording")).font(.caption)
                }
            }
            InlineVoiceMic(recording: store.isRecording, pending: store.isPermissionPending, sending: store.isSending,
                begin: { store.beginRecording(target) }, send: { store.finishRecording(send: true) }, cancel: store.cancelRecording)
                .disabled(!canRecord)
            Button(action: close) { Image(systemName: "xmark").outboundTapTarget() }
                .disabled(store.busy && !allowsCloseDuringCapture).accessibilityLabel(String(localized: "voice.cancel"))
        }
        .accessibilityElement(children: .contain)
    }
}

struct InlineVoiceCard: View {
    let item: InlineVoiceItem
    var recording = false; var pending = false; var sending = false; var heartEnabled = false; var heartSelected = false
    var allowsReply = true; var canRecord = true; var canDismiss = true
    let begin: () -> Void; let send: () -> Void; let cancel: () -> Void; let heart: () -> Void; let dismiss: () -> Void
    private var avatar: some View { SocialAvatar(name: item.name, avatarURL: item.avatarURL?.absoluteString, size: 36).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityHidden(true) }
    private var name: some View { Text(item.name).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true) }
    private var close: some View { Button(action: dismiss) { Image(systemName: "xmark").outboundTapTarget() }.buttonStyle(.plain).disabled(!canDismiss).accessibilityLabel(String(localized: "cheer.runner.dismiss")) }
    @ViewBuilder private var actions: some View {
        Image(systemName: "waveform").foregroundStyle(.secondary).accessibilityLabel(String(localized: "voice.title"))
        if allowsReply { InlineVoiceMic(recording: recording, pending: pending, sending: sending, begin: begin, send: send, cancel: cancel).disabled(!canRecord) }
        if item.original { Button(action: heart) { Image(systemName: heartSelected ? "heart.fill" : "heart").outboundTapTarget() }.buttonStyle(.plain).disabled(!heartEnabled).accessibilityLabel(String(localized: "voice.heart")) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: OutboundSpacing.compact) { avatar; name; actions; close }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                HStack(spacing: OutboundSpacing.compact) { avatar; name; Spacer(minLength: 0); close }
                HStack(spacing: OutboundSpacing.compact) { actions }
            }
        }
        if recording || pending || sending { Text(String(localized: sending ? "voice.sending" : pending ? "voice.permission_pending" : "voice.recording")).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(OutboundSpacing.standard).background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.card)).accessibilityElement(children: .contain)
    }
}

struct InlineVoiceMic: View {
    var recording: Bool; var pending: Bool; var sending: Bool
    let begin: () -> Void; let send: () -> Void; let cancel: () -> Void
    @GestureState private var pressing = false
    @State private var dragging = false
    @State private var cancelled = false
    var body: some View {
        Image(systemName: recording ? "waveform.circle.fill" : "mic.fill")
            .font(.title3).outboundTapTarget().background(.quaternary, in: Capsule()).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($pressing) { _, state, _ in state = true }.onChanged { value in
                if !dragging { dragging = true; cancelled = false; begin() }
                if abs(value.translation.width) > 70 || abs(value.translation.height) > 70 { cancelled = true; cancel() }
            }.onEnded { _ in dragging = false; if cancelled { cancel() } else { send() } })
            .accessibilityLabel(String(localized: sending ? "voice.sending" : pending ? "voice.permission_pending" : recording ? "voice.release" : "voice.hold"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if recording { send() } else { begin() } }
            .accessibilityAction(named: Text(String(localized: "voice.cancel")), cancel)
            .disabled(sending)
            .onChange(of: pressing) { _, held in if !held { dragging = false; cancelled = false } }
            .onChange(of: sending) { _, _ in dragging = false; cancelled = false }
    }
}

/// Animates only while the audio owner reports a started clip.
struct LiveVoiceSpeakingWaveform: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Image(systemName: "waveform")
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
            .accessibilityLabel(String(localized: "voice.speaking"))
    }
}

/// Compact direct group composer entry alongside the live recording participants.
struct GroupVoiceAction: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(String(localized: "voice.group_action"), systemImage: "mic.fill")
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, OutboundSpacing.compact)
                .outboundTapTarget()
                .background(.regularMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
