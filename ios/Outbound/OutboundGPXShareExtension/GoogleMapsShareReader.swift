import Foundation
import UIKit
import UniformTypeIdentifiers

@MainActor enum GoogleMapsShareReader {
    static func link(from items: [NSExtensionItem]) async throws -> URL {
        let providers = items.flatMap { $0.attachments ?? [] }
        if let url = try await loadLink(from: providers, matching: isWebURL) { return url }

        for item in items {
            try Task.checkCancellation()
            if let content = item.attributedContentText, let url = link(from: content) { return url }
        }

        if let url = try await loadLink(from: providers, matching: isText) { return url }
        throw GPXShareError.unsupportedLink
    }

    private static func loadLink(
        from providers: [NSItemProvider],
        matching matches: @escaping (String) -> Bool
    ) async throws -> URL? {
        // Preview images and file-only attachments do not count against the load limit.
        let candidates = providers.lazy.flatMap { provider in
            provider.registeredTypeIdentifiers.lazy.filter(matches).map { (provider, $0) }
        }
        for (provider, identifier) in candidates.prefix(4) {
            try Task.checkCancellation()
            let url: URL? = await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, error in
                    if let error, !(error is CancellationError),
                       (error as? CocoaError)?.code != .userCancelled {
                        GPXShareDiagnostics.record("load_link_representation", error)
                    }
                    continuation.resume(returning: link(from: item, typeIdentifier: identifier))
                }
            }
            try Task.checkCancellation()
            if let url { return url }
        }
        return nil
    }

    // Match the registration predicate per representation instead of rejecting a mixed provider.
    private nonisolated static func isWebURL(_ identifier: String) -> Bool {
        guard let type = UTType(identifier) else { return false }
        return type.conforms(to: .url) && !type.conforms(to: .fileURL)
    }

    private nonisolated static func isText(_ identifier: String) -> Bool {
        identifier == UTType.text.identifier || UTType(identifier)?.conforms(to: .plainText) == true
    }

    private nonisolated static func link(from item: NSSecureCoding?, typeIdentifier: String) -> URL? {
        if let url = item as? URL {
            return GoogleMapsRouteLinkParser.kind(of: url) == nil ? nil : url
        }
        if let text = item as? NSAttributedString { return link(from: text) }
        if let text = item as? String { return try? GoogleMapsRouteLinkParser.extractURL(from: text) }
        guard let data = item as? Data, data.count <= 32_768 else { return nil }
        let encoding: String.Encoding = UTType(typeIdentifier)?.conforms(to: .utf16PlainText) == true ? .utf16 : .utf8
        guard let text = String(data: data, encoding: encoding) else { return nil }
        return try? GoogleMapsRouteLinkParser.extractURL(from: text)
    }

    private nonisolated static func link(from content: NSAttributedString) -> URL? {
        // Some share producers put the URL in a link attribute with only its title in the visible text.
        guard content.length <= 32_768 else { return nil }
        var routeURL: URL?
        content.enumerateAttribute(.link, in: NSRange(location: 0, length: content.length)) { value, _, stop in
            let url = (value as? URL) ?? (value as? String).flatMap { URL(string: $0) }
            if let url, GoogleMapsRouteLinkParser.kind(of: url) != nil {
                routeURL = url
                stop.pointee = true
            }
        }
        return routeURL ?? (try? GoogleMapsRouteLinkParser.extractURL(from: content.string))
    }
}
