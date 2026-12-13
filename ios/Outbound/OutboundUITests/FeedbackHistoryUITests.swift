import XCTest
import Network

final class FeedbackHistoryUITests: XCTestCase {
    @MainActor
    func testEarlierHistoryAcrossProcessRelaunchAndExcludedReport() throws {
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
        for includeLogs in [true, false] {
            if !includeLogs {
                // End the prior form's delayed success-dismiss task before opening another presentation.
                app.terminate()
                app.launch()
                XCTAssertTrue(app.buttons["Open fixture report"].waitForExistence(timeout: 20))
            }
            app.buttons["Open fixture report"].tap()
            XCTAssertTrue(app.navigationBars["Send feedback"].waitForExistence(timeout: 5))
            // A medium sheet can report an offscreen switch as hittable. Expand before tapping.
            app.swipeUp()
            let logs = app.switches["Include recent app logs"]
            reveal(logs, in: app)
            XCTAssertTrue(app.frame.contains(CGPoint(x: logs.frame.midX, y: logs.frame.midY)), app.debugDescription)
            XCTAssertEqual(logs.value as? String, "1")
            if !includeLogs {
                logs.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
                XCTAssertEqual(logs.value as? String, "0", "Fixture must actually disable log consent")
            }
            app.swipeUp()
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = includeLogs ? "Feedback consent enabled after relaunch" : "Feedback consent excluded"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let message = app.textFields["Share as much detail as you can"]
            message.tap()
            message.typeText("Synthetic diagnostics verification")
            XCTAssertEqual(logs.value as? String, includeLogs ? "1" : "0")
            app.buttons["Submit report"].tap()
            let expectedCount = includeLogs ? 1 : 2
            let received = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in server.reports.count == expectedCount }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [received], timeout: 15), .completed)
            let report = try XCTUnwrap(server.reports.last)
            if includeLogs {
                let logs = try XCTUnwrap(report["recentLogs"] as? String)
                XCTAssertTrue(logs.contains("event=countdownStarted"), logs)
                XCTAssertTrue(logs.contains("event=sceneBackground"), logs)
                XCTAssertTrue(logs.contains("Durable available UTC:"), logs)
                XCTAssertLessThanOrEqual(logs.utf16.count, 30_000)
                XCTAssertLessThanOrEqual(logs.split(separator: "\n").count, 200)
                let evidence = XCTAttachment(string: logs)
                evidence.name = "Synthetic attachment across cold process relaunch"
                evidence.lifetime = .keepAlways
                add(evidence)
            } else { XCTAssertNil(report["recentLogs"]) }
            XCTAssertTrue(app.buttons["Open fixture report"].waitForExistence(timeout: 8))
        }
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
