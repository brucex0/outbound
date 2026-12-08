import SwiftUI

/// Roster titles and permissions, rather than periodic room refreshes or callbacks,
/// own the native menu snapshot. Dispatch always resolves the latest room/person.
struct LiveVoiceRosterMenu<Label: View>: View {
    let rooms: [LiveVoiceRoomDTO]
    let busy: Bool
    let select: (LiveVoicePersonDTO, LiveVoiceRoomDTO) -> Void
    let broadcast: (LiveVoiceRoomDTO) -> Void
    let setLeader: (LiveVoicePersonDTO) -> Void
    @ViewBuilder let label: () -> Label

    private var sortedRooms: [LiveVoiceRoomDTO] { rooms.sorted { $0.kind < $1.kind } }
    private func actionID(_ action: String, room: LiveVoiceRoomDTO, personID: String = "") -> String {
        "\(action):\(room.id):\(personID)"
    }
    private var items: [StableLaunchMenuItem] {
        sortedRooms.flatMap { room in
            var items = room.participants.map { person in
                StableLaunchMenuItem(id: actionID("private", room: room, personID: person.id), title: person.displayName)
            }
            if room.canBroadcast {
                items.append(.init(id: actionID("broadcast", room: room), title: String(localized: "voice.audience_all")))
            }
            if room.kind == "group", room.isHost, !room.participants.isEmpty {
                items.append(.init(id: actionID("leaders", room: room), title: String(localized: "voice.leaders"), children: room.participants.map { person in
                    .init(id: actionID("leader", room: room, personID: person.id), title: person.displayName + (person.isLeader == true ? " ✓" : ""))
                }))
            }
            return items
        }
    }
    var body: some View {
        StableActionMenu(accessibilityLabel: String(localized: "voice.choose_runner"), items: items, onAction: perform) { label() }
            .disabled(busy)
    }
    private func perform(_ id: String) {
        guard !busy else { return }
        for room in sortedRooms {
            if room.canBroadcast, id == actionID("broadcast", room: room) { broadcast(room); return }
            for person in room.participants {
                if id == actionID("private", room: room, personID: person.id) { select(person, room); return }
                if room.kind == "group", room.isHost, id == actionID("leader", room: room, personID: person.id) { setLeader(person); return }
            }
        }
    }
}
