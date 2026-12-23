import AVFoundation
import Combine
import MapKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct IndoorWorkoutLocationMap: View {
    let location: IndoorWorkoutLocation
    @State private var position: MapCameraPosition = .automatic
    private var region: MKCoordinateRegion { MKCoordinateRegion(center: location.coordinate, latitudinalMeters: location.mapSpanMeters, longitudinalMeters: location.mapSpanMeters) }
    var body: some View {
        Map(position: $position) {
            Annotation(String(localized: "indoor.location", defaultValue: "Workout location"), coordinate: location.coordinate) {
                Image(systemName: "mappin.circle.fill").font(.title).foregroundStyle(.primary).padding(6).background(.regularMaterial, in: Circle())
            }
        }
        .mapControls { MapScaleView() }
        .overlay(alignment: .topTrailing) {
            Button { position = .region(region) } label: {
                Image(systemName: "arrow.counterclockwise").padding(OutboundSpacing.compact).outboundTapTarget()
            }.buttonStyle(OutboundButtonStyle(.secondary))
                .accessibilityLabel(String(localized: "indoor.location.recenter", defaultValue: "Recenter workout location"))
                .padding(OutboundSpacing.standard)
        }
        .onAppear { position = .region(region) }
        .accessibilityLabel(String(localized: "indoor.location", defaultValue: "Workout location"))
    }
}

