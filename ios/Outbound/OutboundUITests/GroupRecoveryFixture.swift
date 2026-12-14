import Foundation
import Network
import XCTest

/// A loopback-only API owned by the test. It survives app restarts without an
/// externally launched Python process, a fixed port, or production credentials.
final class GroupRecoveryFixture: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "GroupRecoveryFixture")
    private let lock = NSLock()
    private let includesRoute: Bool
    private let adhocLobby: Bool
    private let rosterPreview: [String]?
    private let startsAsInvitee: Bool
    private var omitsLocationAuthorization = false
    private var roomClosed = false
    private var existingInvitation: Bool
    private var failsInvitationLookup = false
    private var acceptedReview = false
    private var failsCreation = false
    private var failsRoute: Bool
    private var routeDelay: Double
    private var paths: [String] = []

    init(includesRoute: Bool = false, failsRoute: Bool = false, routeDelay: Double = 0, adhocLobby: Bool = false, existingInvitation: Bool = false, rosterPreview: [String]? = nil, startsAsInvitee: Bool = false) throws {
        self.startsAsInvitee = startsAsInvitee
        self.rosterPreview = rosterPreview
        self.adhocLobby = adhocLobby
        self.existingInvitation = existingInvitation
        self.includesRoute = includesRoute; self.failsRoute = failsRoute; self.routeDelay = routeDelay
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(IPv4Address("127.0.0.1")!), port: .any)
        listener = try NWListener(using: parameters)
    }

    func setMissingLocationAuthorization(_ missing: Bool) { lock.lock(); defer { lock.unlock() }; omitsLocationAuthorization = missing }

    func setInvitationLookupFailure(_ fails: Bool) { lock.lock(); defer { lock.unlock() }; failsInvitationLookup = fails }

    func setRoomClosed(_ closed: Bool) { lock.lock(); defer { lock.unlock() }; roomClosed = closed }

    func setCreationFailure(_ fails: Bool) { lock.lock(); defer { lock.unlock() }; failsCreation = fails }

    func setRouteFailure(_ fails: Bool) { lock.lock(); defer { lock.unlock() }; failsRoute = fails }
    func setRouteDelay(_ delay: Double) { lock.lock(); defer { lock.unlock() }; routeDelay = delay }

    func start() throws -> String {
        let ready = XCTestExpectation(description: "Loopback fixture is ready")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
            if case .failed = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue)
            self.receive(connection, buffered: Data())
        }
        listener.start(queue: queue)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed, let port = listener.port else {
            throw FixtureError.failedToStart
        }
        return "http://127.0.0.1:\(port.rawValue)"
    }

    func stop() { listener.cancel() }

    func requestCount(_ path: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return paths.filter { $0 == path }.count
    }

    private func receive(_ connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { connection.cancel(); return }
            var bytes = buffered
            if let data { bytes.append(data) }
            guard let headers = String(data: bytes, encoding: .utf8), headers.contains("\r\n\r\n") else {
                if complete || error != nil { connection.cancel() }
                else { self.receive(connection, buffered: bytes) }
                return
            }
            let request = headers.components(separatedBy: "\r\n")[0].split(separator: " ")
            guard request.count >= 2 else { connection.cancel(); return }
            let path = String(request[1]).components(separatedBy: "?")[0]
            self.lock.lock()
            self.paths.append("\(request[0]) \(path)")
            self.lock.unlock()
            let payload: [String: Any]
            let status: Int
            if path == "/social/activity-events/open-room" {
                self.lock.lock(); let fail = self.failsInvitationLookup; let hasInvite = self.existingInvitation; let closed = self.roomClosed; self.lock.unlock()
                var room: [String: Any] = ["activityEventId": "ui-recovery-event", "invitationURL": NSNull()]
                if hasInvite { room["invitationURL"] = "https://plainstride.ai/invite/activity/ui-local-lobby" }
                self.lock.lock(); let invited = self.startsAsInvitee && !self.acceptedReview; self.lock.unlock()
                payload = fail ? ["error": "synthetic_invitation_lookup_failure"] : (closed || !self.adhocLobby || invited) ? ["room": NSNull()] : ["room": room]
                status = fail ? 503 : 200
            } else if path == "/social/invitations/token/ui-review-token" {
                payload = ["kind": "adhoc", "review": self.invitationReview()]; status = 200
            } else if ["/social/invitations/token/ui-planned-token", "/social/invitations/token/ui-second-token", "/social/invitations/token/ui-missing-token"].contains(path) {
                payload = ["kind": "scheduled", "review": self.invitationReview()]; status = 200
            } else if path == "/social/invitations/token/ui-review-token/accept" {
                self.lock.lock(); self.acceptedReview = true; self.lock.unlock()
                payload = ["ok": true, "activityEventId": "ui-recovery-event"]; status = 200
            } else if path == "/social/invitations/token/ui-planned-token/accept" {
                self.lock.lock(); self.acceptedReview = true; self.lock.unlock()
                payload = ["ok": true, "activityEventId": "ui-recovery-event"]; status = 200
            } else if path == "/social/invitations/token/ui-second-token/accept" {
                payload = ["ok": true, "activityEventId": "ui-second-event"]; status = 200
            } else if path == "/social/invitations/token/ui-missing-token/accept" {
                payload = ["ok": true, "activityEventId": "ui-missing-event"]; status = 200
            } else if path == "/social/activity-events/ui-second-event" {
                var event = self.event()
                event["id"] = "ui-second-event"
                event["title"] = "Second planned invitation"
                payload = event; status = 200
            } else if self.adhocLobby && path == "/social/activity-events/adhoc" {
                self.lock.lock(); let fail = self.failsCreation; self.lock.unlock()
                self.lock.lock(); if !fail { self.roomClosed = false }; self.lock.unlock()
                payload = fail ? ["error": "synthetic_creation_failure"] : self.event(); status = fail ? 503 : 200
            } else if self.adhocLobby && path == "/social/activity-events/ui-recovery-event/close" {
                self.lock.lock(); self.roomClosed = true; self.lock.unlock()
                payload = ["ok": true]; status = 200
            } else if self.adhocLobby && path == "/social/activity-events/ui-recovery-event/invitations" {
                self.lock.lock(); self.existingInvitation = true; self.lock.unlock()
                payload = ["id": "ui-lobby-invite", "token": "ui-local-lobby", "status": "pending"]; status = 200
            } else if request[0] == "DELETE" && path == "/social/activity-events/ui-recovery-event/rsvp" {
                self.lock.lock(); self.acceptedReview = false; self.lock.unlock()
                payload = ["ok": true]; status = 200
            } else if path == "/social/activity-events/ui-recovery-event" {
                self.lock.lock(); let fail = self.failsRoute; self.lock.unlock()
                var event = self.event()
                if self.includesRoute { event["route"] = Self.route }
                payload = fail ? ["error": "synthetic_route_failure"] : event; status = fail ? 503 : 200
            } else if path.hasPrefix("/live/group-runs/") {
                var group = Self.group()
                self.lock.lock(); let missingAuthorization = self.omitsLocationAuthorization; self.lock.unlock()
                if missingAuthorization { group.removeValue(forKey: "locationAuthorizationVersion") }
                if self.adhocLobby {
                    group["activityEventKind"] = "adhoc"
                    group["capabilities"] = ["canInvite": true, "canClose": true, "mapJoin": true, "directInvite": true]
                }
                payload = group; status = 200
            } else {
                payload = ["error": "synthetic_fixture_unavailable"]; status = 404
            }
            let body = try! JSONSerialization.data(withJSONObject: payload)
            var response = Data("HTTP/1.1 \(status) \(status == 200 ? "OK" : "Not Found")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
            response.append(body)
            self.lock.lock(); let delay = path == "/social/activity-events/ui-recovery-event" ? self.routeDelay : 0; self.lock.unlock()
            self.queue.asyncAfter(deadline: .now() + delay) {
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private func invitationReview() -> [String: Any] {
        var review: [String: Any] = ["eventId": "ui-recovery-event", "title": adhocLobby ? "Waterfront easy 5K" : "Recovery group run",
         "activityType": "running", "startsAt": Self.timestamp(-60), "endsAt": Self.timestamp(3600),
         "expiresAt": Self.timestamp(3600), "groupName": "Saturday runners", "inviter": Self.people[3],
         "organizer": Self.people[0], "participantCount": 7, "meetupName": "Waterfront park entrance",
         "note": "An easy conversational run along the water.",
         "options": [["label": "Easy 5K", "distanceMeters": 5000, "paceMinSeconds": 360, "paceMaxSeconds": 420]]]
        if let rosterPreview { review["rosterPreview"] = rosterPreview }
        if startsAsInvitee && rosterPreview == nil {
            // Forwardable ad hoc links carry no private meetup or organizer note.
            review.removeValue(forKey: "note")
            review.removeValue(forKey: "meetupName")
            if adhocLobby { review.removeValue(forKey: "groupName") }
        }
        return review
    }

    private func event() -> [String: Any] {
        var event = Self.event()
        lock.lock(); let closed = roomClosed; let guest = acceptedReview; lock.unlock()
        if closed { event["closedAt"] = Self.timestamp(); event["status"] = "completed" }
        if adhocLobby {
            event["kind"] = "adhoc"
            event["title"] = "Waterfront easy 5K"
            event["createdForAdhocRequest"] = true
            event["capabilities"] = ["canInvite": !guest, "canClose": !guest, "mapJoin": true, "directInvite": true]
        }
        return event
    }

    private static let names = ["Fixture Runner", "Alice Chen", "Alice Lee", "Maya Rivera", "Jordan Park", "Alex Li", "Rina Test"]
    private static var people: [[String: Any]] {
        names.enumerated().map { ["id": "person-\($0.offset + 1)", "displayName": $0.element, "avatarUrl": NSNull()] }
    }
    private static func timestamp(_ offset: Double = 0) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(offset))
    }
    private static func group() -> [String: Any] {
        ["id": "ui-recovery-live", "activityEventId": "ui-recovery-event", "status": "active",
         "title": "Recovery group run", "sport": "run", "creatorUserId": "person-1", "currentUserId": "person-1",
         "startedAt": timestamp(-60), "expiresAt": timestamp(3_600), "endedAt": NSNull(), "activityEventKind": "scheduled", "locationAuthorizationVersion": 1,
            "capabilities": ["canInvite": true, "canClose": true, "mapJoin": true, "directInvite": false],
         "inviteToken": NSNull(), "inviteURL": NSNull(),
         "participants": people.enumerated().map { index, person -> [String: Any] in
             ["id": "member-\(index + 1)", "userId": person["id"]!, "displayName": person["displayName"]!,
              "status": "active", "joinedAt": timestamp(-60), "leftAt": NSNull(), "lastLocationAt": timestamp(),
              "lastLocation": ["latitude": 47.67 + Double(index) * 0.001, "longitude": -122.12],
              "lastActivitySnapshot": ["elapsedSeconds": 60, "distanceM": 100]]
         }]
    }
    private static func event() -> [String: Any] {
        ["id": "ui-recovery-event", "title": "Recovery group run", "activityType": "running",
         "startsAt": timestamp(-60), "endsAt": timestamp(3_600), "locationName": NSNull(), "paceNote": NSNull(),
         "group": NSNull(), "creator": people[0], "groups": [], "attendeeCount": people.count,
         "currentUserGoing": true, "compatibility": NSNull(), "status": "active", "canParticipate": true,
         "participants": people.map { ["person": $0, "status": "going", "outcome": NSNull(), "startedAt": timestamp(-30)] }]
    }
    private static let route: [String: Any] = ["id": "fixture-group-route", "name": "Group fixture route", "source": "imported", "activityType": "running", "direction": "reverse", "preservesWorkoutContext": true,
        "points": [["latitude": 47.6, "longitude": -122.3], ["latitude": 47.61, "longitude": -122.31]]]
    private enum FixtureError: Error { case failedToStart }
}
