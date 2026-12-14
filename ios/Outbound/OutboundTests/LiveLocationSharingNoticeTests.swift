import Foundation
import Testing
@testable import Outbound

@MainActor
struct LiveLocationSharingNoticeTests {
    @Test func preferenceRequiresValidCheckedConfirmationAndIsAccountScoped() async throws {
        let name = "LiveLocationNoticeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var account: String? = "first"
        var valid = true
        var starts = 0
        let notice = LiveLocationSharingNotice(defaults: defaults, currentAccount: { account })
        let action = { Task { @MainActor in starts += 1 } }
        notice.request(isValid: { valid }, action: action)
        #expect(notice.isPresented && !notice.doNotShowAgain)
        notice.doNotShowAgain = true
        notice.cancel()
        notice.request(isValid: { valid }, action: action)
        #expect(notice.isPresented && !notice.doNotShowAgain)
        notice.doNotShowAgain = true
        valid = false
        notice.confirm()
        #expect(starts == 0)
        valid = true
        notice.request(isValid: { valid }, action: action)
        #expect(notice.isPresented)
        notice.doNotShowAgain = true
        account = "second"
        notice.confirm()
        #expect(starts == 0)
        account = "first"
        notice.request(isValid: { valid }, action: action)
        #expect(notice.isPresented)
        notice.doNotShowAgain = true
        notice.confirm()
        for _ in 0..<10 { await Task.yield() }
        #expect(starts == 1)
        let reopened = LiveLocationSharingNotice(defaults: defaults, currentAccount: { account })
        reopened.request(isValid: { valid }, action: action)
        #expect(!reopened.isPresented)
        for _ in 0..<10 { await Task.yield() }
        #expect(starts == 2, "Remembering skips only the notice on an explicit new request")
        valid = false
        reopened.request(isValid: { valid }, action: action)
        #expect(starts == 2)
        valid = true
        account = "second"
        reopened.request(isValid: { valid }, action: action)
        #expect(reopened.isPresented && !reopened.doNotShowAgain)
        reopened.cancel()
        account = nil
        reopened.request(isValid: { valid }, action: action)
        reopened.doNotShowAgain = true
        reopened.confirm()
        for _ in 0..<10 { await Task.yield() }
        let signedOut = LiveLocationSharingNotice(defaults: defaults, currentAccount: { nil })
        signedOut.request(isValid: { true }, action: action)
        #expect(signedOut.isPresented, "Signed-out context cannot persist an account preference")
    }
}
