#if DEBUG
import Combine

/// Explicit debug opt-in for this app session; never restored from preferences.
/// Owned by ActivityFlowStore; route selection cannot revive an old workout.
@MainActor
final class RouteTestModeStore: ObservableObject {
    @Published private(set) var isEnabled = false

    init() {}

    func setEnabled(_ enabled: Bool) { isEnabled = enabled }
}
#endif