struct IndoorWorkoutDetails<AdditionalMetrics: View>: View {
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var connectivity: ConnectivityStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.analyticsManager) private var analytics
    @AppStorage("indoor_distance_unit_v1") private var preferredDistanceUnit: IndoorTotalsEditorModel.DistanceUnit?
    let draft: IndoorActivityDraft
    let type: IndoorEquipmentType?
    @Binding var isEditing: Bool
    let additionalMetrics: AdditionalMetrics
    let onAddWeight: (() -> Void)?
    @State private var scanSession = false
    @State private var keepsEquipmentPhoto = false
    @StateObject private var editor: IndoorTotalsEditorModel
    @StateObject private var scan = EquipmentScanModel()
    @State private var photoRequest: EquipmentPhotoRequest?
    private var showsPhotoFlow: Bool { photoRequest != nil }
    @State private var isActive = true
    #if DEBUG
    @State private var startedFixture = false
    #endif
    @FocusState private var focusedField: Field?
    private enum Field { case distance, duration, calories, elevation }

    init(draft: IndoorActivityDraft, type: IndoorEquipmentType?, summary: ActivitySummary, energy: Int?, unitSystem: MeasurementUnitSystem, isEditing: Binding<Bool>, onAddWeight: (() -> Void)? = nil, @ViewBuilder additionalMetrics: () -> AdditionalMetrics) {
        self.draft = draft; self.type = type; self.summary = summary; self.energy = energy; self.unitSystem = unitSystem
        _isEditing = isEditing; self.additionalMetrics = additionalMetrics(); self.onAddWeight = onAddWeight
        _editor = StateObject(wrappedValue: IndoorTotalsEditorModel(summary: summary, energy: energy, unitSystem: unitSystem))
    }
    private let summary: ActivitySummary
    private let energy: Int?
    private let unitSystem: MeasurementUnitSystem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(); editActions }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact / 2) { title; editActions }
            }
            totalsCard.padding(.top, OutboundSpacing.standard / 2)
            if isEditing, authStore.user != nil, retainedPhotoCandidate != nil,
               editor.hasChanges || !draft.corrections.editedFields.isEmpty {
                Toggle(String(localized: "equipment.photo.keep", defaultValue: "Keep photo with correction"), isOn: $keepsEquipmentPhoto)
                    .outboundTextStyle(.body)
                    .padding(.top, OutboundSpacing.standard)
            } else if !isEditing, draft.equipmentPhoto != nil, authStore.user != nil {
                Label(String(localized: "equipment.photo.selected", defaultValue: "Equipment photo selected"), systemImage: "photo")
                    .outboundTextStyle(.supporting)
                    .foregroundStyle(.secondary)
                    .padding(.top, OutboundSpacing.standard)
            }
        }
        .padding(.horizontal, OutboundSpacing.screen)
        .padding(.top, OutboundSpacing.screen)
        .scrollDismissesKeyboard(.interactively)
        .outboundInputBoundary(isActive: !showsPhotoFlow)
        .modifier(EquipmentPhotoPresentation(
            request: photoRequest,
            scan: scan,
            onReceive: { request, image in
                guard photoRequest?.id == request.id, isActive, isEditing, editor.isCurrentAccount else { return }
                scan.select(image)
                editor.beginAttempt()
                scan.scan(type: request.equipment, connectivity: connectivity)
                track("auto_submitted")
            },
            onSuccess: { request, result, source in
                guard photoRequest?.id == request.id, isActive, isEditing, editor.isCurrentAccount else { return }
                editor.accept(result, source: source); track("reviewed")
                keepsEquipmentPhoto = false
                photoRequest = nil
            },
            onClose: { request in
                guard photoRequest?.id == request.id else { return }
                scan.clear(); photoRequest = nil; track("cancelled"); track("manual_opened")
            },
            track: track
        ))
        .task {
            #if DEBUG
            if DebugIndoorTotalsFixture.enabled, !startedFixture {
                startedFixture = true
                if isEditing { resetEditor() }
                if !["manual", "menu"].contains(DebugIndoorTotalsFixture.scenario) { presentPhotoFlow(.camera) }
            }
            #endif
        }
        .onChange(of: scan.networkQuality) { _, quality in track("network_" + quality.rawValue) }
        .onChange(of: scan.resultSource) { _, source in
            if let source { track(source == .onDevice ? "on_device_result" : "cloud_result") }
        }
        .onChange(of: scan.stage) { _, stage in
            if !stage.label.isEmpty { UIAccessibility.post(notification: .announcement, argument: stage.label) }
        }
        .onChange(of: scan.toast) { _, value in if value != nil { track("failed") } }
        .onChange(of: scan.needsManualEntry) { _, needed in if needed { track("manual_fallback") } }
        .onChange(of: authStore.user?.id) { _, _ in close() }
        .onDisappear {
            // The photo flow owns native picker coverage and remains part of
            // this temporary editor, rather than dismissing the review.
            guard !showsPhotoFlow else { return }
            isActive = false; scan.cancel()
        }
    }
    private var title: some View {
        Text(String(localized: "summary.workout_details", defaultValue: "Workout details")).font(.title3.weight(.semibold))
    }
    private var editActions: some View {
        HStack(spacing: OutboundSpacing.compact / 2) {
            if isEditing {
                Button { track("cancelled"); endEditing() } label: {
                    Image(systemName: "xmark").outboundTapTarget()
                }.buttonStyle(OutboundButtonStyle(.secondary, compact: true))
                    .accessibilityLabel(String(localized: "indoor.edits.cancel", defaultValue: "Cancel workout detail edits"))
                Button(action: applyEdits) {
                    Image(systemName: "checkmark").outboundTapTarget()
                }.buttonStyle(OutboundButtonStyle(.primary, compact: true))
                    .disabled(!editor.valid || showsPhotoFlow || scan.isLoading)
                    .accessibilityLabel(String(localized: "indoor.edits.done", defaultValue: "Apply workout detail edits"))
                    .accessibilityIdentifier("indoorTotalsDone")
            } else {
                StableActionMenu(
                    accessibilityLabel: String(localized: "indoor.edits.options", defaultValue: "Edit workout details"),
                    items: editMenuItems,
                    onAction: { action in
                        switch action {
                        case "manual": beginEditing(scan: false)
                        case "camera": presentPhotoFlow(.camera)
                        case "library": presentPhotoFlow(.library)
                        default: break
                        }
                    }
                ) {
                    Text(String(localized: "common.edit", defaultValue: "Edit")).outboundTapTarget()
                }.buttonStyle(OutboundButtonStyle(.secondary, compact: true))
            }
        }.outboundTextStyle(.compactButton)
    }
    private var editMenuItems: [StableLaunchMenuItem] {
        var items = [StableLaunchMenuItem(id: "manual",
            title: String(localized: "indoor.edits.manual", defaultValue: "Edit manually"), symbol: "pencil")]
        if type != nil {
            items.append(.init(id: "camera", title: String(localized: "indoor.scan.take_photo", defaultValue: "Take photo"), symbol: "camera"))
            items.append(.init(id: "library", title: String(localized: "indoor.scan.library", defaultValue: "Choose photo"), symbol: "photo"))
        }
        return items
    }
    private func presentPhotoFlow(_ source: EquipmentPhotoSource) {
        guard let type, !showsPhotoFlow else { return }
        beginEditing(scan: true); focusedField = nil
        scan.clear(); photoRequest = EquipmentPhotoRequest(source: source, equipment: type)
        track(source == .camera ? "camera_opened" : "library_opened")
    }
    private var totalsCard: some View {
        LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize || (isEditing && editor.distanceUnitNeedsReview) ? [GridItem(.flexible(), alignment: .topLeading)] : [GridItem(.adaptive(minimum: isEditing ? 160 : 110), spacing: OutboundSpacing.compact / 2, alignment: .topLeading)], alignment: .leading, spacing: OutboundSpacing.standard / 2) {
            metric(String(localized: "indoor.metric.distance", defaultValue: "Distance")) {
                if isEditing {
                    distanceInputLayout {
                        TextField(String(localized: "indoor.metric.distance", defaultValue: "Distance"), text: Binding(get: { editor.distance }, set: editor.editDistance))
                            .keyboardType(.decimalPad).outboundInputFocus($focusedField, equals: .distance).font(.title2.weight(.semibold).monospacedDigit())
                            .textFieldStyle(.roundedBorder).frame(minWidth: 80, minHeight: 44).layoutPriority(1)
                            .accessibilityLabel(String(localized: "indoor.metric.distance", defaultValue: "Distance"))
                        distanceUnitMenu
                    }
                    if editor.distanceUnitNeedsReview {
                        Text(String(localized: "indoor.distance.unit.review", defaultValue: "Check the distance unit before applying."))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if editor.distanceNeedsReview {
                        reviewHint
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: OutboundSpacing.compact / 2) {
                        Text(unitSystem.distanceValueString(meters: summary.distanceM)).font(.title2.weight(.semibold).monospacedDigit())
                        Text(unitSystem.distanceUnit).font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            metric(String(localized: "indoor.metric.duration", defaultValue: "Workout time")) {
                if isEditing {
                    TextField(String(localized: "indoor.duration.input", defaultValue: "Minutes:seconds or hours:minutes:seconds"), text: Binding(get: { editor.duration }, set: editor.editDuration))
                        .keyboardType(.numbersAndPunctuation).outboundInputFocus($focusedField, equals: .duration).font(.title2.weight(.semibold).monospacedDigit())
                        .textFieldStyle(.roundedBorder).frame(minHeight: 44)
                        .accessibilityLabel(String(localized: "indoor.metric.duration", defaultValue: "Workout time"))
                        .accessibilityHint(String(localized: "indoor.duration.input", defaultValue: "Minutes:seconds or hours:minutes:seconds"))
                    if editor.durationNeedsReview { reviewHint }
                } else { Text(summary.durationSecs.formatted()).font(.title2.weight(.semibold).monospacedDigit()) }
            }
            if !isEditing, energy == nil, let onAddWeight {
                Button(action: onAddWeight) { caloriesMetric.outboundTapTarget() }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "activity.calories.add_weight.hint", defaultValue: "Add your weight to calculate calories"))
            } else {
                caloriesMetric
            }
            if summary.avgPace != nil || (isEditing && editor.previewDistanceMeters > 0) {
                metric(type == .stationaryBike ? String(localized: "activity.metric.avg_speed", defaultValue: "Avg Speed") : String(localized: "summary.stats.avg_pace", defaultValue: "Avg Pace")) {
                    Text(previewPaceOrSpeed).font(.title2.weight(.semibold).monospacedDigit())
                        .frame(minHeight: isEditing ? 44 : nil)
                }
            }
            metric(String(localized: "indoor.metric.elevation", defaultValue: "Elevation gain")) {
                if isEditing {
                    HStack(spacing: OutboundSpacing.compact / 2) {
                        TextField("", text: Binding(get: { editor.elevation }, set: editor.editElevation))
                            .keyboardType(.decimalPad).outboundInputFocus($focusedField, equals: .elevation).font(.title2.weight(.semibold).monospacedDigit())
                            .textFieldStyle(.roundedBorder).frame(minHeight: 44)
                            .accessibilityLabel(String(localized: "indoor.metric.elevation", defaultValue: "Elevation gain"))
                        Text(editor.elevationUnit).font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: OutboundSpacing.compact / 2) {
                        Text(unitSystem.elevationValueString(meters: summary.elevationGainM)).font(.title2.weight(.semibold).monospacedDigit())
                        Text(unitSystem.elevationUnit).font(.footnote).foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine)
                }
            }
            additionalMetrics
        }
    }
    private var caloriesMetric: some View {
        metric(String(localized: "indoor.calories.label", defaultValue: "Calories")) {
            if isEditing {
                HStack(spacing: OutboundSpacing.compact / 2) {
                    TextField("", text: Binding(get: { editor.calories }, set: editor.editCalories))
                        .keyboardType(.numberPad).outboundInputFocus($focusedField, equals: .calories).font(.title2.weight(.semibold).monospacedDigit())
                        .textFieldStyle(.roundedBorder).frame(minHeight: 44)
                        .accessibilityLabel(String(localized: "indoor.metric.calories", defaultValue: "Calories (kcal)"))
                    calorieUnit
                }
                if editor.caloriesNeedsReview { reviewHint }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: OutboundSpacing.compact / 2) {
                    if let energy { Text(WorkoutCalorieEstimator.calorieValue(energy)).font(.title2.weight(.semibold).monospacedDigit()) }
                    else { Text("—").font(.title2.weight(.semibold).monospacedDigit()) }
                    calorieUnit
                }
            }
        }
    }
    private var distanceInputLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: OutboundSpacing.compact / 2))
            : AnyLayout(HStackLayout(spacing: OutboundSpacing.compact / 2))
    }
    private var distanceUnitMenu: some View {
        StableActionMenu(
            accessibilityLabel: String(localized: "indoor.distance.unit", defaultValue: "Distance unit"),
            accessibilityValue: editor.unit.rawValue,
            accessibilityIdentifier: "indoorDistanceUnit",
            preservesItemOrder: true,
            items: IndoorTotalsEditorModel.DistanceUnit.allCases.map { unit in
                .init(id: unit.rawValue, title: unit.rawValue, selected: editor.unit == unit)
            },
            onAction: { value in
                guard isEditing, editor.isCurrentAccount,
                      let unit = IndoorTotalsEditorModel.DistanceUnit(rawValue: value) else { return }
                editor.editUnit(unit)
                if preferredDistanceUnit != unit {
                    preferredDistanceUnit = unit
                    track("distance_unit_changed")
                }
            }
        ) {
            HStack(spacing: OutboundSpacing.compact / 2) {
                Text(editor.unit.rawValue)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }.outboundTapTarget()
        }
        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
    }
    private var calorieUnit: some View {
        Text(String(localized: "indoor.calories.unit", defaultValue: "kcal")).font(.footnote).foregroundStyle(.secondary)
    }
    private var previewPaceOrSpeed: String {
        let meters = isEditing ? editor.previewDistanceMeters : summary.distanceM
        let seconds = isEditing ? editor.previewDurationSeconds : Double(summary.durationSecs)
        if type == .stationaryBike { return unitSystem.speedString(meters: meters, seconds: seconds) }
        return (meters > 0 ? seconds / (meters / 1000) : 0).paceString(for: unitSystem)
    }
    private func metric<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact / 2) {
            Text(label).outboundTextStyle(.body).foregroundStyle(.secondary)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var retainedPhotoCandidate: MeasurementPhoto? { scan.preparedPhoto ?? draft.equipmentPhoto }
    private func resetEditor() {
        editor.reset(summary: summary, energy: energy, unitSystem: unitSystem, preferredDistanceUnit: preferredDistanceUnit)
    }
    private func beginEditing(scan: Bool) {
        if !isEditing {
            resetEditor()
            keepsEquipmentPhoto = draft.equipmentPhoto != nil
            isEditing = true
            scanSession = scan
            track("opened")
        }
        if scan { scanSession = true }
    }
    private func applyEdits() {
        focusedField = nil
        editor.apply(to: draft)
        if authStore.user != nil, keepsEquipmentPhoto, !draft.corrections.editedFields.isEmpty,
           let photo = retainedPhotoCandidate {
            if photo.clientID != draft.equipmentPhoto?.clientID {
                Task { await EquipmentDisplayPhotoStore.track("selected", analytics: analytics) }
            }
            draft.equipmentPhoto = photo
        } else {
            draft.equipmentPhoto = nil
        }
        track("applied")
        if editor.hasElevationChange { trackElevationApplied() }
        endEditing()
    }
    private func endEditing() {
        focusedField = nil; scan.clear(); photoRequest = nil; isEditing = false
    }
    private var reviewHint: some View {
        Text(String(localized: "indoor.scan.check", defaultValue: "Needs your review")).font(.footnote).foregroundStyle(.secondary)
    }
    private func close() {
        isActive = false
        draft.equipmentPhoto = nil
        endEditing()
    }
    private func trackElevationApplied() {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("indoor_elevation_manual"), .result: .string("applied")])) }
    }
    private func track(_ result: String) {
        let feature = scanSession ? "indoor_equipment_scan" : "indoor_totals_manual"
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string(feature), .result: .string(result)])) }
    }
}

