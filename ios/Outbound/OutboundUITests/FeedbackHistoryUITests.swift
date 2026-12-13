import XCTest
import Network

final class FeedbackHistoryUITests: XCTestCase {
    @MainActor
    func testAutomaticEightHourHistoryAcrossProcessRelaunch() throws {
        continueAfterFailure = false
        let server = try FeedbackHistoryFixture()
        defer { server.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try server.start(),
            "-OutboundDebugFeedbackHistory", "-OutboundSeedEarlierFeedbackHistory"])
        XCTAssertTrue(app.buttons["Open fixture report"].waitForExistence(timeout: 20), app.debugDescription)
        app.terminate()
        app.launchArguments.removeAll { $0 == "-OutboundSeedEarlierFeedbackHistory" || $0 == "-OutboundUITestResetRecording" }
        app.launch()
        XCTAssertTrue(app.buttons["Open fixture report"].waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["Open fixture report"].tap()
        XCTAssertTrue(app.navigationBars["Send feedback"].waitForExistence(timeout: 5))
        app.swipeUp() // Expand the medium sheet before touching controls.
        XCTAssertFalse(app.switches["Include recent app logs"].exists)
        let details = app.switches["Include app and device details"]
        reveal(details, in: app)
        XCTAssertTrue(app.frame.contains(CGPoint(x: details.frame.midX, y: details.frame.midY)))
        details.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(details.value as? String, "0")
        app.swipeUp()
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Automatic eight-hour logs with optional device details off"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let message = app.textFields["Share as much detail as you can"]
        message.tap()
        message.typeText("Synthetic diagnostics verification")
        app.buttons["Submit report"].tap()
        let received = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in server.reports.count == 1 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [received], timeout: 15), .completed)
        let report = try XCTUnwrap(server.reports.last)
        XCTAssertNil(report["diagnostics"])
        let logs = try XCTUnwrap(report["recentLogs"] as? String)
        XCTAssertTrue(logs.contains("event=countdownStarted"), logs)
        XCTAssertTrue(logs.contains("event=sceneBackground"), logs)
        XCTAssertFalse(logs.contains("event=recorderFinished"), logs) // Seeded nine hours ago.
        XCTAssertTrue(logs.contains("retention<=8h"), logs)
        XCTAssertTrue(logs.contains("Durable available UTC:"), logs)
        XCTAssertLessThanOrEqual(logs.utf16.count, 30_000)
        XCTAssertLessThanOrEqual(logs.split(separator: "\n").count, 200)
        let evidence = XCTAttachment(string: logs)
        evidence.name = "Automatic synthetic attachment across cold process relaunch"
        evidence.lifetime = .keepAlways
        add(evidence)
    }
}

private final class FeedbackHistoryFixture: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "feedback-history-fixture")
    private let lock = NSLock()
    private var captured: [[String: Any]] = []
    var reports: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return captured }
    init() throws { listener = try NWListener(using: .tcp, on: .any) }
    func start() throws -> String {
        let ready = XCTestExpectation(description: "Fixture ready")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(connection, bytes: Data())
        }
        listener.start(queue: queue)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed, let port = listener.port else { throw URLError(.cannotConnectToHost) }
        return "http://127.0.0.1:\(port.rawValue)"
    }
    func stop() { listener.cancel() }
    private func receive(_ connection: NWConnection, bytes: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = bytes
            buffer.append(data ?? Data())
            guard let boundary = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if !complete && error == nil { self.receive(connection, bytes: buffer) } else { connection.cancel() }
                return
            }
            let header = String(decoding: buffer[..<boundary.lowerBound], as: UTF8.self)
            let length = header.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.split(separator: ":").last!.trimmingCharacters(in: .whitespaces)) } ?? 0
            guard buffer.count - boundary.upperBound >= length else {
                if !complete && error == nil { self.receive(connection, bytes: buffer) } else { connection.cancel() }
                return
            }
            let isFeedback = header.hasPrefix("POST /feedback ")
            if isFeedback, let report = try? JSONSerialization.jsonObject(with: buffer[boundary.upperBound...]) as? [String: Any] {
                self.lock.lock(); self.captured.append(report); self.lock.unlock()
            }
            let body = isFeedback ? "{\"id\":\"fixture-report\",\"status\":\"submitted\"}" : "{}"
            let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
