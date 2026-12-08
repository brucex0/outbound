#if DEBUG
import SwiftUI

/// Simulator-only presentation fixture. Uses the production card; never creates a store or sends requests.
struct DebugInlineVoiceFixture: View {
    static var isEnabled: Bool {
        #if targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("-OutboundDebugInlineVoice")
        #else
        false
        #endif
    }
    @State private var rosterRefresh = 0
    @State private var rosterResult = ""
    @State private var rosterLeader = false
    private let args = ProcessInfo.processInfo.arguments
    private var item: InlineVoiceItem { .init(id: "fixture", roomID: "fixture", contextID: "fixture", kind: "cheer", senderID: "fixture", name: "Rina", avatarURL: nil, audience: "private", createdAt: Date(), expiresAt: Date().addingTimeInterval(120), audio: Data(), durationMs: 1000, original: true) }
    private var rosterRoom: LiveVoiceRoomDTO {
        .init(id: "fixture-roster", kind: "group", expiresAt: Date().addingTimeInterval(3600), isHost: true, canBroadcast: true,
              participants: [.init(id: "rina", displayName: "Rina He", isLeader: rosterLeader, avatarUrl: nil)])
    }
    private var rosterFixture: some View {
        VStack {
            LiveVoiceRosterMenu(rooms: [rosterRoom], busy: false,
                select: { person, _ in rosterResult = "private:" + person.id },
                broadcast: { _ in rosterResult = "broadcast" },
                setLeader: { _ in rosterLeader.toggle(); rosterResult = "leader" }) {
                    Image(systemName: "person.2.wave.2").outboundTapTarget().background(.regularMaterial, in: Capsule())
                }
            Text("\(rosterRefresh)").accessibilityIdentifier("fixture.roster.refresh")
            Text(rosterResult).accessibilityIdentifier("fixture.roster.result")
        }
        .padding(.top, 64)
        .task {
            // Rebuild the production roster with a new expiry/callback every second,
            // matching live polling without network, location or microphone access.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                rosterRefresh += 1
            }
        }
    }

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            ScrollView {
                if args.contains("-InlineVoiceRoster") {
                    rosterFixture
                } else {
                    InlineVoiceCard(item: item, recording: args.contains("-InlineVoiceRecording"), pending: args.contains("-InlineVoicePermission"), sending: args.contains("-InlineVoiceSending"), heartEnabled: true, begin: {}, send: {}, cancel: {}, heart: {}, dismiss: {})
                    .frame(maxWidth: args.contains("-InlineVoiceNarrow") ? 320 : .infinity)
                    .padding(.horizontal, 16).padding(.top, 64)
                }
            }
        }
        .dynamicTypeSize(args.contains("-InlineVoiceLargeText") ? .accessibility5 : .large)
        .preferredColorScheme(args.contains("-InlineVoiceDark") ? .dark : .light)
        .environment(\.outboundTheme, args.contains("-InlineVoiceDark") ? .indigo : .victoryGold)
    }
}
#endif