/// Read-only cells in the same grid as the corrected workout totals.
struct IndoorReviewMetric: View {
    let label: String
    let value: String
    let unit: String
    var alignsWithInput = false
    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact / 2) {
            Text(label).outboundTextStyle(.body).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: OutboundSpacing.compact / 2) {
                Text(value).font(.title2.weight(.semibold).monospacedDigit())
                if !unit.isEmpty { Text(unit).font(.footnote).foregroundStyle(.secondary) }
            }
            .frame(minHeight: alignsWithInput ? 44 : nil)
            .accessibilityElement(children: .combine)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum EquipmentPhotoSource: String {
    case camera, library
}

struct EquipmentPhotoRequest: Identifiable {
    let id = UUID()
    let source: EquipmentPhotoSource
    let equipment: IndoorEquipmentType
    let account = ActivityAccountBoundary.current
}

/// Presents the chosen source from its editor. A library pick opens the reader only after the native sheet dismisses.
struct EquipmentPhotoPresentation: ViewModifier {
    let request: EquipmentPhotoRequest?
    @ObservedObject var scan: EquipmentScanModel
    let onReceive: (EquipmentPhotoRequest, UIImage) -> Void
    let onSuccess: (EquipmentPhotoRequest, EquipmentScanResponse, EquipmentScanSource?) -> Void
    let onClose: (EquipmentPhotoRequest) -> Void
    let track: (String) -> Void

