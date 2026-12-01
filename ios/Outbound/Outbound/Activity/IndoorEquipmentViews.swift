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
        .sheet(isPresented: $showsManual) { IndoorManualTotalsView(draft: draft, summary: summary, energy: energy, unitSystem: measurementPreferences.unitSystem) }
        .sheet(isPresented: $showsScan) {
            if let equipment = IndoorEquipmentType(activityType: type) { EquipmentScanView(draft: draft, type: equipment) }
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

@MainActor private final class IndoorManualTotalsModel: ObservableObject {
    @Published var distance = ""
    @Published var duration = ""
    @Published var calories = ""
    @Published var unit = "km" {
        didSet {
            guard oldValue != unit, let value = number(distance) else { return }
            let meters = value * (oldValue == "km" ? 1000 : oldValue == "mi" ? 1609.344 : 1)
            distance = formatted(meters / (unit == "km" ? 1000 : unit == "mi" ? 1609.344 : 1))
        }
    }
    @Published var useDistance = false
    @Published var useDuration = false
    @Published var useCalories = false
    init(summary: ActivitySummary, energy: Int?, unitSystem: MeasurementUnitSystem) {
        unit = unitSystem == .imperial ? "mi" : "km"
        distance = String(format: "%.2f", locale: Locale.current, summary.distanceM / (unitSystem == .imperial ? 1609.344 : 1000))
        duration = "\(summary.durationSecs / 3600):\(String(format: "%02d", summary.durationSecs / 60 % 60)):\(String(format: "%02d", summary.durationSecs % 60))"
        calories = energy.map(String.init) ?? ""
    }
    private func formatted(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...3))) }
    private func number(_ text: String) -> Double? {
        let formatter = NumberFormatter(); formatter.locale = .current; formatter.numberStyle = .decimal
        return formatter.number(from: text.trimmingCharacters(in: .whitespaces))?.doubleValue
    }
    private var distanceValue: Double? { number(distance).map { $0 * (unit == "km" ? 1000 : unit == "mi" ? 1609.344 : 1) } }
    private var durationValue: Double? {
        let pieces = duration.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(pieces.count), pieces.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let seconds = Double(pieces.last!), let minutes = Double(pieces[pieces.count - 2]), seconds < 60,
              pieces.count == 2 || minutes < 60 else { return nil }
        return (pieces.count == 3 ? (Double(pieces[0]) ?? 0) * 3600 : 0) + minutes * 60 + seconds
    }
    var valid: Bool {
        (useDistance || useDuration || useCalories)
            && (!useDistance || distanceValue.map { $0.isFinite && (0...500000).contains($0) } == true)
            && (!useDuration || durationValue.map { (1...86400).contains($0) } == true)
            && (!useCalories || number(calories).map { $0.isFinite && (0...20000).contains($0) } == true)
    }
    func apply(to draft: IndoorActivityDraft) {
        guard valid else { return }
        draft.edit(distanceM: useDistance ? distanceValue : nil, durationSecs: useDuration ? durationValue : nil, calories: useCalories ? number(calories) : nil, source: .manual)
    }
}

private struct IndoorManualTotalsView: View {
    let draft: IndoorActivityDraft
    @StateObject private var model: IndoorManualTotalsModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    init(draft: IndoorActivityDraft, summary: ActivitySummary, energy: Int?, unitSystem: MeasurementUnitSystem) {
        self.draft = draft; _model = StateObject(wrappedValue: IndoorManualTotalsModel(summary: summary, energy: energy, unitSystem: unitSystem))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(String(localized: "indoor.metric.distance", defaultValue: "Distance"), isOn: $model.useDistance)
                    if model.useDistance {
                        TextField(String(localized: "indoor.metric.distance", defaultValue: "Distance"), text: $model.distance).keyboardType(.decimalPad)
                        Picker(String(localized: "indoor.distance.unit", defaultValue: "Distance unit"), selection: $model.unit) {
                            Text("km").tag("km"); Text("mi").tag("mi"); Text("m").tag("m")
                        }
                    }
                }
                Section {
                    Toggle(String(localized: "indoor.metric.duration", defaultValue: "Workout time"), isOn: $model.useDuration)
                    if model.useDuration {
                        TextField(String(localized: "indoor.duration.format", defaultValue: "Hours:minutes:seconds"), text: $model.duration).keyboardType(.numbersAndPunctuation)
                        Text(String(localized: "indoor.duration.hint", defaultValue: "Use minutes:seconds or hours:minutes:seconds. Recorded start and finish times stay unchanged.")).outboundTextStyle(.caption)
                    }
                }
                Section {
                    Toggle(String(localized: "indoor.metric.calories", defaultValue: "Calories (kcal)"), isOn: $model.useCalories)
                    if model.useCalories { TextField(String(localized: "indoor.metric.calories", defaultValue: "Calories (kcal)"), text: $model.calories).keyboardType(.numberPad) }
                }
            }
            .navigationTitle(String(localized: "indoor.manual.action", defaultValue: "Enter manually"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.apply", defaultValue: "Apply")) {
                        model.apply(to: draft)
                        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("indoor_totals_manual"), .result: .string("applied")])) }
                        dismiss()
                    }.disabled(!model.valid)
                }
            }
        }
    }
}

