import Combine
import SwiftUI

nonisolated struct StandaloneWorkout: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let durationLabel: String
    let systemImage: String
    let sport: SportType
    let detail: String
    let guideLine: String
    let startLabel: String
    let targetDistanceMeters: Double?
    let targetDurationSeconds: Int?
    let steps: [SessionIntentStep]
    let coachingTarget: SessionCoachingTarget?
    let guideInstructions: GuideInstructions
    var catalogVersion: Int?

    nonisolated struct GuideInstructions: Hashable, Codable, Sendable {
        let objective: String
        let beforeStart: [String]
        let segments: [SessionWorkoutCue]
        let finish: [String]
        let stopConditions: [String]
    }

    @MainActor var intent: SessionIntent {
        SessionIntent(
            id: id, sport: sport, title: title, detail: detail,
            guideLine: guideLine, startLabel: startLabel,
            targetDistanceMeters: targetDistanceMeters,
            targetDurationSeconds: targetDurationSeconds,
            allowsCalorieGoal: sport == .run
                && (coachingTarget.map { [SessionCoachingPhase.easy, .recovery].contains($0.phase) } ?? false),
            workoutSteps: steps,
            coachingTarget: coachingTarget,
            workoutReference: SessionWorkoutReference(
                source: "standalone_catalog",
                id: id,
                version: catalogVersion
            ),
            workoutCues: guideInstructions.segments
        )
    }

    // Only catalog-authored prose is localized. IDs, triggers, targets and versions
    // remain untouched, and the persisted response stays in its original language.
    func withCatalogVersion(_ version: Int) -> StandaloneWorkout {
        func text(_ value: String) -> String {
            let curated = NSLocalizedString(value, tableName: "CuratedWorkouts", bundle: .main, value: value, comment: "Curated workout copy")
            return curated == value ? BuiltinWorkoutText.localized(value) : curated
        }
        return StandaloneWorkout(
            id: id, title: text(title), subtitle: text(subtitle),
            durationLabel: text(durationLabel), systemImage: systemImage, sport: sport,
            detail: text(detail), guideLine: text(guideLine), startLabel: text(startLabel),
            targetDistanceMeters: targetDistanceMeters, targetDurationSeconds: targetDurationSeconds,
            steps: steps.map {
                SessionIntentStep(
                    id: $0.id, label: text($0.label), durationSeconds: $0.durationSeconds,
                    detail: $0.detail.map(text), coachingTarget: $0.coachingTarget,
                    transitionInstruction: $0.transitionInstruction.map(text),
                    transitionLeadSeconds: $0.transitionLeadSeconds,
                    transitionCountdown: $0.transitionCountdown
                )
            },
            coachingTarget: coachingTarget,
            guideInstructions: GuideInstructions(
                objective: text(guideInstructions.objective),
                beforeStart: guideInstructions.beforeStart.map(text),
                segments: guideInstructions.segments.map {
                    SessionWorkoutCue(
                        id: $0.id, trigger: $0.trigger,
                        effort: .init(rpeMin: $0.effort.rpeMin, rpeMax: $0.effort.rpeMax, feel: text($0.effort.feel)),
                        instruction: text($0.instruction), cue: text($0.cue), fallback: text($0.fallback)
                    )
                },
                finish: guideInstructions.finish.map(text),
                stopConditions: guideInstructions.stopConditions.map(text)
            ),
            catalogVersion: version
        )
    }
}

nonisolated struct StandaloneWorkoutCatalogResponse: Codable, Equatable, Sendable {
    let version: Int
    let workouts: [StandaloneWorkout]
}

@MainActor
final class StandaloneWorkoutStore: ObservableObject {
    @Published private(set) var workouts: [StandaloneWorkout] = []
    @Published private(set) var isLoading = true
    @Published private(set) var errorMessage: String?

    private let api: APIClient
    private let defaults: UserDefaults
    private let cacheKey = "standalone_workout_catalog_v1"
    private var catalog: StandaloneWorkoutCatalogResponse?
    private var hasReadCache = false
    private var refreshInFlight = false

    init(api: APIClient? = nil, defaults: UserDefaults = .standard) {
        self.api = api ?? .shared
        self.defaults = defaults
    }