    @State private var showsLibraryPicker = false
    @State private var librarySelection: NSItemProvider?
    @State private var flow: Flow?

    private struct Flow: Identifiable {
        let request: EquipmentPhotoRequest
        var photo: NSItemProvider?
        var id: UUID { request.id }
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showsLibraryPicker, onDismiss: finishLibrarySelection) {
                if let request {
                    EquipmentLibraryPicker { photo in
                        guard isCurrent(request), showsLibraryPicker else { return }
                        librarySelection = photo
                        showsLibraryPicker = false
                    }
                }
            }
            .fullScreenCover(item: $flow) { flow in
                EquipmentPhotoFlow(scan: scan, initialPhoto: flow.photo, onReceive: { image in
                    guard isCurrent(flow.request) else { return }
                    onReceive(flow.request, image)
                }, onSuccess: { result, source in
                    guard isCurrent(flow.request) else { return }
                    onSuccess(flow.request, result, source)
                }, onClose: {
                    guard isCurrent(flow.request) else { return }
                    onClose(flow.request)
                }, track: track)
            }
            .onChange(of: request?.id, initial: true) { _, _ in
                librarySelection = nil
                guard let request else {
                    showsLibraryPicker = false
                    flow = nil
                    return
                }
                switch request.source {
                case .camera: flow = Flow(request: request)
                case .library: showsLibraryPicker = true
                }
            }
    }

    private func finishLibrarySelection() {
        guard let request, request.source == .library, isCurrent(request) else { return }
        if let librarySelection {
            flow = Flow(request: request, photo: librarySelection)
            self.librarySelection = nil
        } else {
            onClose(request)
        }
    }

    private func isCurrent(_ candidate: EquipmentPhotoRequest) -> Bool {
        request?.id == candidate.id && candidate.account == ActivityAccountBoundary.current
    }
}

