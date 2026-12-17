import Foundation
import Network
import XCTest

/// Stateful, loopback-only HTTP fixture. App stores and mutation handlers use
/// the normal network path; only authentication and unrelated setup are seeded.
final class GroupImprovementsFixture: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "GroupImprovementsFixture")
    private let lock = NSLock()
    private let viewer: String
    private let emptyGroups: Bool
    private var privateGroupCreated = false
    private var requests: [(String, [String: Any])] = []
    private var holdsHomeResponses = false
    private var holdsIdentityResponses = false
    private var heldIdentityResponses: [(NWConnection, Data)] = []
    private var homeHasUpcomingActivity = false
    private var heldHomeResponses: [(NWConnection, Data)] = []
    private var approvalRequired = true
    private var joinPolicy = "open"
    private var reviewIDs = ["approve-request", "deny-request"]
    private var invitationStatus = "pending"
    private var groupSetup: [String: Any]?
    private var communityRequestPending = false
    private var eventBody: [String: Any]?
    private var rejectFirstActivity = true
    private let hasEditablePost: Bool
    private var hidesPostRouteEndpoints = true
    private var rejectsFirstMapVisibilityUpdate = true
    private let recurringDates: Bool
    private var cancelledDates: Set<String> = []
    private let standaloneActivity: Bool
    private let rescheduleOnUpdate: Bool
    let rescheduledStart = Date().addingTimeInterval(-600)

    init(viewer: String = "owner", attachedRoute: Bool = false, rescheduleOnUpdate: Bool = false, standaloneActivity: Bool = false, startsToday: Bool = false, scheduledStart: Date? = nil, hasEditablePost: Bool = false, recurringDates: Bool = false, emptyGroups: Bool = false) throws {
        self.emptyGroups = emptyGroups
        self.recurringDates = recurringDates
        self.hasEditablePost = hasEditablePost
        self.standaloneActivity = standaloneActivity
        if standaloneActivity { homeHasUpcomingActivity = true }
        self.rescheduleOnUpdate = rescheduleOnUpdate
        if attachedRoute { eventBody = ["title": "Fixture routed run", "route": Self.route, "latitude": 47.61, "longitude": -122.31, "locationName": "Fixture meetup"] }
        if startsToday {
            eventBody = (eventBody ?? [:]).merging(["startsAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(-600))]) { _, new in new }
        }
        if let scheduledStart {
            eventBody = (eventBody ?? [:]).merging(["startsAt": ISO8601DateFormatter().string(from: scheduledStart)]) { _, new in new }
        }
        self.viewer = viewer
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(IPv4Address("127.0.0.1")!), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() throws -> String {
        let ready = XCTestExpectation(description: "Group fixture ready")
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
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed, let port = listener.port else { throw FixtureError.unavailable }
        return "http://127.0.0.1:\(port.rawValue)"
    }

    func stop() {
        releaseHomeResponses()
        releaseIdentityResponses()
        listener.cancel()
    }

    /// Hold a real refresh until the test has opened the native toolbar menu.
    func holdHomeRefreshWithUpcomingActivity() {
        lock.lock(); defer { lock.unlock() }
        holdsHomeResponses = true
        homeHasUpcomingActivity = true
    }

    var heldHomeResponseCount: Int {
        lock.lock(); defer { lock.unlock() }
        return heldHomeResponses.count
    }

    func releaseHomeResponses() {
        lock.lock()
        holdsHomeResponses = false
        let responses = heldHomeResponses
        heldHomeResponses = []
        lock.unlock()
        for (connection, response) in responses {
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    func holdIdentityResponses() {
        lock.lock(); defer { lock.unlock() }
        holdsIdentityResponses = true
    }

    func releaseIdentityResponses() {
        lock.lock()
        holdsIdentityResponses = false
        let responses = heldIdentityResponses
        heldIdentityResponses = []
        lock.unlock()
        for (connection, response) in responses {
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    func bodies(_ path: String) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { $0.0 == path }.map(\.1)
    }

    private func receive(_ connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] bytes, _, complete, error in
            guard let self else { connection.cancel(); return }
            var data = buffered
            if let bytes { data.append(bytes) }
            guard let boundary = data.range(of: Data("\r\n\r\n".utf8)),
                  let headers = String(data: data[..<boundary.lowerBound], encoding: .utf8) else {
                if complete || error != nil { connection.cancel() } else { self.receive(connection, buffered: data) }
                return
            }
            let contentLength = headers.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("content-length:") }).flatMap { Int($0.split(separator: ":", maxSplits: 1).last!.trimmingCharacters(in: .whitespaces)) } ?? 0
            guard data.count >= boundary.upperBound + contentLength else {
                if complete || error != nil { connection.cancel() } else { self.receive(connection, buffered: data) }
                return
            }
            let firstLine = headers.components(separatedBy: "\r\n")[0].split(separator: " ")
            guard firstLine.count >= 2 else { connection.cancel(); return }
            let target = String(firstLine[1])
            let path = target.components(separatedBy: "?")[0]
            let method = String(firstLine[0])
            let bodyData = data[boundary.upperBound..<(boundary.upperBound + contentLength)]
            let body = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] ?? [:]
            self.lock.lock()
            self.requests.append(("\(method) \(target)", body))
            let (status, payload) = self.respond(method: method, path: path, target: target, body: body)
            let json = try! JSONSerialization.data(withJSONObject: payload)
            var response = Data("HTTP/1.1 \(status) \(status < 400 ? "OK" : "Rejected")\r\nContent-Type: application/json\r\nContent-Length: \(json.count)\r\nConnection: close\r\n\r\n".utf8)
            response.append(json)
            let holdsResponse = self.holdsHomeResponses && ["/social/home", "/social/together"].contains(path)
            let holdsIdentity = self.holdsIdentityResponses && path == "/auth/me"
            if holdsResponse { self.heldHomeResponses.append((connection, response)) }
            if holdsIdentity { self.heldIdentityResponses.append((connection, response)) }
            self.lock.unlock()
            if !holdsResponse && !holdsIdentity {
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private func respond(method: String, path: String, target: String, body: [String: Any]) -> (Int, [String: Any]) {
        if method == "GET", path == "/invite/community/fixture-community-share/preview" {
            return (200, ["groupId": "ui-test-group", "name": "Fixture Run Club", "joinPolicy": "request",
                          "membershipStatus": communityRequestPending ? "pending" as Any : NSNull(),
                          "nextEvent": ["title": "Saturday Long Run", "activityType": "running", "startsAt": timestamp(86_400), "durationMinutes": 60]])
        }
        if method == "POST", path == "/invite/community/fixture-community-share/join" {
            communityRequestPending = true
            return (201, ["status": "pending"])
        }
        if path == "/auth/me" {
            return (200, ["id": "ui-test-user", "username": "fixture-athlete", "displayName": "Fixture Athlete"])
        }
        if path == "/personalization/profile/training" {
            return (200, ["primaryMotivation": "generalFitness", "preferredRunGoalType": "time"])
        }
        if path == "/social/groups/invitations/inbox" {
            return (200, ["invitations": viewer == "invitee" && ["pending", "awaiting_approval"].contains(invitationStatus) ? [invitation()] : []])
        }
        if path == "/social/groups/invitations/fixture-invitation/accept" {
            invitationStatus = "awaiting_approval"
            return (200, group())
        }
        if path == "/social/groups/invitations/fixture-invitation/decline" {
            invitationStatus = "declined"
            return (200, ["status": "declined"])
        }
        if method == "POST", path == "/social/groups" {
            privateGroupCreated = true
            groupSetup = body
            return (201, group())
        }
        if path == "/social/groups" {
            let discovered = target.contains("scope=discover")
            return (200, ["groups": viewer == "invitee" || discovered || (emptyGroups && !privateGroupCreated) ? [] : [group()], "policy": ["memberLimit": 500], "nextCursor": NSNull()])
        }
        if method == "POST", path == "/social/groups/setup" {
            if !requests.dropLast().contains(where: { $0.0 == "POST /social/groups/setup" }) {
                return (503, ["error": "synthetic_setup_retry"])
            }
            groupSetup = body
            joinPolicy = body["joinPolicy"] as? String ?? "open"
            approvalRequired = joinPolicy == "request"
            return (201, group())
        }
        if path == "/social/groups/ui-test-group" {
            if method == "PATCH" {
                approvalRequired = body["memberInviteApprovalRequired"] as? Bool ?? approvalRequired
                joinPolicy = body["joinPolicy"] as? String ?? joinPolicy
            }
            return (200, group())
        }
        if path.hasPrefix("/social/groups/ui-test-group/join-requests/") {
            let parts = path.split(separator: "/")
            reviewIDs.removeAll { $0 == String(parts[parts.count - 2]) }
            return (200, ["group": group(), "status": parts.last == "approve" ? "approved" : "denied"])
        }
        if method == "POST", path == "/social/groups/ui-test-group/invite-links" {
            return (201, [
                "id": "fixture-qr-invite",
                "url": "https://plainstride.ai/invite/group/fixture-qr-token"
            ])
        }
        if method == "POST", path == "/social/groups/ui-test-group/share-links", let groupSetup {
            return (201, [
                "url": "https://plainstride.ai/invite/community/fixture-community-share",
                "preview": ["groupId": "ui-test-group", "name": groupSetup["name"] ?? "Fixture Run Club",
                            "joinPolicy": joinPolicy],
            ])
        }
        if path == "/social/groups/ui-test-group/invitations" {
            return (201, ["group": group(), "invitations": [["id": "sent-invite", "recipientUserId": "fixture-target", "status": "sent"]]])
        }
        if path == "/social/activity-events", method == "POST" {
            if rejectFirstActivity { rejectFirstActivity = false; return (422, ["error": "synthetic_retryable_failure"]) }
            eventBody = body
            return (201, event())
        }
        if recurringDates, let id = path.split(separator: "/").dropFirst(2).first.map(String.init),
           id.hasPrefix("fixture-date-") {
            if path.hasSuffix("/cancel") { cancelledDates.insert(id) }
            return (200, recurringEvent(id))
        }
        if path == "/social/activity-events/fixture-event" {
            if method == "PATCH" {
                eventBody = (eventBody ?? [:]).merging(body) { _, new in new }
                if rescheduleOnUpdate {
                    eventBody?["startsAt"] = ISO8601DateFormatter().string(from: rescheduledStart)
                    eventBody?["locationName"] = NSNull()
                    eventBody?["latitude"] = NSNull()
                    eventBody?["longitude"] = NSNull()
                }
            }
            return (200, event())
        }
        if path == "/social/activity-events/fixture-event/cancel" { return (200, event(cancelled: true)) }
        if path == "/routes/find" { return (200, ["routes": []]) }
        if path == "/routes/capabilities" { return (200, ["hybridEnabled": false, "mapFirstRouteFinderEnabled": false]) }
        if path == "/routes" || path == "/routes/mine" || path == "/routes/nearby" { return (200, ["routes": []]) }
        if path == "/social/posts/fixture-privacy-post/map-visibility", method == "PATCH",
           hasEditablePost, let hideEndpoints = body["hideRouteEndpoints"] as? Bool {
            if rejectsFirstMapVisibilityUpdate {
                rejectsFirstMapVisibilityUpdate = false
                return (503, ["error": "synthetic_retry"])
            }
            hidesPostRouteEndpoints = hideEndpoints
            return (200, editablePost())
        }
        if path == "/social/home" || path == "/social/together" {
            return (200, ["upcomingRuns": homeHasUpcomingActivity ? [event()] : [], "pastEvents": [], "groups": [], "posts": hasEditablePost ? [editablePost()] : [], "nextFeedCursor": NSNull()])
        }
        if path == "/social/connections" {
            return (200, ["connections": [["id": "fixture-connection", "person": person("fixture-target", "Fixture Connection"), "status": "accepted", "direction": "outgoing"]], "nextCursor": NSNull()])
        }
        if path == "/social/notifications" { return (200, ["notifications": []]) }
        if path == "/social/blocks" { return (200, ["blocks": []]) }
        if path == "/recognition" { return (200, ["awards": []]) }
        return (404, ["error": "synthetic_fixture_unavailable"])
    }

    private func editablePost() -> [String: Any] {
        let now = ISO8601DateFormatter().string(from: Date())
        return [
            "id": "fixture-privacy-post", "createdAt": now, "isCurrentUser": true,
            "user": person("ui-test-user", "Fixture Athlete"), "hideRouteEndpoints": hidesPostRouteEndpoints,
            "reactionCount": 0, "currentUserCheered": false, "commentCount": 0, "comments": [],
            "activity": ["id": "fixture-privacy-activity", "type": "running", "title": "Fixture privacy run",
                         "startedAt": now, "durationSecs": 360, "distanceM": 700],
        ]
    }

    private func person(_ id: String, _ name: String) -> [String: Any] {
        ["id": id, "username": id, "displayName": name, "avatarUrl": NSNull()]
    }

    private func timestamp(_ offset: Double = 0) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(offset))
    }

    private func invitation() -> [String: Any] {
        ["id": "fixture-invitation", "groupId": "ui-test-group", "group": ["id": "ui-test-group", "name": "Golden Gate Community"], "sender": person("fixture-member", "Fixture Inviter"), "status": invitationStatus, "approvalRequired": true, "createdAt": timestamp(-60), "expiresAt": timestamp(86_400)]
    }

    private func group() -> [String: Any] {
        var payload: [String: Any] = [
            "id": "ui-test-group", "name": "Golden Gate Community", "lifecycle": "active",
            "owner": person("fixture-owner", "Fixture Owner"), "trustPolicy": "community", "groupType": "community",
            "visibility": "public", "joinPolicy": joinPolicy, "memberInviteApprovalRequired": approvalRequired,
            "memberCount": 2, "memberLimit": 500, "timeZone": "America/Los_Angeles", "resetWeekday": 1,
            "loadedDetailPayload": true, "canInvite": viewer != "invitee",
            "capabilities": ["weeklyTheme": false, "workoutContributions": false, "presetCheers": false, "notices": false, "scheduledActivities": true],
        ]
        if let groupSetup {
            payload["name"] = groupSetup["name"]
            payload["description"] = groupSetup["description"]
            payload["city"] = groupSetup["city"]
            payload["visibility"] = groupSetup["visibility"]
            payload["activityInterests"] = groupSetup["activityInterests"]
        }
        if privateGroupCreated {
            payload["name"] = (groupSetup?["name"] as? String) ?? "Family movers"
            payload["trustPolicy"] = "trusted_private"
            payload["groupType"] = "private"
            payload["visibility"] = "private"
            payload["joinPolicy"] = "invite_only"
        }
        if viewer == "invitee" {
            payload["invitationPreview"] = true
            payload["pendingInvitation"] = invitation()
            return payload
        }
        payload["role"] = viewer
        payload["membershipRole"] = viewer
        payload["members"] = [["id": "fixture-membership", "user": person("fixture-owner", "Fixture Owner"), "role": "owner", "isCurrentUser": viewer == "owner", "contributedCount": 0]]
        payload["pendingRequestCount"] = viewer == "owner" ? reviewIDs.count : 0
        payload["joinRequests"] = viewer == "owner" ? reviewIDs.map { ["id": $0, "requester": person($0, "Applicant \($0)"), "inviter": person("fixture-member", "Fixture Inviter"), "createdAt": timestamp(-30)] } : []
        if eventBody != nil { payload["upcomingActivities"] = [event()] }
        if recurringDates {
            payload["upcomingActivities"] = ["fixture-date-next", "fixture-date-oneoff", "fixture-date-later", "fixture-date-last"]
                .filter { !cancelledDates.contains($0) }.map { recurringEvent($0) }
        }
        return payload
    }

    private func recurringEvent(_ id: String) -> [String: Any] {
        let index = ["fixture-date-next": 1, "fixture-date-oneoff": 2, "fixture-date-later": 8, "fixture-date-last": 15][id] ?? 1
        var payload = event(cancelled: cancelledDates.contains(id))
        payload["id"] = id
        payload["title"] = id == "fixture-date-oneoff" ? "One-off fixture walk" : "Weekly fixture run"
        payload["startsAt"] = timestamp(Double(index) * 86_400)
        payload["endsAt"] = timestamp(Double(index) * 86_400 + 3_600)
        payload["seriesId"] = id == "fixture-date-oneoff" ? NSNull() : (id == "fixture-date-last" ? "fixture-edited-series" : "fixture-series")
        payload["seriesFamilyId"] = id == "fixture-date-oneoff" ? NSNull() : "fixture-family"
        payload["recurrence"] = id == "fixture-date-oneoff" ? NSNull() : ["timeZone": "America/Los_Angeles", "intervalWeeks": 1, "weekdays": [6]]
        payload["attendeeCount"] = index
        payload["currentUserGoing"] = id == "fixture-date-later"
        return payload
    }

    private func event(cancelled: Bool = false) -> [String: Any] {
        let body = eventBody ?? [:]
        let start = body["startsAt"] as? String ?? timestamp(86_400)
        let startDate = ISO8601DateFormatter().date(from: start) ?? Date()
        let end = ISO8601DateFormatter().string(from: startDate.addingTimeInterval(Double(body["durationMinutes"] as? Int ?? 60) * 60))
        return ["id": "fixture-event", "title": body["title"] ?? "Weekly fixture activity", "activityType": "running", "startsAt": start, "endsAt": end, "locationName": body["locationName"] ?? NSNull(), "latitude": body["latitude"] ?? NSNull(), "longitude": body["longitude"] ?? NSNull(), "route": body["route"] ?? NSNull(), "paceNote": NSNull(), "group": standaloneActivity ? NSNull() : ["id": "ui-test-group", "name": "Golden Gate Community"], "creator": person("fixture-owner", "Fixture Owner"), "groups": [], "attendeeCount": 1, "currentUserGoing": true, "canParticipate": !cancelled, "compatibility": NSNull(), "status": cancelled ? "cancelled" : "scheduled", "currentUserRole": "owner", "currentUserCanCancel": true, "participationMode": "hybrid", "kind": "scheduled", "seriesId": standaloneActivity ? NSNull() : "fixture-series", "recurrence": standaloneActivity ? NSNull() : body["recurrence"] ?? ["timeZone": "America/Los_Angeles", "intervalWeeks": 1, "weekdays": [6]], "participants": []]
    }

    private static let route: [String: Any] = ["id": "fixture-route", "name": "Fixture lakeside loop", "source": "imported", "activityType": "running", "direction": "reverse", "preservesWorkoutContext": true,
        "points": [["latitude": 47.6, "longitude": -122.3], ["latitude": 47.601, "longitude": -122.301], ["latitude": 47.602, "longitude": -122.3], ["latitude": 47.6, "longitude": -122.3]]]
    private enum FixtureError: Error { case unavailable }
}
