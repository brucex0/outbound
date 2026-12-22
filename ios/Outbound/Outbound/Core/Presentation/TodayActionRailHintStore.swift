import Foundation

/// The rail's discovery budget counts committed running starts, never page visits.
/// One instance is owned by ActivityFlowStore; UI only reads its projection.
final class TodayActionRailHintStore {
    // Revision 3 updates the bathroom scale icon. Bump this when a shipped toolbar
    // change warrants rediscovery, such as a new tool, icon, or action meaning.
    private static let toolbarRevision = 3
    private static let runStartLimit = 3

    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func key(accountID: String?) -> String {
        "today.action_rail.started_runs.v\(Self.toolbarRevision).\(accountID ?? "signed-out")"
    }
    func shouldShowLabels(accountID: String?) -> Bool {
        defaults.integer(forKey: key(accountID: accountID)) < Self.runStartLimit
    }
    func recordRunStarted(accountID: String?) {
        let key = key(accountID: accountID)
        defaults.set(min(Self.runStartLimit, defaults.integer(forKey: key) + 1), forKey: key)
    }
}