/// After acquisition, keeps the selected photo, reading progress and Close together until success or dismissal.
private struct EquipmentPhotoFlow: View {
    @ObservedObject var scan: EquipmentScanModel
    let initialPhoto: NSItemProvider?
    let onReceive: (UIImage) -> Void
    let onSuccess: (EquipmentScanResponse, EquipmentScanSource?) -> Void
    let onClose: () -> Void
    let track: (String) -> Void
    @State private var showsCamera: Bool
    @State private var isImporting: Bool
    @State private var previewImage: UIImage?
    @State private var showsLibraryPicker = false
    @State private var librarySelection: NSItemProvider?
    @State private var photoImport: Progress?
    @State private var isActive = true
    @State private var started = false

    private static var usesFixturePhoto: Bool {
        #if DEBUG
        return DebugIndoorTotalsFixture.enabled && !["manual", "camera", "menu"].contains(DebugIndoorTotalsFixture.scenario)
        #else
        return false
        #endif
    }

    init(scan: EquipmentScanModel, initialPhoto: NSItemProvider?, onReceive: @escaping (UIImage) -> Void,
         onSuccess: @escaping (EquipmentScanResponse, EquipmentScanSource?) -> Void,
         onClose: @escaping () -> Void, track: @escaping (String) -> Void) {
        self.scan = scan
        self.initialPhoto = initialPhoto
        self.onReceive = onReceive
        self.onSuccess = onSuccess
        self.onClose = onClose
        self.track = track
        _showsCamera = State(initialValue: initialPhoto == nil && !Self.usesFixturePhoto)
        _isImporting = State(initialValue: initialPhoto != nil || Self.usesFixturePhoto)
    }

