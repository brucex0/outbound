#if DEBUG
import Combine

/// Explicit debug opt-in for this app session; never restored from preferences.
/// Route selection can honor an active opt-in, but cannot revive an old workout.
@MainActor
final class RouteTestModeStore: ObservableObject {
    static let shared = RouteTestModeStore()
    @Published var isEnabled = false

    private init() {}
}
#endif
