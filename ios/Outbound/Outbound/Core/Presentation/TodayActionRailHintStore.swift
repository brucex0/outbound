import Foundation

/// The rail's discovery budget counts committed running starts, never page visits.
/// One instance is owned by ActivityFlowStore; UI only reads its projection.
final class TodayActionRailHintStore {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func key(accountID: String?) -> String {
        "today.action_rail.started_runs.v1.\(accountID ?? "signed-out")"
    }
    func shouldShowLabels(accountID: String?) -> Bool {
        defaults.integer(forKey: key(accountID: accountID)) < 3
    }
    func recordRunStarted(accountID: String?) {
        let key = key(accountID: accountID)
        defaults.set(min(3, defaults.integer(forKey: key) + 1), forKey: key)
    }
}
