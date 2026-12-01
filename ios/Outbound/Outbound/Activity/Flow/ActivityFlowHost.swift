import SwiftUI

struct ActivityFlowHost {
    let isVisible: Bool
    let isEmbeddedInToday: Bool
    let startImmediately: Bool
    let onLocationPermissionRequired: (() -> Void)?
    let onPlanBuilderRequested: (() -> Void)?
    let onPostSaveCompleted: (() -> Void)?
    let onCloseRequest: ((Bool) -> Void)?
    let onLiveSurfaceVisibilityChange: ((Bool) -> Void)?
}