    var body: some View {
        NavigationStack {
            if showsCamera {
                MeasurementCameraView(onLibrary: {
                    showsLibraryPicker = true
                    track("library_opened")
                }, onCapture: { image, _ in receive(image) }, onCancel: close)
            } else {
                readingView
            }
        }
        .interactiveDismissDisabled()
        .sheet(isPresented: $showsLibraryPicker, onDismiss: {
            guard let librarySelection else { return }
            self.librarySelection = nil
            importPhoto(librarySelection)
        }) {
            EquipmentLibraryPicker { photo in
                librarySelection = photo
                showsLibraryPicker = false
            }
        }
        .onChange(of: scan.result?.requestId) { _, value in
            guard isActive, value != nil, let result = scan.result else { return }
            onSuccess(result, scan.resultSource)
        }
        .task {
            guard !started else { return }
            started = true
            if let initialPhoto {
                importPhoto(initialPhoto)
                return
            }
            #if DEBUG
            if Self.usesFixturePhoto { receive(DebugIndoorTotalsFixture.image) }
            #endif
        }
        .onDisappear {
            // Picker coverage is temporary. The underlying camera resumes if the user cancels.
            guard !showsLibraryPicker else { return }
            cancelWork()
        }
        .overlay(alignment: .bottom) {
            if let toast = scan.toast {
                Text(toast).outboundTextStyle(.supporting).padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                    .padding().allowsHitTesting(false).accessibilityAddTraits(.updatesFrequently)
            }
        }
        .onChange(of: scan.toast) { _, value in
            if let value { UIAccessibility.post(notification: .announcement, argument: value) }
        }
        .task(id: scan.toast) {
            guard scan.toast != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            scan.toast = nil
        }
    }

    private var readingView: some View {
        ScrollView {
            VStack(spacing: OutboundSpacing.screen) {
                if let previewImage {
                    Image(uiImage: previewImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 260)
                        .accessibilityLabel(String(localized: "indoor.scan.preview", defaultValue: "Equipment screen preview"))
                }
                if isImporting || scan.isLoading {
                    ProgressView()
                    Text(isImporting
                        ? String(localized: "indoor.scan.preparing", defaultValue: "Preparing photo…")
                        : scan.stage.label).outboundTextStyle(.supporting)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(OutboundSpacing.screen)
        }
        .navigationTitle(String(localized: "indoor.scan.action", defaultValue: "Scan equipment screen"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "common.close", defaultValue: "Close"), action: close)
            }
        }
    }

    private func importPhoto(_ provider: NSItemProvider) {
        guard isActive else { return }
        showsCamera = false
        isImporting = true
        photoImport = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
            let result = Result {
                if let error { throw error }
                guard let data else { throw URLError(.cannotDecodeContentData) }
                return try EquipmentImageProcessor.load(data)
            }
            Task { @MainActor in
                guard isActive else { return }
                photoImport = nil
                isImporting = false
                switch result {
                case .success(let image):
                    receive(image)
                    track("library_selected")
                case .failure(let error):
                    ActivityDiagnosticLog.error(.lifecycle, "equipment_photo_load_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                    scan.toast = String(localized: "indoor.photo.failed", defaultValue: "Couldn’t open this photo. Choose another photo or enter totals manually.")
                }
            }
        }
    }

    private func receive(_ image: UIImage) {
        guard isActive else { return }
        isImporting = false
        showsCamera = false
        previewImage = image
        onReceive(image)
    }

    private func cancelWork() {
        isActive = false
        photoImport?.cancel()
        photoImport = nil
        scan.cancel()
    }

    private func close() {
        cancelWork()
        onClose()
    }
}

private struct EquipmentLibraryPicker: UIViewControllerRepresentable {
    let onSelection: (NSItemProvider?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: PHPickerViewController, context: Context) {
        context.coordinator.onSelection = onSelection
    }

    func makeCoordinator() -> Coordinator { Coordinator(onSelection: onSelection) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        var onSelection: (NSItemProvider?) -> Void

        init(onSelection: @escaping (NSItemProvider?) -> Void) {
            self.onSelection = onSelection
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onSelection(results.first?.itemProvider)
        }
    }
}

struct MeasurementCameraView: View {
    var isScale = false
    var onLibrary: (() -> Void)? = nil
    let onCapture: (UIImage, Data) -> Void
    let onCancel: () -> Void
    @Environment(\.outboundTheme) private var theme
    @StateObject private var camera = CameraController(initialPosition: .back)
    @State private var capturing = false
    @State private var failed = false
    @State private var isActive = true

