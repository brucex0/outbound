import Ably
import AVFoundation
import Combine
import SwiftUI

struct LiveVoiceContext: Equatable { let kind: String; let id: String }
struct PendingLiveVoice: Identifiable { let roomID: String; let message: LiveVoiceMessageDTO; var id: String { message.id } }

/// Session-owned coordination audio. It never joins a map or persists an inbox.
@MainActor
final class LiveVoiceMessageStore: NSObject, ObservableObject, @preconcurrency AVAudioRecorderDelegate {
    @Published var showsPanel = false
    @Published var selectedKind = "group" { didSet { if oldValue != selectedKind { clearReplyTarget() } } }
    @Published var selectedRecipientID: String? { didSet { if oldValue != selectedRecipientID { clearReplyTarget() } } }
    @Published var broadcast = false { didSet { if broadcast { clearReplyTarget() } } }
    @Published var automatic = true { didSet { track(automatic ? "automatic" : "manual", audience: "settings") } }
    @Published var muted = false { didSet { track(muted ? "muted" : "unmuted", audience: "settings"); if muted { cancelPlayback(); guide?.stopSocialAudio() } } }
    @Published private(set) var rooms: [String: LiveVoiceRoomDTO] = [:]
    @Published private(set) var pending: [PendingLiveVoice] = []
    @Published private(set) var sent: [LiveVoiceSentDTO] = []
    @Published private(set) var isRecording = false
    @Published private(set) var isSending = false
    @Published var feedback: String?
    private var contexts: [LiveVoiceContext] = []
    private var isRefreshing = false
    private var foreground = true
    private var transports: [String: AblySessionTransport] = [:]
    private var accountID: String?
    private var revision = UUID()
    private var recorder: AVAudioRecorder?
    private var recordingRoomID: String?
    private var recordingRecipient: String?
    private var recordingBroadcast = false
    private var recordingReplyID: String?
    private var replyToCheerID: String?
    @Published private(set) var replyDisplayName: String?
    private var permissionRevision = UUID()
    private var recordingLimit: Task<Void, Never>?
    private var playingID: String?
    private var playingRoomID: String?
    private var playbackDeadline: Task<Void, Never>?
    private var priorAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private let standalonePlayer = GuideAudioPlayer()
    weak var guide: VirtualGuide?
    var analyticsManager: AnalyticsManager?
    var voiceEnabled = true { didSet { if !voiceEnabled { cancelPlayback(); cancelRecording() } } }
    var selectedRoom: LiveVoiceRoomDTO? { rooms[selectedKind] }

