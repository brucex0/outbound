import Combine
import SwiftUI
import PhotosUI

/// Presentation state for one retained activity flow; domain data stays in its existing stores.
@MainActor
final class ActivitySetupViewModel: ObservableObject {
    @Published var isPreActivityCameraPresented = false
    @Published var isPreActivityPhotoPreviewPresented = false
    @Published var selectedPreActivityPhotoItem: PhotosPickerItem? = nil
    @Published var plannedIntent: SessionIntent? = nil {
        didSet {
            guard plannedIntent != oldValue else { return }
            onIntentChange?(plannedIntent)
        }
    }
    var onIntentChange: ((SessionIntent?) -> Void)?
    @Published var selectedGoalMode: SessionGoalMode = .freestyle
    @Published var selectedWorkoutChoice: LaunchWorkoutChoice = .sport(.run)
    @Published var manualActivityGoal: ActivityGoal = .freestyle
    var hasEditedLaunchConfiguration = false
    @Published var customDistanceText = ""
    @Published var customTimeText = ""
    @Published var customCaloriesText = ""
    @Published var goalEditorSelection: ActivityGoal? = nil
    @Published var isCaloriesWeightPromptPresented = false
    @Published var caloriesWeightText = ""
    @Published var pendingCaloriesWeightAction: PendingCaloriesWeightAction? = nil
    @Published var plannedWorkoutIntent: SessionIntent? = nil
    @Published var curatedWorkoutIntent: SessionIntent? = nil
    @Published var didApplySmartGoalDefault = false
    @Published var didApplyDefaultSessionShoe = false
    @Published var isIndoorSession = false
    @Published var companionType: ActivityCompanionType? = nil
    @Published var selectedSessionShoeID: UUID? = nil
    @Published var isGroupJoinAlertPresented = false
    @Published var groupInviteText = ""
    @Published var isGroupParticipantsExpanded = false
    @Published var isMusicSetupExpanded = false
    @Published var isSessionOptionsExpanded = false
    var pendingLaunchMode: SessionGoalMode?
    var restoresPlannedGoalOnEditorCancel = false
    @Published var setupSheet: ActivitySetupSheet? = nil
    @Published var musicSearchText = ""
    @Published var musicSearchCategory: MusicSearchCategory = .songs
    @Published var isAddShoePresented = false
    @Published var showsTrustedContacts = false
    @Published var showsRacePlanner = false
    @Published var routeSelectionDraft: CommunityRouteSelectionDraft?
    @Published var intentBeforeSelectedRoute: SessionIntent? = nil
    @Published var selectedRouteDistanceMeters: Double? = nil
    @Published var selectedGuidanceChallenge: LiveGuidanceChallenge = .off

    let dependencies: ActivityFlowDependencies
    let preferences: ActivityFlowPreferences
    let launchPreferenceStore: ActivityLaunchPreferenceStore
    let shouldRestoreLaunchDefaults: Bool

    init(dependencies: ActivityFlowDependencies, preferences: ActivityFlowPreferences, launchPreferenceStore: ActivityLaunchPreferenceStore, shouldRestoreLaunchDefaults: Bool) {
        self.dependencies = dependencies
        self.preferences = preferences
        self.launchPreferenceStore = launchPreferenceStore
        self.shouldRestoreLaunchDefaults = shouldRestoreLaunchDefaults
    }
}
