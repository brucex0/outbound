import SwiftUI

/// Keeps high-frequency location publications inside the participant UI subtree.
struct LiveGroupParticipantContent<Content: View>: View {
    @ObservedObject var state: LiveGroupParticipantState
    @ViewBuilder let content: ([LiveGroupParticipant]) -> Content
    var body: some View { content(state.participants) }
}

/// Coach location snapshots refresh their map subtree, without observing the page.
struct GroupCoachLocationContent<Content: View>: View {
    @ObservedObject var store: GroupCoachStore
    @ViewBuilder let content: (GroupCoachStore) -> Content
    var body: some View { content(store) }
}
