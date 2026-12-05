import SwiftUI

struct HealthWorkoutImportView: View {
    @Environment(\.analyticsManager) private var analyticsManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var healthImportStore: HealthImportStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @State private var selectedIDs: Set<String> = []
    @State private var selectedActivityTypes = Set(ActivityType.allCases)
    @State private var selectionControlUsage: Set<HealthImportSelectionControl> = []
    @State private var isImporting = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(SportType.allCases) { sport in
                        Button {
                            toggleActivityType(sport.activityType)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: typeSelectionState(for: sport.activityType).systemImage)
                                    .font(.system(size: 22))
                                    .accessibilityHidden(true)
                                    .foregroundStyle(typeSelectionState(for: sport.activityType) == .unselected ? Color.secondary : OutboundPalette.companion)
                                if !dynamicTypeSize.isAccessibilitySize {
                                    Image(systemName: sport.systemImage)
                                        .font(.system(size: 22))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22)
                                        .accessibilityHidden(true)
                                }
                                Text(sport.displayName)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(workoutCount(for: sport.activityType).formatted(.number))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                            .outboundTapTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(typeSelectionState(for: sport.activityType).accessibilityValue)
                        .accessibilityIdentifier("HealthImport-type-\(sport.activityType.rawValue)")
                    }
                } header: {
                    Text(String(localized: "health.import.types.section", defaultValue: "ACTIVITY TYPES"))
                } footer: {
                    Text(String(
                        localized: "health.import.types.footer",
                        defaultValue: "Activity types select new workouts. Possible duplicates stay unchecked until you choose to import them."
                    ))
                }

                Section {
                    ForEach(healthImportStore.importCandidates) { workout in
                        VStack(alignment: .leading, spacing: 6) {
                            if healthImportStore.possibleDuplicates[workout.id] == nil {
                                Button { toggleWorkout(workout) } label: { workoutSummary(workout) }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("HealthImport-row-\(workout.id)")
                                    .accessibilityValue(selectionValue(workout))
                            } else {
                                workoutSummary(workout)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityIdentifier("HealthImport-row-\(workout.id)")
                                    .accessibilityValue(selectionValue(workout))
                            }
                            if let matches = healthImportStore.possibleDuplicates[workout.id] {
                                Label(duplicateHint(matches), systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 8) { duplicateActions(workout) }
                                    VStack(alignment: .leading, spacing: 4) { duplicateActions(workout) }
                                }
                            }
                        }
                        .disabled(isImporting)
                    }
                } header: {
                    Text(String(localized: "health.import.section", defaultValue: "NEW IN APPLE HEALTH"))
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "health.import.footer", defaultValue: "Only selected workouts are added. Plainstride workouts and activities already imported are excluded."))
                        if hasWalkingCandidates {
                            Label {
                                Text(String(
                                    localized: "health.import.walking_warning",
                                    defaultValue: "Walking workouts can make your activity history feel crowded. Uncheck any you don't want to import."
                                ))
                            } icon: {
                                Image(systemName: "exclamationmark.triangle")
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "health.import.title", defaultValue: "Import Workouts"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.not_now", defaultValue: "Not Now")) {
                        healthImportStore.closeReview()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(importButtonTitle) { Task { await importSelected() } }
                        .disabled(selectedIDs.isEmpty || isImporting)
                }
            }
            .onChange(of: activityStore.activities) { _, _ in
                let previouslyFlagged = Set(healthImportStore.possibleDuplicates.keys)
                healthImportStore.updatePossibleDuplicates(savedActivities: activityStore.healthImportReviewActivities)
                selectedIDs.subtract(Set(healthImportStore.possibleDuplicates.keys).subtracting(previouslyFlagged))
            }
            .onChange(of: healthImportStore.importCandidates) { _, candidates in
                selectedIDs.formIntersection(candidates.map(\.id))
            }
            .onAppear {
                healthImportStore.updatePossibleDuplicates(savedActivities: activityStore.healthImportReviewActivities)
                selectedIDs = Set(healthImportStore.importCandidates.filter { healthImportStore.possibleDuplicates[$0.id] == nil }.map(\.id))
                selectedActivityTypes = Set(ActivityType.allCases)
                selectionControlUsage = []
                if !healthImportStore.possibleDuplicates.isEmpty { trackDuplicateDecision("viewed") }
                track(.healthImportPromptViewed, properties: [.sourceType: .string("apple_health")])
            }
        }
    }

    private func selectionValue(_ workout: ImportedWorkout) -> String {
        selectedIDs.contains(workout.id)
            ? String(localized: "health.import.selection.selected", defaultValue: "Selected")
            : String(localized: "health.import.selection.unselected", defaultValue: "Not selected")
    }

    private func workoutSummary(_ workout: ImportedWorkout) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: selectedIDs.contains(workout.id) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selectedIDs.contains(workout.id) ? OutboundPalette.companion : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(workout.activityName).font(.headline).foregroundStyle(.primary)
                Text(workout.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
                Text(workout.summaryLine(unitSystem: measurementPreferences.unitSystem))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .outboundTapTarget()
    }

    private func duplicateHint(_ matches: [String]) -> String {
        guard matches.count == 1, let title = matches.first else {
            return String(localized: "health.import.duplicate.multiple", defaultValue: "Possible duplicate of multiple saved workouts")
        }
        return String(format: String(localized: "health.import.duplicate.format", defaultValue: "Possible duplicate of %@"), locale: .autoupdatingCurrent, title)
    }

    @ViewBuilder
    private func duplicateActions(_ workout: ImportedWorkout) -> some View {
        Button {
            toggleWorkout(workout)
        } label: {
            Text(selectedIDs.contains(workout.id)
                 ? String(localized: "health.import.duplicate.uncheck", defaultValue: "Don't Import")
                 : String(localized: "health.import.duplicate.override", defaultValue: "Import Anyway"))
                .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .accessibilityIdentifier("HealthImport-override-\(workout.id)")
        .accessibilityHint(workout.activityName + ", " + workout.startedAt.formatted(date: .abbreviated, time: .shortened))
        Button {
            selectedIDs.remove(workout.id)
            healthImportStore.skipCandidate(id: workout.id)
            trackDuplicateDecision("skipped")
        } label: {
            Text(String(localized: "health.import.duplicate.skip", defaultValue: "Skip"))
                .font(.subheadline.weight(.semibold)).outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .accessibilityIdentifier("HealthImport-skip-\(workout.id)")
        .accessibilityHint(workout.activityName + ", " + workout.startedAt.formatted(date: .abbreviated, time: .shortened))
    }

    private func trackDuplicateDecision(_ result: String) {
        track(.featureExposed, properties: [.feature: .string("health_import_duplicate_review"), .result: .string(result)])
    }

    private var importButtonTitle: String {
        if isImporting { return String(localized: "health.import.importing", defaultValue: "Importing…") }
        return String(
            format: String(localized: "health.import.button.format", defaultValue: "Import %d"),
            locale: .autoupdatingCurrent,
            selectedIDs.count
        )
    }

    private var hasWalkingCandidates: Bool {
        healthImportStore.importCandidates.contains { $0.activityType == .walking }
    }

    private func workoutCount(for activityType: ActivityType) -> Int {
        healthImportStore.importCandidates.count { $0.activityType == activityType }
    }

    private func typeSelectionState(for activityType: ActivityType) -> HealthImportTypeSelectionState {
        let candidateIDs = Set(
            healthImportStore.importCandidates
                .filter { $0.activityType == activityType }
                .map(\.id)
        )
        guard !candidateIDs.isEmpty else {
            return selectedActivityTypes.contains(activityType) ? .selected : .unselected
        }

        let selectedCount = selectedIDs.intersection(candidateIDs).count
        if selectedCount == 0 { return .unselected }
        if selectedCount == candidateIDs.count { return .selected }
        return .partiallySelected
    }

    private func toggleActivityType(_ activityType: ActivityType) {
        selectionControlUsage.insert(.activityType)
        let matchingIDs = Set(
            healthImportStore.importCandidates
                .filter { $0.activityType == activityType }
                .map(\.id)
        )

        switch typeSelectionState(for: activityType) {
        case .selected, .partiallySelected:
            selectedActivityTypes.remove(activityType)
            selectedIDs.subtract(matchingIDs)
        case .unselected:
            selectedActivityTypes.insert(activityType)
            selectedIDs.formUnion(matchingIDs.filter { healthImportStore.possibleDuplicates[$0] == nil })
        }
    }

    private func toggleWorkout(_ workout: ImportedWorkout) {
        selectionControlUsage.insert(.individualWorkout)
        if selectedIDs.contains(workout.id) {
            selectedIDs.remove(workout.id)
        } else {
            selectedIDs.insert(workout.id)
        }
        if healthImportStore.possibleDuplicates[workout.id] != nil {
            trackDuplicateDecision(selectedIDs.contains(workout.id) ? "import_anyway" : "unchecked")
        }

        let matchingIDs = healthImportStore.importCandidates
            .filter { $0.activityType == workout.activityType }
            .map(\.id)
        if matchingIDs.contains(where: selectedIDs.contains) {
            selectedActivityTypes.insert(workout.activityType)
        } else {
            selectedActivityTypes.remove(workout.activityType)
        }
    }

    private func importSelected() async {
        isImporting = true
        let account = ActivityAccountBoundary.current
        let candidateCount = healthImportStore.importCandidates.count
        let selected = healthImportStore.importCandidates.filter { selectedIDs.contains($0.id) }
        let importedIDs = await activityStore.importHealthWorkouts(selected)
        guard account == ActivityAccountBoundary.current else { isImporting = false; return }
        healthImportStore.finishImport(importedIDs: importedIDs)
        track(.healthImportCompleted, properties: [
            .sourceType: .string("apple_health"),
            .result: .string(importedIDs.count == selected.count ? "completed" : "partial"),
            .selectionType: .string(selected.count == candidateCount ? "all" : "subset"),
            .control: .string(selectionControlAnalyticsValue),
            .countBucket: .string(ProductAnalyticsBucket.count(selected.count))
        ])
        isImporting = false
        dismiss()
    }

    private func track(_ name: ProductEventName, properties: [ProductPropertyKey: AnalyticsValue]) {
        guard let analyticsManager else { return }
        Task { await analyticsManager.track(.init(name, properties: properties)) }
    }

    private var selectionControlAnalyticsValue: String {
        if selectionControlUsage.isEmpty { return "default" }
        if selectionControlUsage == [.activityType] { return "activity_type" }
        if selectionControlUsage == [.individualWorkout] { return "individual_workout" }
        return "mixed"
    }
}

private enum HealthImportSelectionControl: Hashable {
    case activityType
    case individualWorkout
}

private enum HealthImportTypeSelectionState: Equatable {
    case selected
    case partiallySelected
    case unselected

    var systemImage: String {
        switch self {
        case .selected: "checkmark.square.fill"
        case .partiallySelected: "minus.square.fill"
        case .unselected: "square"
        }
    }

    var accessibilityValue: String {
        switch self {
        case .selected: String(localized: "health.import.selection.selected", defaultValue: "Selected")
        case .partiallySelected: String(localized: "health.import.selection.partial", defaultValue: "Partially selected")
        case .unselected: String(localized: "health.import.selection.unselected", defaultValue: "Not selected")
        }
    }
}