struct EquipmentScanView: View {
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var connectivity: ConnectivityStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    let draft: IndoorActivityDraft
    let type: IndoorEquipmentType
    @StateObject private var model = EquipmentScanModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    @State private var showsCamera = false
    @State private var photo: PhotosPickerItem?
    @State private var showsManual = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    if let image = model.image {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 280).accessibilityLabel(String(localized: "indoor.scan.preview", defaultValue: "Equipment screen preview"))
                        Button { model.scan(type: type, connectivity: connectivity); track("submitted") } label: {
                            Label(String(localized: "indoor.scan.read", defaultValue: "Read totals"), systemImage: "viewfinder").outboundTapTarget()
                        }.buttonStyle(OutboundButtonStyle(.primary)).disabled(model.isLoading)
                    }
                    if model.isLoading {
                        HStack { ProgressView().accessibilityLabel(model.stage.label); Text(model.stage.label).accessibilityAddTraits(.updatesFrequently) }
                        Button(String(localized: "common.cancel", defaultValue: "Cancel")) { model.cancel(); track("cancelled") }.buttonStyle(OutboundButtonStyle(.secondary))
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { captureButton; libraryButton }
                        VStack(alignment: .leading) { captureButton; libraryButton }
                    }
                    Button(String(localized: "indoor.manual.action", defaultValue: "Enter manually")) {
                        model.cancel(); showsManual = true; track("manual_opened")
                    }.buttonStyle(OutboundButtonStyle(.secondary))
                    if let result = model.result {
                        Text(model.stage.label).outboundTextStyle(.sectionHeading)
                        Text(String(localized: "indoor.scan.review", defaultValue: "Check each suggestion and select the totals you want to apply.")).outboundTextStyle(.supporting)
                        metricToggle(result.metrics.distance, title: String(localized: "indoor.metric.distance", defaultValue: "Distance"), selected: $model.selectedDistance)
                        if result.metrics.distance.isAvailable {
                            Picker(String(localized: "indoor.distance.unit", defaultValue: "Distance unit"), selection: $model.distanceUnit) {
                                Text(String(localized: "indoor.unit.confirm", defaultValue: "Confirm unit")).tag("")
                                Text("km").tag("km"); Text("mi").tag("mi"); Text("m").tag("m")
                            }
                        }
                        metricToggle(result.metrics.duration, title: String(localized: "indoor.metric.duration", defaultValue: "Workout time"), selected: $model.selectedDuration)
                        metricToggle(result.metrics.calories, title: String(localized: "indoor.metric.calories", defaultValue: "Calories (kcal)"), selected: $model.selectedCalories)
                        Button(String(localized: "indoor.scan.apply", defaultValue: "Apply selected totals")) { model.apply(to: draft); track("applied"); dismiss() }
                            .buttonStyle(OutboundButtonStyle(.primary)).disabled(!model.canApply)
                    }
                }.padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "indoor.scan.action", defaultValue: "Scan equipment screen"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "common.close", defaultValue: "Close")) { model.cancel(); dismiss() } } }
            .sheet(isPresented: $showsCamera) { EquipmentCameraView { model.select($0) } }
            .sheet(isPresented: $showsManual) {
                if let summary = draft.originalSummary {
                    let activityType: ActivityType = type == .stationaryBike ? .cycling : .running
                    IndoorManualTotalsView(draft: draft, summary: draft.effectiveSummary(summary, type: activityType),
                        energy: draft.energy(summary: summary, type: activityType, weight: nil), unitSystem: measurementPreferences.unitSystem)
                        .overlay(alignment: .bottom) {
                            if let toast = model.toast { Text(toast).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control)).padding().allowsHitTesting(false) }
                        }
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                model.invalidateImageSelection()
                Task {
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else { throw URLError(.cannotDecodeContentData) }
                        let image = try await Task.detached(priority: .userInitiated) { try EquipmentImageProcessor.load(data) }.value
                        guard photo == item else { return }
                        model.select(image); track("library_selected")
                    } catch {
                        guard photo == item else { return }
                        ActivityDiagnosticLog.error(.lifecycle, "equipment_photo_load_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                        model.toast = String(localized: "indoor.photo.failed", defaultValue: "Couldn’t open this photo. Choose another photo or enter totals manually.")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast = model.toast { Text(toast).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control)).padding().accessibilityAddTraits(.updatesFrequently) }
            }
            .task(id: model.toast) {
                guard model.toast != nil else { return }
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                model.toast = nil
            }
            .onChange(of: authStore.user?.id) { _, _ in model.invalidateImageSelection(); photo = nil }
            .onDisappear { model.cancel(); photo = nil }
            .onChange(of: model.needsManualEntry) { _, needed in
                if needed { showsManual = true; track("manual_fallback") }
            }
            .onChange(of: model.networkQuality) { _, quality in
                track("network_" + quality.rawValue)
            }
            .onChange(of: model.resultSource) { _, source in
                if let source { track(source == .onDevice ? "on_device_result" : "cloud_result") }
            }
            .onChange(of: model.stage) { _, stage in
                guard !stage.label.isEmpty else { return }
                UIAccessibility.post(notification: .announcement, argument: stage.label)
            }
            .onChange(of: model.result?.requestId) { _, value in if value != nil { track("reviewed") } }
            .onChange(of: model.toast) { _, value in if value != nil { track("failed") } }
        }
    }
    private var captureButton: some View {
        Button { photo = nil; model.invalidateImageSelection(); showsCamera = true; track("camera_opened") } label: {
            Label(String(localized: "indoor.scan.camera", defaultValue: "Take photo"), systemImage: "camera").outboundTapTarget()
        }.buttonStyle(OutboundButtonStyle(.secondary))
    }
    private var libraryButton: some View {
        PhotosPicker(selection: $photo, matching: .images) {
            Label(String(localized: "indoor.scan.library", defaultValue: "Choose photo"), systemImage: "photo").outboundTapTarget()
        }.buttonStyle(OutboundButtonStyle(.secondary))
    }
    private func metricToggle(_ metric: EquipmentScanResponse.Metric, title: String, selected: Binding<Bool>) -> some View {
        Toggle(isOn: selected) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).outboundTextStyle(.sectionHeading)
                if metric.isAvailable, let value = metric.value {
                    Text(metric.unit == "s" ? Duration.seconds(value).formatted(.time(pattern: .hourMinuteSecond)) : value.formatted(.number.precision(.fractionLength(0...2))) + " " + (metric.unit ?? "")).outboundTextStyle(.metric)
                    if metric.state == "needs_review" { Text(String(localized: "indoor.scan.check", defaultValue: "Needs your review")).outboundTextStyle(.caption).foregroundStyle(.secondary) }
                } else { Text(String(localized: "indoor.scan.missing", defaultValue: "Not read — enter manually if needed")).outboundTextStyle(.supporting).foregroundStyle(.secondary) }
            }
        }.disabled(!metric.isAvailable)
    }
    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [.feature: .string("indoor_equipment_scan"), .result: .string(result)])) }
    }
}

