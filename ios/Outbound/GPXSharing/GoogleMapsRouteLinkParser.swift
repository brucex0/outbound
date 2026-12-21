import Foundation

nonisolated enum GoogleMapsRouteError: String, Error {
    case invalidLink
    case unsupportedLink
    case redirectFailed
    case unsupportedTransit
    case unsupportedTravelMode
    case tooManyStops
    case offline
    case rateLimited
    case stopNotFound
    case routeUnavailable
}

/// Shared with the share extension. Validates URL ownership without looking up stops or making a request.
nonisolated enum GoogleMapsRouteLinkParser {
    enum Kind { case short, full }

    static let maximumURLBytes = 16_384
    // Exact names keep lookalike hosts, credentials and arbitrary redirect URLs out of the import.
    private static let googleHosts: Set<String> = [
        "google.com", "www.google.com", "maps.google.com",
        "google.ca", "www.google.ca", "maps.google.ca",
        "google.co.uk", "www.google.co.uk", "maps.google.co.uk",
        "google.com.au", "www.google.com.au", "maps.google.com.au",
        "google.de", "www.google.de", "maps.google.de",
        "google.fr", "www.google.fr", "maps.google.fr",
        "google.co.jp", "www.google.co.jp", "maps.google.co.jp",
        "google.co.in", "www.google.co.in", "maps.google.co.in",
        "google.com.br", "www.google.com.br", "maps.google.com.br",
        "google.com.mx", "www.google.com.mx", "maps.google.com.mx",
        "google.es", "www.google.es", "maps.google.es",
        "google.it", "www.google.it", "maps.google.it"
    ]

    static func extractURL(from text: String) throws -> URL {
        try extractURL(from: text) { kind(of: $0) != nil }
    }

    static func extractURL(from text: String, accepting matchesProvider: (URL) -> Bool) throws -> URL {
        guard text.utf8.count <= maximumURLBytes * 2 else { throw GoogleMapsRouteError.invalidLink }
        let linkPattern = #/(?i)https?:\/\/[^\s<>"“”]+/#
        var foundURL = false
        for match in text.matches(of: linkPattern) {
            foundURL = true
            var candidate = match.output
            var excessClosings: [Character: Int] = [:]
            while let last = candidate.last {
                if ".,;’'".contains(last) {
                    candidate.removeLast()
                } else if last == ")" || last == "]" || last == "}" {
                    let opening: Character = last == ")" ? "(" : last == "]" ? "[" : "{"
                    let excess = excessClosings[last] ?? candidate.reduce(0) { count, character in
                        if character == last { return count + 1 }
                        if character == opening { return count - 1 }
                        return count
                    }
                    guard excess > 0 else { break }
                    excessClosings[last] = excess - 1
                    candidate.removeLast()
                } else {
                    break
                }
            }
            guard candidate.utf8.count <= maximumURLBytes,
                  let url = URL(string: String(candidate), encodingInvalidCharacters: false),
                  matchesProvider(url) else { continue }
            return url
        }
        throw foundURL ? GoogleMapsRouteError.unsupportedLink : GoogleMapsRouteError.invalidLink
    }

    static func kind(of url: URL) -> Kind? {
        guard url.absoluteString.utf8.count <= maximumURLBytes,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host?.lowercased() else { return nil }
        let path = components.percentEncodedPath
        let shortPath = #/\/[A-Za-z0-9_-]+\/?/#
        if host == "maps.app.goo.gl", path.wholeMatch(of: shortPath) != nil { return .short }
        if host == "goo.gl", path.hasPrefix("/maps/"), path.dropFirst("/maps".count).wholeMatch(of: shortPath) != nil { return .short }
        guard googleHosts.contains(host) else { return nil }
        if path == "/maps" || path.hasPrefix("/maps/") { return .full }
        if host.hasPrefix("maps.google."), path.isEmpty || path == "/" { return .full }
        return nil
    }
}