    var body: some View {
        ScrollView {
            VStack(spacing: OutboundSpacing.screen) {
                Text(isScale
                     ? String(localized: "weight.photo.guide", defaultValue: "Fit the scale reading and unit inside the square.")
                     : String(localized: "indoor.scan.guide", defaultValue: "Fit the equipment screen inside the square.")).outboundTextStyle(.supporting)
                if camera.authorizationStatus == .authorized {
                    EquipmentSquarePreview(session: camera.session)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            Rectangle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
                            EquipmentCaptureCorners().stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                                .padding(0.5)
                        }
                        .accessibilityLabel(String(localized: "indoor.scan.capture_region", defaultValue: "Square photo capture area"))
                    if capturing { ProgressView(String(localized: "indoor.scan.preparing", defaultValue: "Preparing photo…")) }
                    captureControl.disabled(capturing)
                } else if camera.authorizationStatus == .denied || camera.authorizationStatus == .restricted {
                    Text(isScale
                         ? String(localized: "weight.photo.permission", defaultValue: "Allow camera access in Settings to take a scale photo.")
                         : String(localized: "indoor.scan.permission", defaultValue: "Allow camera access in Settings, or choose a photo.")).outboundTextStyle(.body)
                    if let settings = URL(string: UIApplication.openSettingsURLString) { Link(String(localized: "common.settings", defaultValue: "Settings"), destination: settings).buttonStyle(OutboundButtonStyle(.secondary)) }
                } else { ProgressView() }
            }
            .padding(OutboundSpacing.screen)
        }
        .navigationTitle(isScale
                         ? String(localized: "weight.photo.take", defaultValue: "Take scale photo")
                         : String(localized: "indoor.scan.camera", defaultValue: "Take photo"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(String(localized: "common.close", defaultValue: "Close"), action: onCancel) }
            if let onLibrary {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onLibrary) {
                        Image(systemName: "photo").outboundTapTarget()
                    }.disabled(capturing).accessibilityLabel(String(localized: "indoor.scan.library", defaultValue: "Choose photo"))
                }
            }
        }
        .onAppear { isActive = true; camera.start() }.onDisappear { isActive = false; camera.stop() }
        .overlay(alignment: .bottom) {
            if failed {
                Text(isScale
                     ? String(localized: "weight.photo.capture_failed", defaultValue: "Couldn’t take the photo. Try again.")
                     : String(localized: "indoor.photo.failed", defaultValue: "Couldn’t open this photo. Choose another photo or enter totals manually."))
                    .padding().background(.regularMaterial).padding()
            }
        }
        .task(id: failed) { guard failed else { return }; do { try await Task.sleep(for: .seconds(4)) } catch { return }; failed = false }
    }
    @ViewBuilder private var captureControl: some View {
        if isScale {
            Button(action: capture) {
                Circle()
                    .strokeBorder(theme.actionColor, lineWidth: 3)
                    .overlay {
                        Circle()
                            .fill(theme.actionColor)
                            .padding(8)
                    }
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(capturing ? 0.4 : 1)
            .accessibilityLabel(String(localized: "weight.photo.take", defaultValue: "Take scale photo"))
        } else {
            Button(action: capture) {
                Label(String(localized: "indoor.scan.capture", defaultValue: "Capture screen"),
                      systemImage: "camera.fill").outboundTapTarget()
            }
            .buttonStyle(OutboundButtonStyle(.primary))
        }
    }

    private func capture() {
        guard isActive, !capturing else { return }
        capturing = true
        camera.capturePhoto(portraitScan: true) { image in
            Task { @MainActor in
                defer { capturing = false }
                do {
                    guard let image else { throw URLError(.cannotDecodeContentData) }
                    let jpeg = try await EquipmentImageProcessor.prepare(image, square: true, forMeasurement: isScale)
                    guard let cropped = UIImage(data: jpeg) else { throw URLError(.cannotDecodeContentData) }
                    guard isActive else { return }
                    onCapture(cropped, jpeg)
                } catch {
                    if isScale { PrivateMeasurementDiagnostics.failure("scale_photo_capture", error) }
                    else { ActivityDiagnosticLog.error(.lifecycle, "equipment_camera_capture_failed category=\(ActivityDiagnosticLog.errorCategory(error))") }
                    failed = true
                }
            }
        }
    }
}