    func configure(_ contexts: [LiveVoiceContext], guide: VirtualGuide?, enabled: Bool) {
        let account = AuthStore.currentUserId
        if self.contexts != contexts || accountID != account {
            stop(); self.contexts = contexts; accountID = account
            if !contexts.contains(where: { $0.kind == selectedKind }) { selectedKind = contexts.first?.kind ?? "group" }
        }
        self.guide = guide; voiceEnabled = enabled
    }
    func refresh() async {
        guard foreground || guide != nil else { return }
        guard !isRefreshing else { return }; isRefreshing = true
        defer { isRefreshing = false }
        let token = revision
        guard accountID == AuthStore.currentUserId, accountID != nil else { stop(); return }
        for context in contexts {
            do {
                let room = try await APIClient.shared.liveVoiceContext(kind: context.kind, id: context.id)
                guard token == revision, !Task.isCancelled else { return }
                rooms[context.kind] = room
                if isRecording, recordingRoomID == room.id,
                   (recordingBroadcast && !room.canBroadcast || (room.kind == "group" || room.kind == "cheer" && room.isHost) && !recordingBroadcast && !room.participants.contains(where: { $0.id == recordingRecipient })) { cancelRecording() }
                if transports[room.id] == nil {
                    transports[room.id] = AblySessionTransport(kind: "voice_room", sessionID: room.id, api: APIClient.shared) { [weak self] message in
                        guard message.name == "voice.available" else { return }
                        Task { @MainActor [weak self] in await self?.refresh() }
                    }
                }
                if room.participants.count == 1, selectedRecipientID == nil, replyToCheerID == nil { selectedRecipientID = room.participants[0].id }
                let feed = try await APIClient.shared.liveVoiceMessages(roomID: room.id)
                guard token == revision, !Task.isCancelled else { return }
                if playingRoomID == room.id, let playingID, !feed.messages.contains(where: { $0.id == playingID }) { cancelPlayback() }
                pending.removeAll { $0.roomID == room.id }
                pending += feed.messages.map { PendingLiveVoice(roomID: room.id, message: $0) }
                if context.kind == selectedKind { sent = feed.sent }
            } catch is CancellationError { return }
            catch {
                ActivityDiagnosticLog.error(.sync, "Live voice refresh failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                guard token == revision else { return }
                if let failedRoom = rooms[context.kind]?.id {
                    transports.removeValue(forKey: failedRoom)?.close()
                    if playingRoomID == failedRoom { cancelPlayback() }
                }
                rooms.removeValue(forKey: context.kind)
                pending.removeAll { message in !rooms.values.contains { $0.id == message.roomID } }
                cancelRecording()
            }
        }
        pending.removeAll { $0.message.expiresAt <= Date() }
        if automatic, !muted, voiceEnabled, let next = pending.first { play(next) }
    }
    func openReply(shareID: String, cheerID: String, senderName: String, senderID: String) {
        selectedKind = "cheer"; selectedRecipientID = senderID; broadcast = false; replyToCheerID = cheerID; replyDisplayName = senderName; showsPanel = true
    }
    func play(_ value: PendingLiveVoice) {
        guard (foreground || guide != nil), voiceEnabled, !muted, !isRecording, playingID == nil, value.message.expiresAt > Date(), let data = Data(base64Encoded: value.message.audioBase64) else { return }
        if let guide, !guide.canPlayVoiceCheers { return }
        playingRoomID = value.roomID
        playingID = value.id
        let token = revision
        Task { @MainActor [weak self] in
            do {
                let feed = try await APIClient.shared.liveVoiceMessages(roomID: value.roomID)
                guard let self, self.revision == token, self.playingID == value.id,
                      self.accountID == AuthStore.currentUserId, self.voiceEnabled, !self.muted,
                      let fresh = feed.messages.first(where: { $0.id == value.id }), fresh.expiresAt > Date() else { self?.playingID = nil; return }
                self.playingID = nil
                self.playAuthorized(.init(roomID: value.roomID, message: fresh))
            } catch {
                ActivityDiagnosticLog.error(.sync, "Live voice playback authorization failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                if self?.revision == token { self?.playingID = nil }
            }
        }
    }
    private func playAuthorized(_ value: PendingLiveVoice) {
        guard (foreground || guide != nil), voiceEnabled, !muted, !isRecording, playingID == nil, value.message.expiresAt > Date(), let data = Data(base64Encoded: value.message.audioBase64) else { return }
        if let guide, !guide.canPlayVoiceCheers { return }
        playingRoomID = value.roomID
        playingID = value.id
        let token = revision
        let completion: () -> Void = { [weak self] in
            guard let self, self.revision == token, self.playingID == value.id, self.voiceEnabled, !self.muted else { return }
            self.playingID = nil; self.playbackDeadline?.cancel()
            Task { @MainActor [weak self] in
                do {
                    _ = try await APIClient.shared.markLiveVoicePlayed(roomID: value.roomID, messageID: value.id)
                    guard let self, self.revision == token else { return }
                    self.pending.removeAll { $0.id == value.id }
                    self.track("played", audience: value.message.audience)
                } catch { ActivityDiagnosticLog.error(.sync, "Live voice played receipt failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
            }
        }
        let started = guide.map { $0.playVoiceCheer(data, completion: completion) } ?? standalonePlayer.playSequence([data], completion: completion)
        if !started { playingID = nil; return }
        playbackDeadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(min(value.message.durationMs + 1500, max(1, Int(value.message.expiresAt.timeIntervalSinceNow * 1000))))) } catch { return }
            // Guide interruption/failure never invokes success, and never produces Heard.
            guard let self, self.playingID == value.id else { return }; self.cancelPlayback()
        }
    }
    func beginRecording() {
        guard foreground, !isRecording, !isSending, let room = selectedRoom, room.expiresAt > Date(), voiceEnabled else { return }
        if broadcast && !room.canBroadcast { return }
        if (room.kind == "group" || room.kind == "cheer" && room.isHost) && !broadcast && !room.participants.contains(where: { $0.id == selectedRecipientID }) { return }
        if room.kind == "cheer" && room.isHost && replyToCheerID == nil { return }
        let request = UUID(); permissionRevision = request
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self, self.permissionRevision == request, self.accountID == AuthStore.currentUserId else { return }
                guard self.voiceEnabled, self.foreground, let currentRoom = self.selectedRoom, currentRoom.id == room.id, currentRoom.expiresAt > Date(),
                      self.broadcast ? currentRoom.canBroadcast : (currentRoom.kind == "cheer" && !currentRoom.isHost || currentRoom.participants.contains(where: { $0.id == self.selectedRecipientID })) else { return }
                guard granted else { self.feedback = String(localized: "voice.microphone"); return }
                do {
                    self.cancelPlayback()
                    self.guide?.setSocialRecording(true, onInterruption: { [weak self] in self?.cancelRecording() })
                    let audio = AVAudioSession.sharedInstance()
                    self.priorAudio = (audio.category, audio.mode, audio.categoryOptions)
                    // Do not force the speaker: preserve the user's headphone route.
                    try audio.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP])
                    try audio.setActive(true)
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
                    let recorder = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 22_050, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000])
                    recorder.delegate = self
                    guard recorder.record(forDuration: 14.5) else { throw CocoaError(.fileWriteUnknown) }
                    self.recorder = recorder; self.recordingRoomID = room.id; self.recordingRecipient = self.selectedRecipientID
                    self.recordingBroadcast = self.broadcast; self.recordingReplyID = self.replyToCheerID; self.isRecording = true
                    self.recordingLimit = Task { @MainActor [weak self] in
                        do { try await Task.sleep(for: .milliseconds(14_500)) } catch { return }
                        self?.finishRecording(send: true)
                    }
                } catch {
                    self.restoreAudio(); self.feedback = String(localized: "voice.record_failed")
                    ActivityDiagnosticLog.error(.lifecycle, "Live voice recording failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
        }
    }
    func cancelRecording() { permissionRevision = UUID(); finishRecording(send: false) }
    func finishRecording(send: Bool) {
        permissionRevision = UUID(); recordingLimit?.cancel(); recordingLimit = nil
        guard let recorder else { return }
        let duration = Int(recorder.currentTime * 1000)
        recorder.stop(); self.recorder = nil; isRecording = false; restoreAudio()
        defer { do { try FileManager.default.removeItem(at: recorder.url) } catch { ActivityDiagnosticLog.error(.persistence, "Live voice temporary file cleanup failed") } }
        guard send, duration >= 250, let roomID = recordingRoomID, accountID == AuthStore.currentUserId else { return }
        do {
            let audio = try Data(contentsOf: recorder.url)
            let upload = LiveVoiceUploadDTO(clientId: UUID().uuidString, audience: recordingBroadcast ? "broadcast" : "private", recipientId: recordingRecipient, replyToCheerId: recordingReplyID, audioBase64: audio.base64EncodedString(), durationMs: min(duration, 14_500))
            isSending = true; let token = revision
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { if self.revision == token { self.isSending = false } }
                do {
                    _ = try await APIClient.shared.sendLiveVoice(roomID: roomID, request: upload)
                    guard self.revision == token else { return }
                    self.feedback = String(localized: "voice.sent"); self.track("sent", audience: upload.audience); await self.refresh()
                } catch {
                    ActivityDiagnosticLog.error(.sync, "Live voice send failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                    if self.revision == token { self.feedback = String(localized: "voice.send_failed"); self.track("failed", audience: upload.audience) }
                }
            }
        } catch { feedback = String(localized: "voice.record_failed"); ActivityDiagnosticLog.error(.persistence, "Live voice read failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
    }
    func setLeader(_ person: LiveVoicePersonDTO) async {
        guard let room = selectedRoom, room.isHost else { return }
        do {
            _ = try await APIClient.shared.setLiveVoiceLeader(roomID: room.id, userID: person.id, enabled: person.isLeader != true)
            track("leader_changed", audience: "broadcast"); await refresh()
        } catch { feedback = String(localized: "voice.action_failed"); ActivityDiagnosticLog.error(.sync, "Live voice leader update failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
    }
    func setForeground(_ visible: Bool) {
        foreground = visible
        if !visible { cancelRecording(); if guide == nil { cancelPlayback() } }
        else { Task { @MainActor [weak self] in await self?.refresh() } }
    }
    func resetPlaybackPolicy() { automatic = true; muted = false }
    func interrupt() { cancelRecording(); cancelPlayback() }
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        ActivityDiagnosticLog.error(.lifecycle, "Live voice encoding failed")
        cancelRecording(); feedback = String(localized: "voice.record_failed")
    }
    func stop() {
        revision = UUID(); transports.values.forEach { $0.close() }; transports = [:]; cancelRecording(); cancelPlayback(); contexts = []; rooms = [:]; pending = []; sent = []; isSending = false; replyToCheerID = nil; replyDisplayName = nil; selectedRecipientID = nil
    }
    private func clearReplyTarget() { cancelRecording(); replyToCheerID = nil; replyDisplayName = nil }
    private func cancelPlayback() {
        if playingID != nil { guide?.stopSocialAudio(); standalonePlayer.stopSpeaking(at: .immediate) }
        playingID = nil; playingRoomID = nil; playbackDeadline?.cancel(); playbackDeadline = nil
    }
    private func restoreAudio() {
        guide?.setSocialRecording(false)
        guard let priorAudio else { return }; self.priorAudio = nil
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setActive(false, options: .notifyOthersOnDeactivation)
            try audio.setCategory(priorAudio.0, mode: priorAudio.1, options: priorAudio.2)
        } catch { ActivityDiagnosticLog.error(.lifecycle, "Live voice audio restore failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
    }
    private func track(_ result: String, audience: String) {
        Task { await analyticsManager?.track(.init(.liveVoiceMessage, properties: [.result: .string(result), .selectionType: .string(audience), .sourceType: .string(selectedKind)])) }
    }
}

struct LiveVoiceControls: View {
    @ObservedObject var store: LiveVoiceMessageStore
    let contexts: [LiveVoiceContext]
    var guide: VirtualGuide? = nil
    var voiceEnabled = true
    var manualCheer: (() -> Void)? = nil
    @Environment(\.analyticsManager) private var analyticsManager
    var body: some View {
        Button { store.showsPanel = true } label: {
            Label(String(localized: "voice.title"), systemImage: store.muted ? "speaker.slash" : "waveform")
                .font(.subheadline).padding(.horizontal, 10).outboundTapTarget()
        }
        .buttonStyle(.plain)
        .background(.regularMaterial, in: Capsule())
        .sheet(isPresented: $store.showsPanel) { LiveVoicePanel(store: store, manualCheer: manualCheer) }
        .task(id: contexts.map { $0.kind + $0.id }.joined() + (AuthStore.currentUserId ?? "")) {
            store.analyticsManager = analyticsManager
            store.configure(contexts, guide: guide, enabled: voiceEnabled)
            while !Task.isCancelled { await store.refresh(); do { try await Task.sleep(for: .seconds(4)) } catch { break } }
        }
        .onChange(of: voiceEnabled) { _, enabled in store.voiceEnabled = enabled }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in store.interrupt() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in store.setForeground(false) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in store.setForeground(true) }
        .onDisappear { store.stop() }
    }
}

private struct LiveVoicePanel: View {
    @ObservedObject var store: LiveVoiceMessageStore
    var manualCheer: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.section) {
                    Toggle(String(localized: "voice.automatic"), isOn: $store.automatic)
                    Toggle(String(localized: "voice.mute"), isOn: $store.muted)
                    Text(String(localized: "voice.freshness")).font(.caption).foregroundStyle(.secondary)
                    if store.rooms.count > 1 {
                        Picker(String(localized: "voice.context"), selection: $store.selectedKind) {
                            Text(String(localized: "voice.group")).tag("group")
                            Text(String(localized: "voice.cheer")).tag("cheer")
                        }.pickerStyle(.segmented)
                    }
                    if let room = store.selectedRoom {
                        if room.kind == "group" {
                            ForEach(room.participants) { person in
                                HStack {
                                    Button { store.selectedRecipientID = person.id; store.broadcast = false } label: {
                                        HStack { Text(person.displayName); Spacer(); if store.selectedRecipientID == person.id && !store.broadcast { Image(systemName: "checkmark") } }.outboundTapTarget()
                                    }.buttonStyle(.plain)
                                    if room.isHost {
                                        Button { Task { await store.setLeader(person) } } label: { Text(String(localized: person.isLeader == true ? "voice.revoke_leader" : "voice.make_leader")).font(.caption).outboundTapTarget() }.buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius: OutboundRadius.control))
                                    }
                                }
                            }
                            if room.canBroadcast { Toggle(String(localized: "voice.broadcast"), isOn: $store.broadcast) }
                        }
                        if room.kind == "cheer" && room.isHost {
                            Text(String(localized: "voice.reply_help")).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(store.broadcast ? String(localized: "voice.audience_all") : String(format: String(localized: "voice.to"), store.replyDisplayName ?? room.participants.first(where: { $0.id == store.selectedRecipientID })?.displayName ?? String(localized: room.kind == "cheer" ? "voice.cheer_counterpart" : "voice.choose_runner"))).font(.subheadline.weight(.semibold))
                        LiveVoiceRecordButton(store: store)
                        if store.isSending { ProgressView() }
                    } else {
                        Text(String(localized: "voice.unavailable")).foregroundStyle(.secondary)
                        Button(String(localized: "voice.retry")) { Task { await store.refresh() } }.frame(minHeight: 44)
                    }
                    if let manualCheer, !store.automatic { Button(String(localized: "voice.listen_cheer"), action: manualCheer).frame(minHeight: 44).disabled(store.muted || !store.voiceEnabled) }
                    ForEach(store.pending) { value in
                        VStack(alignment: .leading) {
                            Text(value.message.sender.displayName).font(.headline)
                            Text(String(localized: value.message.audience == "broadcast" ? "voice.audience_all" : "voice.audience_private")).font(.caption)
                            Button(String(localized: "voice.listen")) { store.play(value) }.frame(minHeight: 44).disabled(store.muted || !store.voiceEnabled)
                        }
                    }
                    ForEach(store.sent) { value in
                        Text(String(format: String(localized: "voice.receipt"), value.recipients.count, value.recipients.filter { $0.deliveredAt != nil }.count, value.recipients.filter { $0.playedAt != nil }.count)).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding()
            }
            .navigationTitle(String(localized: "voice.title"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "voice.done")) { dismiss() } } }
            .overlay(alignment: .bottom) {
                if let feedback = store.feedback { Text(feedback).font(.subheadline).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control)).padding() }
            }
            .task(id: store.feedback) { guard store.feedback != nil else { return }; do { try await Task.sleep(for: .seconds(3)) } catch { return }; store.feedback = nil }
            .onDisappear { store.cancelRecording() }
        }
    }
}

