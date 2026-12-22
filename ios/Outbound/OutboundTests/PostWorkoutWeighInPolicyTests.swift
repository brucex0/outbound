import Foundation
import Testing
@testable import Outbound

@MainActor struct PostWorkoutWeighInPolicyTests {
    @Test func onlyExplicitWeightLossWithConfirmedAbsenceQualifies() {
        for motivation in RunnerPrimaryMotivation.allCases {
            #expect(PostWorkoutWeighInPolicy.isEligible(motivation: motivation, confirmedNoEntry: true)
                    == (motivation == .weightLoss))
            #expect(!PostWorkoutWeighInPolicy.isEligible(motivation: motivation, confirmedNoEntry: false))
        }
    }

    @Test func accountCalendarUsesItsOwnDayAndMondayAcrossDST() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-03-09T00:30:00Z"))
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let east = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let sunday = PostWorkoutWeighInPeriod(now: date, timeZone: west)
        let monday = PostWorkoutWeighInPeriod(now: date, timeZone: east)
        #expect(sunday.day.label == "2026-03-08")
        #expect(sunday.monday.label == "2026-03-02")
        #expect(monday.day.label == "2026-03-09")
        #expect(monday.monday.label == "2026-03-09")
    }

    @Test func recordsAtMostOnePresentationPerAccountWeekAcrossRecaps() throws {
        try withDefaults { defaults in
            let account = ActivityAccountContext(owner: "account:runner", epoch: 1)
            let first = PostWorkoutWeighInPolicy(account: account, defaults: defaults)
            let otherRecap = PostWorkoutWeighInPolicy(account: account, defaults: defaults)
            let monday = try period("2026-03-09T12:00:00Z")
            let sunday = try period("2026-03-15T12:00:00Z")
            let nextMonday = try period("2026-03-16T12:00:00Z")
            #expect(first.canPresent(in: monday, currentAccount: account))
            #expect(otherRecap.canPresent(in: sunday, currentAccount: account))
            #expect(first.markPresented(in: monday, currentAccount: account))
            #expect(!first.markPresented(in: monday, currentAccount: account))
            #expect(!otherRecap.markPresented(in: sunday, currentAccount: account))
            #expect(first.permitsRecap(in: monday, presentedPeriod: monday, currentAccount: account))
            #expect(!otherRecap.permitsRecap(in: monday, presentedPeriod: nil, currentAccount: account))
            #expect(!first.permitsRecap(in: sunday, presentedPeriod: monday, currentAccount: account))
            #expect(otherRecap.markPresented(in: nextMonday, currentAccount: account))
            #expect(!first.markPresented(in: monday, currentAccount: account))
        }
    }

    @Test func hidePersistsAcrossReloginAndDoesNotAffectAnotherAccount() throws {
        try withDefaults { defaults in
            let first = ActivityAccountContext(owner: "account:runner", epoch: 1)
            let relogin = ActivityAccountContext(owner: first.owner, epoch: 3)
            let other = ActivityAccountContext(owner: "account:other", epoch: 4)
            let window = try period("2026-03-09T12:00:00Z")
            PostWorkoutWeighInPolicy(account: first, defaults: defaults).hide(currentAccount: first)
            #expect(!PostWorkoutWeighInPolicy(account: relogin, defaults: defaults)
                .canPresent(in: window, currentAccount: relogin))
            #expect(PostWorkoutWeighInPolicy(account: other, defaults: defaults)
                .canPresent(in: window, currentAccount: other))
        }
    }

    @Test func staleAndGuestRecapsCannotPresentOrChangePreferences() throws {
        try withDefaults { defaults in
            let account = ActivityAccountContext(owner: "account:runner", epoch: 1)
            let guest = ActivityAccountContext(owner: "guest", epoch: 2)
            let relogin = ActivityAccountContext(owner: account.owner, epoch: 3)
            let policy = PostWorkoutWeighInPolicy(account: account, defaults: defaults)
            let window = try period("2026-03-09T12:00:00Z")
            #expect(!policy.markPresented(in: window, currentAccount: guest))
            #expect(!policy.markPresented(in: window, currentAccount: relogin))
            policy.hide(currentAccount: relogin)
            #expect(!policy.permitsRecap(in: window, presentedPeriod: window, currentAccount: relogin))
            #expect(!PostWorkoutWeighInPolicy(account: guest, defaults: defaults)
                .markPresented(in: window, currentAccount: guest))
            #expect(PostWorkoutWeighInPolicy(account: relogin, defaults: defaults)
                .canPresent(in: window, currentAccount: relogin))
        }
    }

    private func period(_ isoDate: String) throws -> PostWorkoutWeighInPeriod {
        let date = try #require(ISO8601DateFormatter().date(from: isoDate))
        return PostWorkoutWeighInPeriod(now: date, timeZone: .gmt)
    }

    private func withDefaults(_ checks: (UserDefaults) throws -> Void) throws {
        let suite = "PostWorkoutWeighInPolicyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try checks(defaults)
    }
}
