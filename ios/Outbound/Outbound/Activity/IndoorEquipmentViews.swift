import AVFoundation
import Combine
import MapKit
import PhotosUI
import SwiftUI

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

struct IndoorReviewActions: View {
    @ObservedObject var draft: IndoorActivityDraft
    let type: ActivityType
    let summary: ActivitySummary
    let energy: Int?
    @Environment(\.analyticsManager) private var analytics
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @State private var showsManual = false
    @State private var showsScan = false
    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(String(localized: "indoor.totals.title", defaultValue: "Equipment totals")).outboundTextStyle(.sectionHeading)
            Text(String(localized: "indoor.totals.hint", defaultValue: "Review distance, workout time and calories before saving.")).outboundTextStyle(.supporting).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack { if IndoorEquipmentType(activityType: type) != nil { scanButton }; manualButton }
                VStack(alignment: .leading) { if IndoorEquipmentType(activityType: type) != nil { scanButton }; manualButton }
            }
            if !draft.corrections.editedFields.isEmpty {
                Text(String(localized: "indoor.totals.applied", defaultValue: "Your corrected totals will be saved.")).outboundTextStyle(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, OutboundSpacing.screen).padding(.vertical, OutboundSpacing.standard)
        .sheet(isPresented: $showsManual) { IndoorTotalsEditorView(draft: draft, type: IndoorEquipmentType(activityType: type), summary: summary, energy: energy, unitSystem: measurementPreferences.unitSystem, startsWithCamera: false) }
        .sheet(isPresented: $showsScan) {
            if let equipment = IndoorEquipmentType(activityType: type) { IndoorTotalsEditorView(draft: draft, type: equipment, summary: summary, energy: energy, unitSystem: measurementPreferences.unitSystem, startsWithCamera: true) }
        }
    }
    private var scanButton: some View {
        Button { showsScan = true; track("indoor_equipment_scan", "opened") } label: {
            Label(String(localized: "indoor.scan.action", defaultValue: "Scan equipment screen"), systemImage: "viewfinder").outboundTapTarget()
        }.buttonStyle(OutboundButtonStyle(.secondary))
    }
    private var manualButton: some View {
        Button { showsManual = true; track("indoor_totals_manual", "opened") } label: {
            Label(String(localized: "indoor.manual.action", defaultValue: "Enter manually"), systemImage: "pencil").outboundTapTarget()
        }.buttonStyle(OutboundButtonStyle(.secondary))
    }
    private func track(_ feature: String, _ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string(feature), .result: .string(result)])) }
    }
}

private struct IndoorTotalsEditorView: View {
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var connectivity: ConnectivityStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    let draft: IndoorActivityDraft
    let type: IndoorEquipmentType?
    private let startedWithCamera: Bool
    @StateObject private var editor: IndoorTotalsEditorModel
    @StateObject private var scan = EquipmentScanModel()
    @State private var showsCamera: Bool
    @State private var photo: PhotosPickerItem?
    @State private var showsLibraryPicker = false
    @State private var selectionGeneration = UUID()
    @State private var isActive = true
    #if DEBUG
    @State private var startedFixture = false
    #endif
    @FocusState private var focusedField: Field?
    private enum Field { case distance, duration, calories }

