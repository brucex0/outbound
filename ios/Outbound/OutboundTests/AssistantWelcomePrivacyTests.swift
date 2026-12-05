import Foundation
import Testing
@testable import Outbound

@MainActor
struct AssistantWelcomePrivacyTests {
    @Test func legacyWelcomeIsReplacedAndOmittedFromModelHistory() throws {
        let welcome = AssistantMessage(author: .assistant, text: "旧的欢迎消息，包含 42 公里", capability: .discover)
        let user = AssistantMessage(author: .user, text: "Help me find Settings")
        let reply = AssistantMessage(author: .assistant, text: "Open Me, then Settings.", capability: .navigate)
        let stored = try JSONEncoder().encode([welcome, user, reply])
        let suite = "assistant-welcome-fixture-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(stored, forKey: "assistant_store_messages_v1")

        let store = AssistantStore(defaults: defaults)
        let replacement = try #require(store.messages.first)
        #expect(replacement.id == welcome.id)
        #expect(replacement.createdAt == welcome.createdAt)
        #expect(replacement.isWelcome == true)
        #expect(!replacement.text.contains("42"))
        #expect(AssistantStore.modelMessages(store.messages) == [user, reply])
        #expect(AssistantStore(defaults: defaults).messages == store.messages)
    }

    @Test func startingFromAUserMessagePreservesTheConversation() {
        let user = AssistantMessage(author: .user, text: "How do I get started?")
        let reply = AssistantMessage(author: .assistant, text: "Start on Me.", capability: .discover)
        #expect(AssistantStore.refreshWelcome(in: [user, reply]) == [user, reply])
    }
}
