import Foundation

/// The URL only wakes the app. Route data and account scope stay in the App Group inbox.
nonisolated enum GPXShareHandoff {
    static let openInboxURL = URL(string: "plainstride-route-inbox://gpx")!

    static func matches(_ url: URL) -> Bool {
        url.absoluteString == openInboxURL.absoluteString
    }
}
