//
//  OutboundUITestsLaunchTests.swift
//  OutboundUITests
//
//  Created by Zhi Feng Xia on 4/26/26.
//

import XCTest

final class OutboundUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        false
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunch() throws {
        // Spanish validation is paused until Bruce explicitly re-enables it.
        var verified: [String] = []
        for language in ["en", "zh-Hans"] {
            for appearance in ["light", "dark"] {
                let app = launchFixtureApp(extraArguments: [
                    "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : "zh_CN",
                    "-appearance_mode_v1", appearance,
                ])
                XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
                let state = "\(language) \(appearance)"
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.name = "Launch \(state)"
                attachment.lifetime = .keepAlways
                add(attachment)
                verified.append(state)
                app.terminate()
            }
        }
        XCTAssertEqual(verified, ["en light", "en dark", "zh-Hans light", "zh-Hans dark"])
        let proof = XCTAttachment(string: verified.joined(separator: "\n"))
        proof.name = "Verified non-Spanish launch states"
        proof.lifetime = .keepAlways
        add(proof)
    }
}
