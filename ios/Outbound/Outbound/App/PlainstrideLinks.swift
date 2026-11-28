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

    static func connectionCode(from url: URL) -> String? {
        guard url.scheme == "https", url.host == webOrigin.host else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 2,
              components[0] == "connect" else { return nil }
        return normalizedPersonalCode(components[1])
    }

    /// Only the app host and the previous group-run host identify live-run invites.
    /// Rebuild the public URL from its opaque token so retained sessions share the
    /// same supported app link without changing membership or live-map consent.
    static func canonicalLiveGroupInvitation(from url: URL) -> URL? {
        guard let token = liveGroupToken(from: url) else { return nil }
        return webOrigin.appending(path: "live/group").appending(path: token)
    }

    static func liveGroupToken(from url: URL) -> String? {
        guard let urlComponents = URLComponents(url: url, resolvingAgainstBaseURL: false),
              urlComponents.scheme == "https",
              urlComponents.host == webOrigin.host || urlComponents.host == "run.plainstride.com",
              urlComponents.port == nil || urlComponents.port == 443,
              urlComponents.user == nil, urlComponents.password == nil else { return nil }
        let components = urlComponents.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 4, components[0].isEmpty,
              components[1] == "live", components[2] == "group" else { return nil }
        let token = String(components[3])
        // Server-issued group tokens use base64url; never rewrite another path
        // or allow encoded path separators to become part of the invitation.
        guard !token.isEmpty, token.utf8.allSatisfy({ byte in
            (65...90).contains(byte) || (97...122).contains(byte)
                || (48...57).contains(byte) || byte == 45 || byte == 95
        }) else { return nil }
        return token
    }

    static func groupInviteToken(from url: URL) -> String? {
        guard url.scheme == "https", url.host == webOrigin.host else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 3, components[0] == "invite", components[1] == "group" else { return nil }
        return components[2].isEmpty ? nil : components[2]
    }

    static func activityEventToken(from url: URL) -> String? {
        guard url.scheme == "https", url.host == webOrigin.host else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 3,
              components[0] == "invite",
              components[1] == "activity" else { return nil }
        return components[2]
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