    func refresh() async {
        guard !refreshInFlight else { return }
        refreshInFlight = true
        isLoading = true
        errorMessage = nil
        defer {
            refreshInFlight = false; isLoading = false
        }

        // The initializer must stay cheap: SwiftUI can create the sheet while the
        // user starts dragging. Decode and localize the complete catalog off-main.
        if !hasReadCache {
            let defaults = defaults
            let cacheKey = cacheKey
            do {
                let cached = try await Task.detached(priority: .userInitiated) { () throws -> (StandaloneWorkoutCatalogResponse, [StandaloneWorkout])? in
                    guard let data = defaults.data(forKey: cacheKey) else { return nil }
                    let response = try JSONDecoder().decode(StandaloneWorkoutCatalogResponse.self, from: data)
                    return (response, response.workouts.map { $0.withCatalogVersion(response.version) })
                }.value
                try Task.checkCancellation()
                if let (response, localized) = cached {
                    catalog = response
                    workouts = localized
                }
            } catch {
                guard !Task.isCancelled else { return }
                ActivityDiagnosticLog.error(.persistence, "standalone_catalog_cache_read_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
            hasReadCache = true
        }

        do {
            try Task.checkCancellation()
            let response = try await api.fetchStandaloneWorkouts()
            try Task.checkCancellation()
            // A normal refresh returns the same catalog. Avoid relocalizing and
            // invalidating all visible rows during an in-progress scroll.
            guard response != catalog else {
                return
            }
            let prepared = await Task.detached(priority: .userInitiated) {
                (response.workouts.map { $0.withCatalogVersion(response.version) }, Result { try JSONEncoder().encode(response) })
            }.value
            try Task.checkCancellation()
            catalog = response
            if workouts != prepared.0 {
                workouts = prepared.0
            }
            switch prepared.1 {
            case .success(let data): defaults.set(data, forKey: cacheKey)
            case .failure(let error):
                // A cache write failure must not discard a usable fresh catalog.
                ActivityDiagnosticLog.error(.persistence, "standalone_catalog_cache_encode_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            ActivityDiagnosticLog.error(.sync, "standalone_catalog_refresh_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            if workouts.isEmpty {
                errorMessage = String(localized: "Workouts couldn’t be loaded. Check your connection and try again.")
            }
        }
    }
}

struct StandaloneWorkoutPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.outboundTheme) private var theme
    @StateObject private var store: StandaloneWorkoutStore
    @State private var isSavingSelection = false
    let sport: SportType
    var recoveryMaximumSeconds: Int? = nil
    var onUse: ((StandaloneWorkout) async -> Bool)? = nil
    var onClose: (() -> Void)? = nil
    let onSelect: (StandaloneWorkout) -> Void

    init(sport: SportType, recoveryMaximumSeconds: Int? = nil,
         onUse: ((StandaloneWorkout) async -> Bool)? = nil,
         onClose: (() -> Void)? = nil,
         onSelect: @escaping (StandaloneWorkout) -> Void) {
        self.sport = sport
        self.recoveryMaximumSeconds = recoveryMaximumSeconds
        self.onUse = onUse
        self.onClose = onClose
        self.onSelect = onSelect
        _store = StateObject(wrappedValue: StandaloneWorkoutStore())
    }

    private var workouts: [StandaloneWorkout] {
        store.workouts.filter { workout in
            guard workout.sport == sport else { return false }
            guard let maximum = recoveryMaximumSeconds else { return true }
            let seconds = workout.steps.reduce(0) { $0 + $1.durationSeconds }
            return workout.targetDistanceMeters == nil && workout.coachingTarget?.pace == nil && seconds > 0 && seconds <= maximum
                && workout.steps.allSatisfy { $0.coachingTarget?.pace == nil && ![SessionCoachingPhase.work, .open].contains($0.coachingTarget?.phase ?? .easy) }
                && !workout.guideInstructions.segments.isEmpty
                && workout.guideInstructions.segments.allSatisfy { $0.effort.rpeMax <= 3 }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Measure this small catalog up front so offscreen localized
                // card heights cannot change the scroll geometry during a drag.
                VStack(spacing: OutboundSpacing.standard) {
                    Label(sport.displayName, systemImage: sport.systemImage)
                        .font(.headline)
                        .foregroundStyle(theme.accentColor)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(recoveryMaximumSeconds == nil
                        ? String(localized: "Pick one workout and go. No training plan required.")
                        : String(localized: "today.recovery.choice", defaultValue: "Choose a short, very easy recovery workout, or skip today. Your planned workout changes only after you apply your choice."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if store.workouts.isEmpty, store.isLoading {
                        ProgressView("Loading workouts…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, OutboundSpacing.section)
                    } else if let errorMessage = store.errorMessage, store.workouts.isEmpty {
                        ContentUnavailableView {
                            Label("Workouts unavailable", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(errorMessage)
                        } actions: {
                            Button("Try Again") { Task { await store.refresh() } }
                        }
                    } else if workouts.isEmpty {
                        ContentUnavailableView {
                            Label("No curated workouts", systemImage: "sparkles.rectangle.stack")
                        } description: {
                            Text(recoveryMaximumSeconds == nil
                                ? String(localized: "Try another activity type.")
                                : String(localized: "today.recovery.empty", defaultValue: "No recovery workout fits this session. Go back to Change workout to skip today, or cancel to keep your plan."))
                        }
                    } else {
                        ForEach(workouts) { workout in
                            if let onUse {
                                NavigationLink {
                                    StandaloneWorkoutUseView(workout: workout, onUse: { selected in
                                        isSavingSelection = true
                                        defer { isSavingSelection = false }
                                        return await onUse(selected)
                                    })
                                } label: { workoutCard(workout) }.buttonStyle(.plain)
                            } else { workoutButton(workout) }
                        }
                    }
                }
                .padding(.horizontal, OutboundSpacing.screen)
                .padding(.vertical, OutboundSpacing.standard)
            }
            .background(OutboundPalette.background)
            .connectionsToolbar()
            .navigationTitle(String(localized: "library.workouts", defaultValue: "Workouts"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if let onClose { onClose() } else { dismiss() }
                    }.disabled(isSavingSelection)
                }
            }
        }
        .interactiveDismissDisabled(isSavingSelection)
        .task {
            await store.refresh()
        }
    }

    private func workoutButton(_ workout: StandaloneWorkout) -> some View {
        Button {
            onSelect(workout)
        } label: { workoutCard(workout) }
        .buttonStyle(.plain)
        .accessibilityHint("Opens this workout setup")
    }

    private func workoutCard(_ workout: StandaloneWorkout) -> some View {
            OutboundCard {
                HStack(spacing: OutboundSpacing.standard) {
                    Image(systemName: workout.systemImage)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 42, height: 42)
                        .background(OutboundPalette.surface, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(workout.title).font(.headline).foregroundStyle(.primary)
                        Text(workout.durationLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.accentColor)
                        Text(workout.subtitle)
                            .font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }
            }
    }
}

private struct StandaloneWorkoutUseView: View {
    let workout: StandaloneWorkout
    let onUse: (StandaloneWorkout) async -> Bool
    @State private var busy = false
    @State private var failed = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                Text(workout.title).font(.title2.weight(.semibold))
                Text(workout.subtitle).font(.body)
                if let distance = workout.targetDistanceMeters {
                    Text(String(localized: "today.change.estimate_basis", defaultValue: "Time is an estimate at 7 min/km. The workout ends at the selected distance.")).font(.subheadline).foregroundStyle(.secondary)
                    Text(Measurement(value: distance / 1000, unit: UnitLength.kilometers), format: .measurement(width: .abbreviated)).font(.headline)
                }
                Text(workout.detail).font(.body).foregroundStyle(.secondary)
                ForEach(workout.steps) { step in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.label).font(.headline)
                        if step.durationSeconds > 0 { Text(Duration.seconds(step.durationSeconds), format: .time(pattern: .minuteSecond)).font(.body.monospacedDigit()) }
                        if let detail = step.detail { Text(detail).font(.body).foregroundStyle(.secondary) }
                    }
                }
                OutboundPrimaryButton(title: String(localized: "today.edit.use", defaultValue: "Use workout"), systemImage: "checkmark", expands: false) {
                    guard !busy else { return }; failed = false; busy = true
                    Task {
                        failed = !(await onUse(workout)); busy = false
                        if failed { UIAccessibility.post(notification: .announcement,
                            argument: String(localized: "today.change.failed", defaultValue: "Could not save. Your changes are kept. Try again, or reopen Change workout to refresh.")) }
                    }
                }.disabled(busy).accessibilityIdentifier("todayEditUseWorkout")
                if busy { ProgressView(String(localized: "today.edit.saving", defaultValue: "Saving…")).accessibilityIdentifier("todayEditUseSaving") }
            }.padding(OutboundSpacing.screen).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(OutboundPalette.background)
        .connectionsToolbar()
        .navigationTitle(String(localized: "today.change.workout_details", defaultValue: "Workout details"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .interactiveDismissDisabled(busy)
        .overlay(alignment: .top) {
            if failed {
                Text(String(localized: "today.change.failed", defaultValue: "Could not save. Your changes are kept. Try again, or reopen Change workout to refresh."))
                    .font(.body).padding(OutboundSpacing.standard)
                    .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.card))
                    .padding(OutboundSpacing.screen).allowsHitTesting(false).accessibilityIdentifier("todayEditUseFailure")
            }
        }
        .task(id: failed) {
            guard failed else { return }; try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }; failed = false
        }
    }
}