private struct EquipmentCameraView: View {
    let onCapture: (UIImage) -> Void
    @StateObject private var camera = CameraController(initialPosition: .back)
    @Environment(\.dismiss) private var dismiss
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
                        .overlay(Rectangle().stroke(.white, lineWidth: 2))
                        .padding(OutboundSpacing.screen)
                        .background(.black.opacity(0.7))
                    if capturing { ProgressView(String(localized: "indoor.scan.preparing", defaultValue: "Preparing photo…")) }
                    Button { capture() } label: {
                        Label(String(localized: "indoor.scan.capture", defaultValue: "Capture screen"), systemImage: "camera.fill").outboundTapTarget()
                    }.buttonStyle(OutboundButtonStyle(.primary)).disabled(capturing)
                } else if camera.authorizationStatus == .denied || camera.authorizationStatus == .restricted {
                    Text(String(localized: "indoor.scan.permission", defaultValue: "Allow camera access in Settings, or close this screen and choose a photo.")).outboundTextStyle(.body)
                    if let settings = URL(string: UIApplication.openSettingsURLString) { Link(String(localized: "common.settings", defaultValue: "Settings"), destination: settings).buttonStyle(OutboundButtonStyle(.secondary)) }
                } else { ProgressView() }
            }
            .padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "indoor.scan.camera", defaultValue: "Take photo"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() } } }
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
                    onCapture(cropped); dismiss()
                } catch {
                    ActivityDiagnosticLog.error(.lifecycle, "equipment_camera_capture_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                    failed = true
                }
                capturing = false
            }
        }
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