private struct LiveVoiceRecordButton: View {
    @ObservedObject var store: LiveVoiceMessageStore
    @State private var dragging = false
    @State private var cancelled = false
    var body: some View {
        VStack(alignment: .leading) {
            Text(String(localized: store.isRecording ? "voice.release" : "voice.hold"))
                .padding(.horizontal, 14).frame(minHeight: 48)
                .background(.quaternary, in: Capsule())
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    if !dragging { dragging = true; cancelled = false; store.beginRecording() }
                    if abs(value.translation.width) > 70 || abs(value.translation.height) > 70 { cancelled = true; store.cancelRecording() }
                }.onEnded { _ in dragging = false; store.finishRecording(send: !cancelled) })
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if store.isRecording { store.finishRecording(send: true) } else { store.beginRecording() } }
            // An explicit start/send alternative works with VoiceOver and switch control.
            HStack {
                Button(String(localized: store.isRecording ? "voice.send" : "voice.record")) { if store.isRecording { store.finishRecording(send: true) } else { store.beginRecording() } }.frame(minHeight: 44)
                if store.isRecording { Button(String(localized: "voice.cancel")) { store.cancelRecording() }.frame(minHeight: 44) }
            }
        }
        .disabled(store.isSending || !store.voiceEnabled)
    }
}
