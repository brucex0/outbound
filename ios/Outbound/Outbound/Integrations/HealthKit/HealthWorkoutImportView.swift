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
                    ForEach(newWorkouts) { workout in
                        workoutRow(workout)
                    }
                } header: {
                    HStack {
                        Text(String(localized: "health.import.new_workouts", defaultValue: "New workouts"))
                        Spacer()
                        activityTypeFilter
                    }
                    .textCase(nil)
                } footer: {
                    Text(String(localized: "health.import.skip.footer", defaultValue: "Skipped workouts won't appear for import again on this device."))
                }

                if !duplicateWorkouts.isEmpty {
                    Section {
                        ForEach(duplicateWorkouts) { workout in
                            workoutRow(workout)
                        }
                    } header: {
                        Text(String(localized: "health.import.duplicates", defaultValue: "POSSIBLE DUPLICATES"))
                    } footer: {
                        Text(String(localized: "health.import.duplicates.footer", defaultValue: "Review before importing."))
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
                selectedActivityTypes = healthImportStore.preferredActivityTypes
                selectedIDs = Set(newWorkouts.filter { selectedActivityTypes.contains($0.activityType) }.map(\.id))
                selectionControlUsage = []
                if !healthImportStore.possibleDuplicates.isEmpty { trackDuplicateDecision("viewed") }
                track(.healthImportPromptViewed, properties: [.sourceType: .string("apple_health")])
            }
        }
    }

    private var newWorkouts: [ImportedWorkout] {
        healthImportStore.importCandidates.filter { healthImportStore.possibleDuplicates[$0.id] == nil }
    }

    private var duplicateWorkouts: [ImportedWorkout] {
        healthImportStore.importCandidates.filter { healthImportStore.possibleDuplicates[$0.id] != nil }
    }

    private var hasTypeFilter: Bool {
        selectedActivityTypes != Set(ActivityType.allCases)
    }

    private var activityTypeFilter: some View {
        AnchoredMultiSelectPopup(
            accessibilityLabel: String(localized: "health.import.filter", defaultValue: "Filter activity types"),
            accessibilityValue: hasTypeFilter
                ? String(localized: "health.import.filter.active", defaultValue: "Filter active")
                : String(localized: "health.import.filter.all", defaultValue: "All types"),
            accessibilityIdentifier: "HealthImport-filter",
            options: SportType.allCases.map { sport in
                let selected = selectedActivityTypes.contains(sport.activityType)
                return MultiSelectPopupOption(
                    id: sport.activityType, title: sport.displayName, isSelected: selected,
                    accessibilityIdentifier: "HealthImport-type-\(sport.activityType.rawValue)",
                    accessibilityValue: selected
                        ? String(localized: "health.import.selection.selected", defaultValue: "Selected")
                        : String(localized: "health.import.selection.unselected", defaultValue: "Not selected"))
            },
            onOpen: {
                track(.featureExposed, properties: [.feature: .string("health_import_type_filter"), .result: .string("opened")])
            },
            onToggle: toggleActivityType
        ) {
            Image(systemName: hasTypeFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .outboundTapTarget()
        }
        .buttonStyle(OutboundIconButtonStyle())
        .disabled(isImporting)
    }

    private func workoutRow(_ workout: ImportedWorkout) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if healthImportStore.possibleDuplicates[workout.id] == nil {
                HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: OutboundSpacing.compact) {
                    Button { toggleWorkout(workout) } label: { workoutSummary(workout, isInline: true) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("HealthImport-row-\(workout.id)")
                        .accessibilityValue(selectionValue(workout))
                    skipButton(workout)
                        .fixedSize(horizontal: true, vertical: false)
                }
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

    private func selectionValue(_ workout: ImportedWorkout) -> String {
        selectedIDs.contains(workout.id)
            ? String(localized: "health.import.selection.selected", defaultValue: "Selected")
            : String(localized: "health.import.selection.unselected", defaultValue: "Not selected")
    }

    private func workoutSummary(_ workout: ImportedWorkout, isInline: Bool = false) -> some View {
        Group {
            if isInline && dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .top, spacing: 12) {
                        selectionIndicator(workout)
                        Text(workout.activityName).font(.headline).foregroundStyle(.primary)
                    }
                    workoutMetadata(workout)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    selectionIndicator(workout)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(workout.activityName).font(.headline).foregroundStyle(.primary)
                        workoutMetadata(workout)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .outboundTapTarget()
    }

    private func selectionIndicator(_ workout: ImportedWorkout) -> some View {
        Image(systemName: selectedIDs.contains(workout.id) ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(selectedIDs.contains(workout.id) ? OutboundPalette.companion : .secondary)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func workoutMetadata(_ workout: ImportedWorkout) -> some View {
        Text(workout.startedAt.formatted(date: .abbreviated, time: .shortened))
            .font(.caption).foregroundStyle(.secondary)
        Text(workout.summaryLine(unitSystem: measurementPreferences.unitSystem))
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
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
        skipButton(workout)
    }

    private func skipButton(_ workout: ImportedWorkout) -> some View {
        Button {
            let isDuplicate = healthImportStore.possibleDuplicates[workout.id] != nil
            selectedIDs.remove(workout.id)
            healthImportStore.skipCandidate(id: workout.id)
            if isDuplicate {
                trackDuplicateDecision("skipped")
            } else {
                track(.featureExposed, properties: [.feature: .string("health_import_review"), .result: .string("skipped")])
            }
            if healthImportStore.importCandidates.isEmpty {
                healthImportStore.closeReview()
                dismiss()
            }
        } label: {
            Text(String(localized: "health.import.duplicate.skip", defaultValue: "Skip"))
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .accessibilityIdentifier("HealthImport-skip-\(workout.id)")
        .accessibilityHint(workout.activityName + ", " + workout.startedAt.formatted(date: .abbreviated, time: .shortened) + ". "
            + String(localized: "health.import.skip.footer", defaultValue: "Skipped workouts won't appear for import again on this device."))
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

    private func toggleActivityType(_ activityType: ActivityType) {
        selectionControlUsage.insert(.activityType)
        let matchingIDs = Set(newWorkouts.filter { $0.activityType == activityType }.map(\.id))
        if selectedActivityTypes.contains(activityType) {
            selectedActivityTypes.remove(activityType)
            selectedIDs.subtract(matchingIDs)
        } else {
            selectedActivityTypes.insert(activityType)
            selectedIDs.formUnion(matchingIDs)
        }
        healthImportStore.setPreferredActivityTypes(selectedActivityTypes)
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
