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
    private let args = ProcessInfo.processInfo.arguments
    private var item: InlineVoiceItem { .init(id: "fixture", roomID: "fixture", contextID: "fixture", kind: "cheer", senderID: "fixture", name: "Rina", avatarURL: nil, audience: "private", createdAt: Date(), expiresAt: Date().addingTimeInterval(120), audio: Data(), durationMs: 1000, original: true) }
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            ScrollView {
                InlineVoiceCard(item: item, recording: args.contains("-InlineVoiceRecording"), pending: args.contains("-InlineVoicePermission"), sending: args.contains("-InlineVoiceSending"), heartEnabled: true, begin: {}, send: {}, cancel: {}, heart: {}, dismiss: {})
                    .frame(maxWidth: args.contains("-InlineVoiceNarrow") ? 320 : .infinity)
                    .padding(.horizontal, 16).padding(.top, 64)
            }
        }
        .dynamicTypeSize(args.contains("-InlineVoiceLargeText") ? .accessibility5 : .large)
        .preferredColorScheme(args.contains("-InlineVoiceDark") ? .dark : .light)
        .environment(\.outboundTheme, args.contains("-InlineVoiceDark") ? .indigo : .victoryGold)
    }
}
#endif