    init(draft: IndoorActivityDraft, type: IndoorEquipmentType?, summary: ActivitySummary, energy: Int?, unitSystem: MeasurementUnitSystem, startsWithCamera: Bool) {
        self.draft = draft; self.type = type; startedWithCamera = startsWithCamera
        _showsCamera = State(initialValue: startsWithCamera)
        _editor = StateObject(wrappedValue: IndoorTotalsEditorModel(summary: summary, energy: energy, unitSystem: unitSystem))
    }
    var body: some View {
        VStack(spacing: 0) {
            if showsCamera {
                EquipmentCameraView(onLibrary: { showsLibraryPicker = true }, onCapture: receive, onCancel: {
                    if scan.image == nil { track("cancelled"); close() } else { showsCamera = false }
                })
            } else {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: OutboundSpacing.screen) {
                            if let image = scan.image { photoPreview(image) }
                            totalsCard
                        }.padding(OutboundSpacing.screen)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .navigationTitle(String(localized: "indoor.editor.title", defaultValue: "Workout totals"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(String(localized: "common.cancel", defaultValue: "Cancel")) { track("cancelled"); close() }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(localized: "common.done", defaultValue: "Done")) {
                                focusedField = nil; editor.apply(to: draft); track("applied"); close()
                            }
                            .disabled(!editor.valid)
                            .accessibilityIdentifier("indoorTotalsDone")
                        }
                    }
                }
            }
        }
        .task {
            #if DEBUG
            if DebugIndoorTotalsFixture.enabled, !startedFixture {
                startedFixture = true
                if !["manual", "camera"].contains(DebugIndoorTotalsFixture.scenario) { receive(DebugIndoorTotalsFixture.image) }
            }
            #endif
        }
        .photosPicker(isPresented: $showsLibraryPicker, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard isActive, editor.isCurrentAccount, let item else { return }
            selectionGeneration = UUID(); let ticket = selectionGeneration
            scan.invalidateImageSelection()
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw URLError(.cannotDecodeContentData) }
                    let image = try await Task.detached(priority: .userInitiated) { try EquipmentImageProcessor.load(data) }.value
                    guard isActive, selectionGeneration == ticket else { return }
                    receive(image); track("library_selected")
                } catch {
                    guard isActive, selectionGeneration == ticket else { return }
                    ActivityDiagnosticLog.error(.lifecycle, "equipment_photo_load_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                    scan.toast = String(localized: "indoor.photo.failed", defaultValue: "Couldn’t open this photo. Choose another photo or enter totals manually.")
                }
            }
        }
        .onChange(of: scan.result?.requestId) { _, value in
            if value != nil, let result = scan.result { editor.accept(result, source: scan.resultSource); track("reviewed") }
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
            // Native PhotosPicker may cover this sheet full-screen. Its coverage
            // is not an editor dismissal and must not revoke the selected photo.
            guard !showsLibraryPicker else { return }
            isActive = false; selectionGeneration = UUID(); scan.cancel()
        }
        .overlay(alignment: .bottom) {
            if let toast = scan.toast {
                Text(toast).outboundTextStyle(.supporting).padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                    .padding().allowsHitTesting(false).accessibilityAddTraits(.updatesFrequently)
            }
        }
        .task(id: scan.toast) {
            guard scan.toast != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            scan.toast = nil
        }
    }
    private var totalsCard: some View {
        OutboundCard {
            VStack(alignment: .leading, spacing: OutboundSpacing.screen) {
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(String(localized: "indoor.metric.distance", defaultValue: "Distance")).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    HStack {
                        TextField(String(localized: "indoor.metric.distance", defaultValue: "Distance"), text: Binding(get: { editor.distance }, set: editor.editDistance))
                            .keyboardType(.decimalPad).focused($focusedField, equals: .distance).outboundTextStyle(.metric)
                            .accessibilityLabel(String(localized: "indoor.metric.distance", defaultValue: "Distance"))
                        Picker(String(localized: "indoor.distance.unit", defaultValue: "Distance unit"), selection: Binding(get: { editor.unit }, set: editor.editUnit)) {
                            if editor.unit.isEmpty { Text(String(localized: "indoor.unit.confirm", defaultValue: "Confirm unit")).tag("") }
                            Text("km").tag("km"); Text("mi").tag("mi"); Text("m").tag("m")
                        }.pickerStyle(.menu).fixedSize(horizontal: false, vertical: true)
                    }
                    if editor.distanceNeedsReview { reviewHint }
                }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(String(localized: "indoor.metric.duration", defaultValue: "Workout time")).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    TextField(String(localized: "indoor.duration.input", defaultValue: "Minutes:seconds or hours:minutes:seconds"), text: Binding(get: { editor.duration }, set: editor.editDuration))
                        .keyboardType(.numbersAndPunctuation).focused($focusedField, equals: .duration).outboundTextStyle(.metric)
                        .accessibilityLabel(String(localized: "indoor.metric.duration", defaultValue: "Workout time"))
                        .accessibilityHint(String(localized: "indoor.duration.input", defaultValue: "Minutes:seconds or hours:minutes:seconds"))
                    if editor.durationNeedsReview { reviewHint }
                }
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                    Text(String(localized: "indoor.calories.label", defaultValue: "Calories")).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    HStack {
                        TextField(String(localized: "indoor.metric.calories", defaultValue: "Calories (kcal)"), text: Binding(get: { editor.calories }, set: editor.editCalories))
                            .keyboardType(.numberPad).focused($focusedField, equals: .calories).outboundTextStyle(.metric)
                            .accessibilityLabel(String(localized: "indoor.metric.calories", defaultValue: "Calories (kcal)"))
                        Text(String(localized: "indoor.calories.unit", defaultValue: "kcal")).outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    }
                    if editor.caloriesNeedsReview { reviewHint }
                }
            }
        }
    }
    private var reviewHint: some View {
        Text(String(localized: "indoor.scan.check", defaultValue: "Needs your review")).outboundTextStyle(.caption).foregroundStyle(.secondary)
    }
    private func photoPreview(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: 260)
            .accessibilityLabel(String(localized: "indoor.scan.preview", defaultValue: "Equipment screen preview"))
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: OutboundRadius.card))
            .overlay {
                if scan.isLoading {
                    VStack(spacing: OutboundSpacing.compact) {
                        ProgressView()
                        Text(scan.stage.label).outboundTextStyle(.supporting).multilineTextAlignment(.center)
                        Button { selectionGeneration = UUID(); scan.cancel(); track("cancelled") } label: {
                            Image(systemName: "xmark").outboundTapTarget()
                        }.accessibilityLabel(String(localized: "indoor.scan.cancel_read", defaultValue: "Cancel reading"))
                    }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
                } else if scan.result == nil {
                    Button { read(retry: true) } label: {
                        Label(String(localized: "common.retry", defaultValue: "Retry"), systemImage: "arrow.clockwise").outboundTapTarget()
                    }.buttonStyle(OutboundButtonStyle(.secondary))
                }
            }
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button(String(localized: "indoor.scan.retake", defaultValue: "Retake photo"), systemImage: "camera") { retake() }
                    Button(String(localized: "indoor.scan.library", defaultValue: "Choose photo"), systemImage: "photo") { showsLibraryPicker = true }
                } label: {
                    Image(systemName: "camera.rotate").padding(OutboundSpacing.compact)
                        .background(.regularMaterial, in: Circle()).outboundTapTarget()
                }
                .accessibilityLabel(String(localized: "indoor.scan.photo_actions", defaultValue: "Photo options"))
                .padding(OutboundSpacing.compact)
            }
    }
    private func receive(_ image: UIImage) {
        guard isActive, editor.isCurrentAccount else { return }
        selectionGeneration = UUID(); photo = nil; showsCamera = false
        scan.select(image); read(retry: false)
    }
    private func read(retry: Bool) {
        guard isActive, editor.isCurrentAccount, let type else { return }
        editor.beginAttempt(); scan.scan(type: type, connectivity: connectivity)
        track(retry ? "retried" : "auto_submitted")
    }
    private func retake() {
        focusedField = nil; selectionGeneration = UUID(); photo = nil; scan.cancel(); showsCamera = true; track("camera_opened")
    }
    private func close() { isActive = false; selectionGeneration = UUID(); scan.cancel(); dismiss() }
    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string(startedWithCamera ? "indoor_equipment_scan" : "indoor_totals_manual"), .result: .string(result)])) }
    }
}