/// Guides mark the exact square preview/crop boundary without obscuring the display.
private struct EquipmentCaptureCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let length = min(rect.width, rect.height) * 0.07
        var path = Path()
        for (corner, dx, dy) in [
            (CGPoint(x: rect.minX, y: rect.minY), CGFloat(1), CGFloat(1)),
            (CGPoint(x: rect.maxX, y: rect.minY), CGFloat(-1), CGFloat(1)),
            (CGPoint(x: rect.minX, y: rect.maxY), CGFloat(1), CGFloat(-1)),
            (CGPoint(x: rect.maxX, y: rect.maxY), CGFloat(-1), CGFloat(-1))
        ] {
            path.move(to: CGPoint(x: corner.x + dx * length, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * length))
        }
        return path
    }
}

private struct EquipmentSquarePreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> CameraPreviewLayer.PreviewView {
        let view = CameraPreviewLayer.PreviewView()
        view.previewLayer.session = session; view.previewLayer.videoGravity = .resizeAspectFill
        if let connection = view.previewLayer.connection {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported { connection.automaticallyAdjustsVideoMirroring = false; connection.isVideoMirrored = false }
        }
        return view
    }
    func updateUIView(_ view: CameraPreviewLayer.PreviewView, context: Context) {}
}

#if DEBUG
/// Mounts the real editor without navigating or writing an actual activity.
struct DebugIndoorTotalsHarness: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @StateObject private var draft: IndoorActivityDraft
    @State private var editorPresented = true
    @State private var menuEditing = false
    @State private var menuRefresh = 0
    init() {
        let draft = IndoorActivityDraft()
        draft.configure(id: UUID(), summary: DebugIndoorTotalsFixture.summary, isIndoor: true)
        _draft = StateObject(wrappedValue: draft)
        _editorPresented = State(initialValue: DebugIndoorTotalsFixture.scenario != "menu-snapshot")
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: OutboundSpacing.screen) {
                if DebugIndoorTotalsFixture.scenario == "menu-snapshot" {
                    DebugActionMenuSnapshotFixture()
                }
                Text("Indoor totals UI fixture")
                Button("Open totals") { editorPresented = true }.buttonStyle(OutboundButtonStyle(.primary))
                Text("Applied fields: " + draft.corrections.editedFields.joined(separator: ", "))
                if let value = draft.corrections.distance { Text("Distance: \(value.value) · \(value.source.rawValue)") }
                if let value = draft.corrections.duration { Text("Time: \(value.value) · \(value.source.rawValue)") }
                if let value = draft.corrections.calories { Text("Calories: \(value.value) · \(value.source.rawValue)") }
            }.padding()
                .sheet(isPresented: $editorPresented) {
                    IndoorWorkoutDetails(draft: draft, type: .treadmill,
                        summary: draft.effectiveSummary(DebugIndoorTotalsFixture.summary, type: .running),
                        energy: draft.energy(summary: DebugIndoorTotalsFixture.summary, type: .running, weight: 70),
                        unitSystem: measurementPreferences.unitSystem,
                        isEditing: DebugIndoorTotalsFixture.scenario == "menu" ? $menuEditing : $editorPresented) {
                            if DebugIndoorTotalsFixture.scenario == "menu" {
                                Text("Fixture refresh: \(menuRefresh)").accessibilityIdentifier("indoorMenuRefresh")
                            }
                        }
                        .task {
                            guard DebugIndoorTotalsFixture.scenario == "menu" else { return }
                            // Exercise parent invalidation while the real menu remains open.
                            while !Task.isCancelled {
                                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                                menuRefresh += 1
                            }
                        }
                }
        }
    }
}
/// Bounded synthetic coverage for changing snapshots and stale native actions.
private struct DebugActionMenuSnapshotFixture: View {
    @State private var refreshed = false
    @State private var opened = false
    @State private var result = "none"
    var body: some View {
        VStack {
            Text(refreshed ? "Snapshot updated" : "Initial snapshot")
                .accessibilityIdentifier("actionMenuSnapshot")
            Text(result).accessibilityIdentifier("actionMenuResult")
            StableActionMenu(
                accessibilityLabel: "Snapshot actions",
                accessibilityIdentifier: "actionMenuSnapshotAnchor",
                onOpen: {
                    guard !opened else { return }
                    opened = true
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        refreshed = true
                    }
                },
                preservesItemOrder: true,
                items: (refreshed ? [] : [.init(id: "removed", title: "Removed action")]) + [
                    .init(id: "disabled", title: "Disabled action", disabled: refreshed),
                    .init(id: "current", title: refreshed ? "Updated action" : "Original action")
                ],
                onAction: { id in result = "\(id)-\(refreshed ? "latest" : "initial")" }
            ) { Text("Snapshot actions").outboundTapTarget() }
        }
    }
}

#endif
