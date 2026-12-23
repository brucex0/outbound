import Foundation
import SwiftUI
import UIKit

struct ManualWorkoutDraft: Equatable {
    var activityType: ActivityType?
    var title = ""
    var startedAt = Date()
    var durationMinutes: Int?
    var distanceMeters: Double?
    var isIndoor = false
    var shoeID: UUID?

    var firstMissingField: MissingField? {
        if activityType == nil { return .activityType }
        if durationMinutes == nil { return .duration }
        return nil
    }

    enum MissingField {
        case activityType
        case duration

        var question: String {
            switch self {
            case .activityType:
                return String(localized: "What kind of workout was it—run, ride, walk, hike, or swim?")
            case .duration:
                return String(localized: "How long did the workout take?")
            }
        }
    }
}

struct ManualWorkoutEntryView: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var connectivity: ConnectivityStore
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var gearStore: GearStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences

    @State private var draft: ManualWorkoutDraft
    @State private var totals: ManualWorkoutTotals
    @StateObject private var scan = EquipmentScanModel()
    @State private var photoPresentation: PhotoPresentation?
    @State private var isSaving = false
    @State private var errorMessage: String?

    let onSaved: ((SavedActivity) -> Void)?
    private struct PhotoPresentation: Identifiable {
        let id = UUID()
        let source: EquipmentPhotoSource
        let equipment: IndoorEquipmentType
        let account = ActivityAccountBoundary.current
    }

    init(draft: ManualWorkoutDraft = ManualWorkoutDraft(), onSaved: ((SavedActivity) -> Void)? = nil) {
        var resolved = draft
        resolved.activityType = resolved.activityType ?? .running
        _draft = State(initialValue: resolved)
        _totals = State(initialValue: ManualWorkoutTotals(draft: draft))
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Workout") {
                    Picker("Activity", selection: Binding(
                        get: { draft.activityType ?? .running },
                        set: { draft.activityType = $0 }
                    )) {
                        ForEach(ActivityType.allCases, id: \.self) { type in
                            Text(type.manualEntryTitle).tag(type)
                        }
                    }
                    TextField("Title (optional)", text: $draft.title)
                        .outboundInputFocus($focusedInput, equals: "draft_title")
                        .submitLabel(.next)
                        .inputSubmissionAnalytics(.activityEntry)
                        .onSubmit { focusedInput = "durationText" }
                    DatePicker("Date and time", selection: $draft.startedAt)
                    Toggle("Indoor workout", isOn: $draft.isIndoor)
                }

                Section("Details") {
                    equipmentScanMenu
                    LabeledContent("Duration") {
                        HStack(spacing: 6) {
                            TextField("30", text: Binding(
                                get: { totals.durationText },
                                set: { totals.editDuration($0) }
                            ))
                                .submitLabel(.done)
                                .onSubmit { focusedInput = nil }
                                .outboundInputFocus($focusedInput, equals: "durationText")
                                .keyboardType(totals.usesClockDuration ? .numbersAndPunctuation : .numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: totals.usesClockDuration ? nil : 72)
                                .accessibilityLabel(Text("Duration"))
                                .accessibilityHint(totals.usesClockDuration
                                    ? Text(String(localized: "indoor.duration.input", defaultValue: "Minutes:seconds or hours:minutes:seconds"))
                                    : Text(""))
                            if !totals.usesClockDuration || !totals.durationText.contains(":") {
                                Text("min").foregroundStyle(.secondary)
                            }
                        }
                    }
                    LabeledContent("Distance") {
                        HStack(spacing: 6) {
                            TextField("Optional", text: Binding(
                                get: { totals.distanceText(in: unitSystem) },
                                set: { totals.editDistance($0, in: unitSystem) }
                            ))
                                .submitLabel(.done)
                                .onSubmit { focusedInput = nil }
                                .outboundInputFocus($focusedInput, equals: "distanceText")
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 92)
                                .accessibilityLabel(Text("Distance"))
                            Text(unitSystem.distanceUnit).foregroundStyle(.secondary)
                        }
                    }
                    if draft.activityType == .running, !gearStore.shoes.isEmpty {
                        Picker("Shoes", selection: $draft.shoeID) {
                            Text("None").tag(nil as UUID?)
                            ForEach(gearStore.shoes) { shoe in
                                Text(shoe.displayName).tag(shoe.id as UUID?)
                            }
                        }
                    }
                }

                Section {
                    Text("Manual workouts count toward your progress but do not include a GPS route.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .outboundDismissKeyboardOnOutsideTap(isEnabled: focusedInput != nil) { focusedInput = nil }
            .outboundInputBoundary(isActive: photoPresentation == nil)
            .navigationTitle("Add Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(!isValid || isSaving)
                }
            }
            .overlay { if isSaving { ProgressView().controlSize(.large) } }
            .fullScreenCover(item: $photoPresentation) { presentation in
                EquipmentPhotoFlow(
                    scan: scan,
                    initialSource: presentation.source,
                    onReceive: { image in
                        guard isCurrent(presentation) else { return }
                        scan.select(image)
                        scan.scan(type: presentation.equipment, connectivity: connectivity,
                                  acceptsResult: ManualWorkoutTotals.hasUsableMetrics)
                        trackScan("auto_submitted")
                    },
                    onSuccess: { result, _ in
                        guard isCurrent(presentation) else { return }
                        if totals.acceptScan(result) { trackScan("reviewed") }
                        closePhotoFlow()
                    },
                    onClose: {
                        guard photoPresentation?.id == presentation.id else { return }
                        trackScan("cancelled")
                        closePhotoFlow()
                    },
                    track: trackScan
                )
            }
            .onChange(of: authStore.user?.id) { _, _ in closePhotoFlow() }
            .onChange(of: scan.toast) { _, value in
                if value != nil { trackScan("failed") }
            }
            .onChange(of: scan.needsManualEntry) { _, needed in
                if needed { trackScan("manual_fallback") }
            }
            .onChange(of: scan.stage) { _, stage in
                if !stage.label.isEmpty { UIAccessibility.post(notification: .announcement, argument: stage.label) }
            }
            .alert("Couldn’t save workout", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(errorMessage ?? "") }
        }
    }

    private var unitSystem: MeasurementUnitSystem { measurementPreferences.unitSystem }
    private var isValid: Bool { totals.durationSeconds != nil && totals.distanceMeters(in: unitSystem) != nil }

    private var equipmentScanMenu: some View {
        let label = String(localized: "indoor.scan.action", defaultValue: "Scan equipment screen")
        return StableActionMenu(accessibilityLabel: label, preservesItemOrder: true, items: [
            .init(id: EquipmentPhotoSource.camera.rawValue,
                  title: String(localized: "indoor.scan.take_photo", defaultValue: "Take photo"), symbol: "camera"),
            .init(id: EquipmentPhotoSource.library.rawValue,
                  title: String(localized: "indoor.scan.library", defaultValue: "Choose photo"), symbol: "photo")
        ], onAction: { action in
            guard let source = EquipmentPhotoSource(rawValue: action) else { return }
            openPhotoFlow(source)
        }) {
            Label(label, systemImage: "camera.viewfinder")
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.secondary, compact: true))
        .disabled(isSaving || photoPresentation != nil)
    }

    private func openPhotoFlow(_ source: EquipmentPhotoSource) {
        guard !isSaving, photoPresentation == nil else { return }
        focusedInput = nil
        scan.clear()
        photoPresentation = PhotoPresentation(
            source: source,
            equipment: draft.activityType == .cycling ? .stationaryBike : .treadmill
        )
        trackScan(source == .camera ? "camera_opened" : "library_opened")
    }

    private func isCurrent(_ presentation: PhotoPresentation) -> Bool {
        photoPresentation?.id == presentation.id && presentation.account == ActivityAccountBoundary.current && !isSaving
    }

    private func closePhotoFlow() {
        scan.clear()
        photoPresentation = nil
    }

    private func trackScan(_ result: String) {
        Task {
            await analytics?.track(.init(.featureExposed, properties: [
                .feature: .string("manual_workout_equipment_scan"),
                .result: .string(result)
            ]))
        }
    }

    @MainActor
    private func save() async {
        focusedInput = nil
        guard !isSaving, photoPresentation == nil, let durationSeconds = totals.durationSeconds,
              let distanceM = totals.distanceMeters(in: unitSystem) else { return }
        isSaving = true
        defer { isSaving = false }
        let type = draft.activityType ?? .running
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = title.isEmpty ? type.defaultManualTitle : title
        let gear = draft.shoeID.flatMap { id in
            gearStore.shoes.first(where: { $0.id == id }).map {
                ActivityGearAttachment(shoeID: $0.id, shoeName: $0.displayName)
            }
        }
        let summary = ActivitySummary(
            startedAt: draft.startedAt,
            endedAt: draft.startedAt.addingTimeInterval(TimeInterval(durationSeconds)),
            durationSecs: durationSeconds,
            distanceM: distanceM,
            avgPace: distanceM > 0 ? Double(durationSeconds) / (distanceM / 1_000) : nil,
            trackPoints: []
        )
        do {
            let saved = try await activityStore.save(
                summary: summary,
                photos: [],
                activityType: type,
                reflection: nil,
                title: resolvedTitle,
                source: ActivitySourceMetadata(
                    kind: .manual,
                    displayName: String(localized: "Manual entry"),
                    deviceName: nil,
                    externalID: nil,
                    importedAt: Date()
                ),
                gear: gear,
                manualEdits: ActivityManualEdits(editedAt: Date(), editedFields: ["created-manually"]),
                indoor: ActivityIndoorMetadata(isIndoor: draft.isIndoor, mode: draft.isIndoor ? "manual-indoor" : nil)
            )
            onSaved?(saved)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension ActivityType {
    var manualEntryTitle: String {
        switch self {
        case .running: return String(localized: "Run")
        case .cycling: return String(localized: "Ride")
        case .hiking: return String(localized: "Hike")
        case .walking: return String(localized: "Walk")
        case .swimming: return String(localized: "Swim")
        case .strengthTraining: return String(localized: "plan_builder.activity.strength", defaultValue: "Strength")
        case .mobility: return String(localized: "plan_builder.activity.mobility", defaultValue: "Mobility")
        }
    }

    var defaultManualTitle: String {
        String(localized: "Manual \(manualEntryTitle)")
    }
}