private struct EquipmentCameraView: View {
    let onLibrary: () -> Void
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void
    @StateObject private var camera = CameraController(initialPosition: .back)
    @State private var capturing = false
    @State private var failed = false
    @State private var isActive = true
    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(spacing: OutboundSpacing.screen) {
                Text(String(localized: "indoor.scan.guide", defaultValue: "Fit the equipment screen inside the square.")).outboundTextStyle(.supporting)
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
                    Button { capture() } label: {
                        Label(String(localized: "indoor.scan.capture", defaultValue: "Capture screen"), systemImage: "camera.fill").outboundTapTarget()
                    }.buttonStyle(OutboundButtonStyle(.primary)).disabled(capturing)
                } else if camera.authorizationStatus == .denied || camera.authorizationStatus == .restricted {
                    Text(String(localized: "indoor.scan.permission", defaultValue: "Allow camera access in Settings, or choose a photo.")).outboundTextStyle(.body)
                    if let settings = URL(string: UIApplication.openSettingsURLString) { Link(String(localized: "common.settings", defaultValue: "Settings"), destination: settings).buttonStyle(OutboundButtonStyle(.secondary)) }
                } else { ProgressView() }
            }
            .padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "indoor.scan.camera", defaultValue: "Take photo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "common.cancel", defaultValue: "Cancel"), action: onCancel) }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onLibrary) {
                        Image(systemName: "photo").outboundTapTarget()
                    }.disabled(capturing).accessibilityLabel(String(localized: "indoor.scan.library", defaultValue: "Choose photo"))
                }
            }
            .onAppear { isActive = true; camera.start() }.onDisappear { isActive = false; camera.stop() }
            .overlay(alignment: .bottom) {
                if failed { Text(String(localized: "indoor.photo.failed", defaultValue: "Couldn’t open this photo. Choose another photo or enter totals manually.")).padding().background(.regularMaterial).padding() }
            }
            .task(id: failed) { guard failed else { return }; do { try await Task.sleep(for: .seconds(4)) } catch { return }; failed = false }
        }
    }
    private func capture() {
        capturing = true
        camera.capturePhoto(portraitScan: true) { image in
            Task { @MainActor in
                do {
                    guard let image else { throw URLError(.cannotDecodeContentData) }
                    let jpeg = try await Task.detached(priority: .userInitiated) { try EquipmentImageProcessor.jpeg(image, square: true) }.value
                    guard let cropped = UIImage(data: jpeg) else { throw URLError(.cannotDecodeContentData) }
                    guard isActive else { return }
                    onCapture(cropped)
                } catch {
                    ActivityDiagnosticLog.error(.lifecycle, "equipment_camera_capture_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                    failed = true
                }
                capturing = false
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
    init() {
        let draft = IndoorActivityDraft()
        draft.configure(id: UUID(), summary: DebugIndoorTotalsFixture.summary, isIndoor: true)
        _draft = StateObject(wrappedValue: draft)
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: OutboundSpacing.screen) {
                Text("Indoor totals UI fixture")
                Button("Open totals") { editorPresented = true }.buttonStyle(OutboundButtonStyle(.primary))
                Text("Applied fields: " + draft.corrections.editedFields.joined(separator: ", "))
                if let value = draft.corrections.distance { Text("Distance: \(value.value) · \(value.source.rawValue)") }
                if let value = draft.corrections.duration { Text("Time: \(value.value) · \(value.source.rawValue)") }
                if let value = draft.corrections.calories { Text("Calories: \(value.value) · \(value.source.rawValue)") }
            }.padding()
                .sheet(isPresented: $editorPresented) {
                    IndoorTotalsEditorView(draft: draft, type: .treadmill,
                        summary: draft.effectiveSummary(DebugIndoorTotalsFixture.summary, type: .running),
                        energy: draft.energy(summary: DebugIndoorTotalsFixture.summary, type: .running, weight: 70),
                        unitSystem: measurementPreferences.unitSystem, startsWithCamera: DebugIndoorTotalsFixture.scenario == "camera")
                }
        }
    }
}
#endif
