import Foundation
import OSLog

@MainActor struct GoogleMapsRedirectResolver {
    struct Response {
        let status: Int
        let location: String?
    }

    typealias Request = (_ url: URL, _ method: String) async throws -> Response
    private let request: Request
    private let logger = Logger(subsystem: "plainstride.outbound", category: "RouteImport")

    init(request: @escaping Request = Self.response) {
        self.request = request
    }

    func expandedURL(_ url: URL, provider: MapsShareProvider = .googleMaps) async throws -> URL {
        var current = url
        var visited: Set<URL> = []
        do {
            for _ in 0..<5 {
                try Task.checkCancellation()
                guard let kind = provider.linkKind(of: current) else {
                    logger.error("maps_link_redirect_rejected reason=unsupported_target")
                    throw GoogleMapsRouteError.unsupportedLink
                }
                // A full Maps URL already contains all the data available for import.
                if kind == .full { return current }
                guard visited.insert(current).inserted else {
                    logger.error("maps_link_redirect_failed reason=cycle")
                    throw GoogleMapsRouteError.redirectFailed
                }
                // Apple Maps share URLs can return 404 to HEAD even when GET redirects.
                var response = try await request(current, provider == .appleMaps ? "GET" : "HEAD")
                if provider == .googleMaps,
                   (200..<300).contains(response.status) || [403, 405, 501].contains(response.status) {
                    try Task.checkCancellation()
                    response = try await request(current, "GET")
                }
                try Task.checkCancellation()
                if response.status == 429 {
                    logger.error("maps_link_redirect_failed status=429")
                    throw GoogleMapsRouteError.rateLimited
                }
                guard [301, 302, 303, 307, 308].contains(response.status),
                      let location = response.location,
                      let target = URL(string: location, relativeTo: current)?.absoluteURL else {
                    logger.error("maps_link_redirect_failed status=\(response.status, privacy: .public)")
                    throw GoogleMapsRouteError.redirectFailed
                }
                current = target
            }
            if provider.linkKind(of: current) == .full { return current }
            logger.error("maps_link_redirect_failed reason=hop_limit")
            throw GoogleMapsRouteError.redirectFailed
        } catch let error as GoogleMapsRouteError {
            throw error
        } catch {
            try Task.checkCancellation()
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            logger.error("maps_link_redirect_failed code=\((error as NSError).code, privacy: .public)")
            throw isRouteImportOffline(error) ? GoogleMapsRouteError.offline : GoogleMapsRouteError.redirectFailed
        }
    }

    private static func response(_ url: URL, _ method: String) async throws -> Response {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration, delegate: NoAutomaticRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        // Await headers and cancel the stream immediately. No response body is processed.
        let (body, response) = try await session.bytes(for: request)
        body.task.cancel()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return Response(status: http.statusCode, location: http.value(forHTTPHeaderField: "Location"))
    }
}

private nonisolated final class NoAutomaticRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

nonisolated func isRouteImportOffline(_ error: Error) -> Bool {
    let failure = error as NSError
    let networkError = failure.domain == NSURLErrorDomain ? failure : (failure.userInfo[NSUnderlyingErrorKey] as? NSError)
    guard let networkError, networkError.domain == NSURLErrorDomain else { return false }
    return [URLError.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff]
        .contains(URLError.Code(rawValue: networkError.code))
}
