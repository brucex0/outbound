import Foundation

/// Event domain operations shared by the QR lobby and live transport coordinator.
/// Membership and event creation do not enable location or start a recording.
@MainActor
struct ActivityEventRoomService {
    let api: APIClient

    func ensureAdhoc(intent: SessionIntent?) async throws -> ActivityEventDetailDTO {
        try await api.ensureAdhocActivityEvent(.init(
            title: "Run together", // Canonical event data; independent of the personal workout and UI locale.
            activityType: intent?.resolvedActivityType.rawValue ?? "running"
        ))
    }

    func invitation(eventID: String) async throws -> URL {
        let invitation = try await api.createTogetherInvitation(runID: eventID)
        return PlainstrideLinks.activityEventInvitation(token: invitation.token)
    }

    func eventForMapOptIn(eventID: String) async throws -> ActivityEventDetailDTO {
        var event = try await api.fetchActivityEvent(id: eventID)
        if event.kind == "adhoc", !event.currentUserGoing {
            _ = try await api.joinActivityEvent(id: eventID, attendanceMode: event.currentUserAttendanceMode ?? "in_person")
            event = try await api.fetchActivityEvent(id: eventID)
        }
        return event
    }

    func accept(invite: String) async throws -> ActivityEventDetailDTO {
        let token: String
        if let url = URL(string: invite), let value = PlainstrideLinks.activityEventToken(from: url) {
            token = value
        } else {
            token = invite
        }
        let accepted = try await api.acceptActivityEventInvitation(token: token)
        guard let id = accepted.activityEventId else { throw URLError(.badServerResponse) }
        return try await api.fetchActivityEvent(id: id)
    }
}

struct OpenRoomInvitationResponse: Decodable {
    struct Room: Decodable {
        let activityEventId: String
        let invitationURL: URL?
    }
    let room: Room?
}
