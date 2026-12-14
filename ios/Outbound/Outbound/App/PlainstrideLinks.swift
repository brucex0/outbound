import Foundation

enum PlainstrideLinks {
    static let webOrigin = URL(string: "https://plainstride.ai")!
    static let appInvitation = webOrigin.appending(path: "invite")

    static func activityEventInvitation(token: String) -> URL {
        webOrigin
            .appending(path: "invite")
            .appending(path: "activity")
            .appending(path: token)
    }

    static func reviewableInvitation(_ url: URL) -> URL {
        guard !requiresInvitationReview(url),
              groupInviteToken(from: url) != nil || activityEventToken(from: url) != nil else { return url }
        return url.appending(path: "review")
    }

    static func requiresInvitationReview(_ url: URL) -> Bool {
        let path = url.pathComponents.filter { $0 != "/" }
        return path.count == 4 && path.last == "review"
            && (groupInviteToken(from: url) != nil || activityEventToken(from: url) != nil)
    }

    static func connectionCode(from url: URL) -> String? {
        guard url.scheme == "https", url.host == webOrigin.host else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 2,
              components[0] == "connect" else { return nil }
        return normalizedPersonalCode(components[1])
    }

    static func communityGroupToken(from url: URL) -> String? {
        invitationToken(from: url, category: "community")
    }

    static func groupInviteToken(from url: URL) -> String? {
        invitationToken(from: url, category: "group")
    }

    static func activityEventToken(from url: URL) -> String? {
        invitationToken(from: url, category: "activity")
    }

    private static func invitationToken(from url: URL, category: String) -> String? {
        guard url.scheme == "https", url.host == webOrigin.host else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        guard path.count == 3 || (path.count == 4 && path.last == "review"),
              path[0] == "invite", path[1] == category else { return nil }
        return path[2]
    }

    static func referralCode(from url: URL) -> String? {
        guard url.scheme == "https", url.host == webOrigin.host else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 3,
              components[0] == "invite",
              components[1] == "r" else { return nil }
        return normalizedPersonalCode(components[2])
    }

    static func personalInvitationCode(from url: URL) -> String? {
        connectionCode(from: url) ?? referralCode(from: url)
    }

    private static func normalizedPersonalCode(_ value: String) -> String? {
        let normalized = value.lowercased()
        guard normalized.utf8.count == 8,
              normalized.utf8.allSatisfy({ byte in
                  (97...122).contains(byte) || (48...57).contains(byte)
              }) else { return nil }
        return normalized
    }
}
