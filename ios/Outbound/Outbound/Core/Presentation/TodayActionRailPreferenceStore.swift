import Foundation

/// Device-local, account-scoped preference. Visibility is deliberately not stored.
/// Only an explicit chevron action calls toggle; navigation/modal/run state is read-only.
final class TodayActionRailPreferenceStore {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func key(accountID: String?) -> String {
        "today.action_rail.expanded.v1.\(accountID ?? "signed-out")"
    }
    func isExpanded(accountID: String?) -> Bool {
        defaults.object(forKey: key(accountID: accountID)) as? Bool ?? true
    }
    @discardableResult
    func toggle(accountID: String?) -> Bool {
        let expanded = !isExpanded(accountID: accountID)
        defaults.set(expanded, forKey: key(accountID: accountID))
        return expanded
    }
}
