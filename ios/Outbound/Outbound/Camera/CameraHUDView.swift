import SwiftUI
import AVFoundation
import CoreLocation
import UIKit

// Full-screen camera with an always-available shutter, a right-edge utility
// rail, and a bottom session card that carries live workout status plus guide
// motivation while the session is active.
struct CameraHUDView: View {
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject var measurementPreferences: MeasurementPreferences
    @EnvironmentObject var liveShareStore: LiveShareStore
    @EnvironmentObject var liveGroupStore: LiveGroupStore
    @EnvironmentObject var onboardingStore: OnboardingStore
    @EnvironmentObject var tooltipCoordinator: TooltipCoordinator
    @ObservedObject var recorder: ActivityRecorder
    @ObservedObject var guide: VirtualGuide
    @ObservedObject var musicStore: MusicStore
    let intent: SessionIntent?
    var locationPermissionUnavailable = false
    let capturedPhotoCount: Int
    let lastCapturedPhoto: UIImage?
    @Binding var activePage: SessionPage
    @Binding var isWorkoutPanelExpanded: Bool
    let onStart: () -> Void
    let onPause: () -> Void
    let onResume: () -> Void
    let onFinish: () -> Void
    let onCaptureStateChange: (Bool) -> Void
    let onCapture: (UIImage, PhotoMetadata) -> Void

    @StateObject private var camera = CameraController()
    @State private var showFlash = false
    @State private var optimisticCapturedPhoto: UIImage?
    @State private var showCaptureSuccess = false
    @State private var captureSuccessID = 0
    @State private var flyingCapturedPhoto: UIImage?
    @State private var captureFlightProgress: CGFloat = 1
    @State private var captureFlightID = 0
    @State private var shutterFrame: CGRect = .zero
    @State private var photoStackFrame: CGRect = .zero
    @State private var statusCardHeight: CGFloat = 132
    @State private var isCapturingPhoto = false

    private let coordinateSpaceName = "CameraHUDCoordinateSpace"

    private var displayPhoto: UIImage? { lastCapturedPhoto ?? optimisticCapturedPhoto }

    private var displayPhotoCount: Int {
        if capturedPhotoCount > 0 { return capturedPhotoCount }
        return optimisticCapturedPhoto == nil ? 0 : 1
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                CameraPreviewLayer(session: camera.session)
                    .ignoresSafeArea()

                if showFlash {
                    Color.white.opacity(0.6)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }

                if camera.authorizationStatus == .denied || camera.authorizationStatus == .restricted {
                    cameraPermissionMessage
                }

                ActivityControlSheet(isExpanded: isWorkoutPanelExpanded) {
                    SessionStatusCard(
                        state: recorder.state,
                        locationPermissionUnavailable: locationPermissionUnavailable,
                        isExpanded: $isWorkoutPanelExpanded,
                    expandedHeight: geometry.size.height,
                    intent: intent,
                    companionType: recorder.companionType,
                        elapsedText: recorder.movingSeconds.formatted(),
                        elapsedSeconds: recorder.elapsedSeconds,
                        paceLabel: recorder.activityType == .cycling ? (recorder.state == .paused ? String(localized: "activity.metric.avg_speed", defaultValue: "Avg Speed") : String(localized: "session.metric.speed", defaultValue: "Speed")) : recorder.state == .paused
                            ? String(localized: "session.metric.average_pace", defaultValue: "Avg. pace")
                            : String(localized: "session.metric.pace", defaultValue: "Pace"),
                        paceText: sessionPaceText,
                        distanceText: measurementPreferences.unitSystem.distanceValueString(meters: recorder.distanceMeters),
                        distanceMeters: recorder.distanceMeters,
                        energyKilocalories: estimatedEnergyKilocalories,
                        walkingStepCount: recorder.walkingStepCount,
                        cadenceStepsPerMinute: recorder.currentCadenceStepsPerMinute,
                        distanceLabel: measurementPreferences.unitSystem.distanceLabel,
                        elevationText: measurementPreferences.unitSystem.elevationValueString(meters: recorder.elevationGainMeters),
                        elevationLabel: measurementPreferences.unitSystem.elevationLabel,
                        heartRateText: heartRateDisplayText,
                        guideMessage: guideMessage,
                        musicPlayback: musicStore.playbackForControls,
                        showsMusicDisabledState: musicStore.hasDeveloperTokenError,
                        musicNeedsAttention: musicStore.needsAttention,
                        musicErrorMessage: musicStore.hasDeveloperTokenError ? nil : musicStore.lastErrorMessage,
                        onTogglePlayback: {
                            trackMusicControl(musicStore.playback.isPlaying ? "pause" : "resume")
                            Task { await musicStore.togglePlayback() }
                        },
                        onSkipTrack: {
                            trackMusicControl("skip")
                            Task { await musicStore.skipToNext() }
                        },
                        onStart: onStart,
                        onPause: onPause,
                        onResume: onResume,
                        onFinish: onFinish,
                        isFinishEnabled: !isCapturingPhoto
                    )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                .zIndex(1)

                if !isWorkoutPanelExpanded {
                    VStack {
                        Spacer()

                        HStack {
                            Spacer()

                            rightControlRail
                        }
                        .padding(.trailing, 16)
                        .padding(.bottom, railBottomPadding)
                    }
                }

                if let flyingCapturedPhoto {
                    CaptureFlightThumbnail(
                        image: flyingCapturedPhoto,
                        progress: captureFlightProgress
                    )
                    .position(captureFlightPosition(in: geometry.size))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .coordinateSpace(name: coordinateSpaceName)
        }
        .onPreferenceChange(ShutterFramePreferenceKey.self) { shutterFrame = $0 }
        .onPreferenceChange(PhotoStackFramePreferenceKey.self) { photoStackFrame = $0 }
        .onPreferenceChange(SessionStatusCardHeightPreferenceKey.self) { height in
            if height > 0 {
                statusCardHeight = height
            }
        }
        .onAppear {
            if activePage == .camera {
                camera.start()
            }
        }
        .onChange(of: activePage) { _, page in
            if page == .camera {
                camera.start()
            } else {
                camera.stop()
            }
        }
        .onDisappear { camera.stop() }
    }

    private var guideMessage: String? {
        guard recorder.state != .idle, !guide.lastNudge.isEmpty else { return nil }
        return guide.lastNudge
    }

    private var heartRateDisplayText: String {
        if let bpm = recorder.heartRate {
            guard let zone = recorder.heartRateZone else { return "\(bpm)" }
            return "\(bpm) · " + String(
                format: String(localized: "watch.hr.zone.format", defaultValue: "Zone %d"),
                zone
            )
        }
        return recorder.heartRateSignalState == .unavailable
            ? String(localized: "watch.hr.unavailable", defaultValue: "No signal")
            : String(localized: "watch.hr.waiting", defaultValue: "Waiting")
    }

    private var estimatedEnergyKilocalories: Double? {
        WorkoutCalorieEstimator.liveEnergyKilocalories(
            activityType: intent?.resolvedActivityType ?? .running,
            distanceMeters: recorder.distanceMeters,
            durationSeconds: recorder.elapsedSeconds,
            elevationGainMeters: recorder.elevationGainMeters,
            weightKilograms: onboardingStore.latestWeightKilograms
        )
    }

    private var rightControlRail: some View {
        VStack(spacing: 14) {
            if liveShareStore.isSharing {
                Button {
                    liveShareStore.end()
                } label: {
                    Image(systemName: "location.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(.orange))
                }
                .accessibilityLabel(String(localized: "camera.live_share.stop", defaultValue: "Stop live sharing"))
            }

            if liveGroupStore.isSharing {
                Button {
                    liveGroupStore.leave()
                } label: {
                    Image(systemName: "person.2.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(.blue))
                }
                .accessibilityLabel(String(localized: "camera.group_share.leave", defaultValue: "Leave group sharing"))
            }

            CapturedPhotoStackView(
                image: displayPhoto,
                count: displayPhotoCount,
                isConfirming: showCaptureSuccess
            )
            .readFrame(in: coordinateSpaceName, key: PhotoStackFramePreferenceKey.self)

            Button { camera.flipCamera() } label: {
                Image(systemName: "camera.rotate")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(.black.opacity(0.42)))
            }
            .accessibilityLabel(String(localized: "camera.action.flip", defaultValue: "Flip Camera"))

            Button {
                tooltipCoordinator.dismiss(.swipeToMap, outcome: "opened")
                activePage = .map
            } label: {
                Image(systemName: "map.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(.black.opacity(0.42)))
            }
            .accessibilityLabel(String(localized: "camera.action.show_map", defaultValue: "Show Map"))
            .coordinatedTooltip(
                .swipeToMap,
                isEligible: recorder.state == .paused,
                text: String(localized: "tooltip.swipe_to_map", defaultValue: "Swipe to map"),
                arrowEdge: .trailing
            )

            ShutterButton {
                capturePhoto()
            }
            .disabled(isCapturingPhoto)
            .opacity(isCapturingPhoto ? 0.6 : 1)
            .readFrame(in: coordinateSpaceName, key: ShutterFramePreferenceKey.self)
        }
    }

    private var railBottomPadding: CGFloat {
        max(statusCardHeight + 38, 150)
    }

    private var sessionPaceText: String {
        if recorder.activityType == .cycling {
            if recorder.state == .paused {
                return measurementPreferences.unitSystem.speedString(meters: recorder.distanceMeters, seconds: Double(recorder.movingSeconds))
            }
            guard let pace = recorder.currentPace, pace > 0 else { return "—" }
            return measurementPreferences.unitSystem.speedString(meters: 1000, seconds: pace)
        }
        switch recorder.state {
        case .idle:
            return "--"
        case .active:
            return recorder.currentPace?.paceString(for: measurementPreferences.unitSystem) ?? "--"
        case .paused:
            return recorder.averagePace?.paceString(for: measurementPreferences.unitSystem) ?? "--"
        }
    }

    private var cameraPermissionMessage: some View {
        VStack(spacing: 8) {
            Image(systemName: "camera.fill")
                .font(.largeTitle)
            Text(String(localized: "camera.permission.off.title", defaultValue: "Camera access is off"))
                .font(.headline)
            Text(String(localized: "camera.permission.off.detail", defaultValue: "Enable Camera for Plainstride in Settings to record with the live preview."))
                .font(.caption)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .padding()
        .foregroundStyle(.white)
        .background(.black.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func capturePhoto() {
        guard !isCapturingPhoto else { return }
        isCapturingPhoto = true
        onCaptureStateChange(true)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-OutboundUseSampleCameraPhoto") {
            handleCapturedPhoto(UITestSampleCameraPhoto.make(index: capturedPhotoCount + 1))
            finishPhotoCapture()
            return
        }
        #endif

        camera.capturePhoto { image in
            DispatchQueue.main.async {
                if let image {
                    handleCapturedPhoto(image)
                }
                finishPhotoCapture()
            }
        }
    }

    private func finishPhotoCapture() {
        isCapturingPhoto = false
        onCaptureStateChange(false)
    }

    private func handleCapturedPhoto(_ image: UIImage) {
        optimisticCapturedPhoto = image
        startCaptureFlight(with: image)

        withAnimation(.easeOut(duration: 0.1)) { showFlash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            withAnimation { showFlash = false }
        }

        withAnimation(.spring(response: 0.28, dampingFraction: 0.58)) {
            captureSuccessID += 1
            showCaptureSuccess = true
        }
        let successID = captureSuccessID
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            guard successID == captureSuccessID else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                showCaptureSuccess = false
            }
        }

        let meta = PhotoMetadata(
            takenAt: Date(),
            paceAtShot: recorder.currentPace,
            hrAtShot: recorder.heartRate,
            distAtShot: recorder.distanceMeters,
            coordinate: recorder.locationManager.location?.coordinate,
            captureContext: recorder.photoCaptureContext
        )
        onCapture(image, meta)
    }

    private func trackMusicControl(_ control: String) {
        guard let analyticsManager else { return }
        Task {
            await analyticsManager.track(.init(.musicControlUsed, properties: [.control: .string(control)]))
        }
    }

    private func startCaptureFlight(with image: UIImage) {
        captureFlightID += 1
        let flightID = captureFlightID
        captureFlightProgress = 0
        flyingCapturedPhoto = image

        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                captureFlightProgress = 1
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard flightID == captureFlightID else { return }
            flyingCapturedPhoto = nil
            captureFlightProgress = 1
        }
    }

    private func captureFlightPosition(in size: CGSize) -> CGPoint {
        let fallbackY = max(size.height - 62, 72)
        let start = shutterFrame.isEmpty
            ? CGPoint(x: size.width - 44, y: fallbackY)
            : CGPoint(x: shutterFrame.midX, y: shutterFrame.midY)
        let end = photoStackFrame.isEmpty
            ? CGPoint(x: max(size.width - 58, 58), y: max(size.height - 310, 72))
            : CGPoint(x: photoStackFrame.midX, y: photoStackFrame.midY)
        return CGPoint(
            x: start.x + (end.x - start.x) * captureFlightProgress,
            y: start.y + (end.y - start.y) * captureFlightProgress
        )
    }
}

private struct ShutterFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private struct PhotoStackFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

struct SessionStatusCardHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private extension View {
    func readFrame<Key: PreferenceKey>(in coordinateSpaceName: String, key: Key.Type) -> some View where Key.Value == CGRect {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: key,
                    value: proxy.frame(in: .named(coordinateSpaceName))
                )
            }
        }
    }
}

struct CapturedPhotoStackView: View {
    let image: UIImage?
    let count: Int
    let isConfirming: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if count > 1 {
                Circle()
                    .fill(.white.opacity(0.22))
                    .frame(width: 72, height: 72)
                    .offset(x: -16, y: 16)

                Circle()
                    .fill(.white.opacity(0.36))
                    .frame(width: 76, height: 76)
                    .offset(x: -8, y: 8)
            }

            thumbnail
                .scaleEffect(isConfirming ? 1.08 : 1)
                .overlay(alignment: .center) {
                    if isConfirming && count > 0 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .green)
                            .transition(.scale.combined(with: .opacity))
                    }
                }

            if count > 1 {
                Text("\(count)")
                    .font(.caption2.bold())
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.orange))
                    .offset(x: 6, y: -6)
            }
        }
        .frame(width: 104, height: 98, alignment: .topTrailing)
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: count)
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: image == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photoStackAccessibilityLabel)
        .accessibilityIdentifier("CapturedPhotoStack")
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image, count > 0 {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 81, height: 81)
                .clipShape(Circle())
                .overlay {
                    Circle()
                        .stroke(.white.opacity(0.85), lineWidth: 2)
                }
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
        } else {
            Circle()
                .fill(.white.opacity(0.16))
                .frame(width: 81, height: 81)
                .overlay {
                    Image(systemName: "photo.on.rectangle")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .overlay {
                    Circle()
                        .stroke(.white.opacity(0.34), lineWidth: 1)
                }
        }
    }

    private var photoStackAccessibilityLabel: String {
        guard count > 0 else { return "No photos captured" }
        return count == 1 ? "1 photo captured" : "\(count) photos captured"
    }
}

private struct CaptureFlightThumbnail: View {
    let image: UIImage
    let progress: CGFloat

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay {
                Circle()
                    .stroke(.white.opacity(0.9), lineWidth: 2)
            }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
            .rotationEffect(.degrees(Double(1 - progress) * -4))
            .opacity(opacity)
    }

    private var size: CGFloat {
        120 - progress * 39
    }

    private var opacity: Double {
        guard progress > 0.82 else { return 1 }
        return max(0, Double((1 - progress) / 0.18))
    }
}

#if DEBUG
private enum UITestSampleCameraPhoto {
    static func make(index: Int) -> UIImage {
        let size = CGSize(width: 900, height: 1200)
        let renderer = UIGraphicsImageRenderer(size: size)

        return renderer.image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: size.height * 0.58, width: size.width, height: size.height * 0.42))

            UIColor.white.withAlphaComponent(0.95).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 96, y: 124, width: 220, height: 220))

            let text = "Plainstride\nPhoto \(index)"
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 84, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph
            ]
            let textRect = CGRect(x: 80, y: 430, width: size.width - 160, height: 240)
            text.draw(in: textRect, withAttributes: attributes)
        }
    }
}
#endif

struct ShutterButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(.white)
                    .frame(width: 64, height: 64)
                Circle()
                    .stroke(.white.opacity(0.4), lineWidth: 4)
                    .frame(width: 74, height: 74)
            }
        }
        .accessibilityLabel(String(localized: "camera.action.capture_photo", defaultValue: "Capture Photo"))
    }
}

private struct HoldToPauseControl: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let isCompact: Bool
    let size: CGFloat
    let tint: Color
    let onPause: () -> Void

    @State private var holdProgress: CGFloat = 0

    private let holdDuration: TimeInterval = 0.9

    var body: some View {
        Group {
            if isCompact {
                VStack(spacing: 1) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 17, weight: .bold))
                    Text(String(localized: "session.action.pause.hold.compact", defaultValue: "HOLD"))
                        .font(.system(size: 8.5, weight: .black, design: .rounded))
                        .tracking(0.5)
                }
                .frame(width: size, height: size)
                .background(tint, in: Circle())
                .overlay { holdProgressRing }
            } else {
                Text(String(localized: "session.action.pause.hold", defaultValue: "Hold to pause"))
                    .font(.headline.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .frame(minHeight: size)
                    .background {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint)
                            GeometryReader { geometry in
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(.white.opacity(0.2))
                                    .frame(width: geometry.size.width)
                                    .scaleEffect(x: holdProgress, anchor: .leading)
                            }
                            .accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .foregroundStyle(.white)
        .contentShape(isCompact ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
        .onLongPressGesture(
            minimumDuration: holdDuration,
            maximumDistance: 24,
            perform: onPause,
            onPressingChanged: updatePressProgress
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "session.action.pause.accessibility", defaultValue: "Pause activity"))
        .accessibilityHint(String(localized: "session.action.pause.hold.hint", defaultValue: "Touch and hold to pause."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onPause)
        .accessibilityIdentifier("HoldToPause")
    }

    @ViewBuilder
    private var holdProgressRing: some View {
        Circle()
            .stroke(.white.opacity(0.35), lineWidth: 2)
            .overlay {
                Circle()
                    .trim(from: 0, to: holdProgress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(1)
            .accessibilityHidden(true)
    }

    private func updatePressProgress(_ isPressing: Bool) {
        guard !reduceMotion else {
            holdProgress = 0
            return
        }
        if isPressing {
            withAnimation(.linear(duration: holdDuration)) {
                holdProgress = 1
            }
        } else {
            withAnimation(.easeOut(duration: 0.12)) {
                holdProgress = 0
            }
        }
    }
}

private struct LiveWorkoutOptionsContentKey: EnvironmentKey {
    static let defaultValue = AnyView(EmptyView())
}

extension EnvironmentValues {
    var liveWorkoutOptionsContent: AnyView {
        get { self[LiveWorkoutOptionsContentKey.self] }
        set { self[LiveWorkoutOptionsContentKey.self] = newValue }
    }
}

struct SessionStatusCard: View {
    @Environment(\.liveWorkoutOptionsContent) private var liveWorkoutOptionsContent

    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @EnvironmentObject private var connectivityStore: ConnectivityStore
    @Environment(\.analyticsManager) private var analyticsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.outboundTheme) private var theme

    let state: RecordingState
    var locationPermissionUnavailable = false
    @Binding var isExpanded: Bool
    let expandedHeight: CGFloat
    let intent: SessionIntent?
    let companionType: ActivityCompanionType?
    let elapsedText: String
    let elapsedSeconds: Int
    let paceLabel: String
    let paceText: String
    let distanceText: String
    let distanceMeters: Double
    let energyKilocalories: Double?
    let walkingStepCount: Int?
    let cadenceStepsPerMinute: Int?
    let distanceLabel: String
    let elevationText: String
    let elevationLabel: String
    let heartRateText: String
    let guideMessage: String?
    let musicPlayback: MusicPlaybackSnapshot?
    let showsMusicDisabledState: Bool
    var musicNeedsAttention = false
    let musicErrorMessage: String?
    let onTogglePlayback: () -> Void
    let onSkipTrack: () -> Void
    let onStart: () -> Void
    let onPause: () -> Void
    let onResume: () -> Void
    let onFinish: () -> Void
    let isFinishEnabled: Bool
    @State private var panelDragHeight: CGFloat?

    @State private var compactContentHeight: CGFloat = 58
    @State private var permissionContentHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .largeTitle) private var heroFontSize: CGFloat = 54

    private var collapsedHeight: CGFloat {
        max(100, 28 + compactContentHeight + 10
            + (locationPermissionUnavailable ? permissionContentHeight + 8 : 0))
    }

    var body: some View {
        let panelHeight = resolvedPanelHeight
        let expansionProgress = panelExpansionProgress(for: panelHeight)
        let dashboardOpacity = min(expansionProgress * 4, 1)

        // Keep the compact obstruction stable while the panel travels above it.
        // Publishing the moving panel's height reframes MapKit on every drag frame.
        Color.clear
            .frame(height: collapsedHeight + 18)
            .overlay(alignment: .bottom) {
                GeometryReader { geometry in
                    panelContent(height: panelHeight, progress: expansionProgress, dashboardOpacity: dashboardOpacity, dashboardWidth: geometry.size.width)
                        .padding(.horizontal, 16 * (1 - expansionProgress))
                        .padding(.bottom, 18 * (1 - expansionProgress))
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .bottom)
                }
            }
            .preference(key: SessionStatusCardHeightPreferenceKey.self, value: collapsedHeight)
            .animation(panelAnimation, value: isExpanded)
            .onChange(of: isExpanded) { _, _ in
                // Camera and map share the detent, but keep local drag geometry.
                panelDragHeight = nil
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("CameraDataOverlay")
    }

    private func panelContent(height panelHeight: CGFloat, progress expansionProgress: CGFloat, dashboardOpacity: CGFloat, dashboardWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            panelGrabber
                .padding(.top, 48 * expansionProgress)
            if locationPermissionUnavailable {
                locationPermissionBanner
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        permissionContentHeight = $0
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }

            ZStack(alignment: .top) {
                // Lay out the dashboard at its final height throughout the gesture.
                // Only the outer panel reveals it; short intermediate detents must
                // not squeeze the scroll view and its persistent session controls.
                expandedDashboard
                    .frame(width: dashboardWidth)
                    .frame(width: max(0, dashboardWidth - 32 * (1 - expansionProgress)))
                    .frame(height: max(0, maximumPanelHeight - 76
                        - (locationPermissionUnavailable ? permissionContentHeight + 8 : 0)))
                    .opacity(dashboardOpacity)
                    .allowsHitTesting(isExpanded && panelDragHeight == nil)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(!isExpanded || panelDragHeight != nil)

                compactRow
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        compactContentHeight = $0
                    }
                    .padding(.horizontal, 14 + 16 * expansionProgress)
                    .padding(.bottom, 10)
                    .opacity(1 - dashboardOpacity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        setExpanded(true)
                    }
                    .allowsHitTesting(!isExpanded && panelDragHeight == nil)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(isExpanded || panelDragHeight != nil)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: panelHeight, alignment: .top)
        .background(OutboundPalette.surface)
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: 20 * (1 - expansionProgress),
                topTrailingRadius: 20 * (1 - expansionProgress)
            )
        )
        .overlay {
            UnevenRoundedRectangle(
                topLeadingRadius: 20 * (1 - expansionProgress),
                topTrailingRadius: 20 * (1 - expansionProgress)
            )
            .strokeBorder(theme.accentColor.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: theme.glowColor.opacity(0.55), radius: 18, y: -6)
    }

    private var locationPermissionBanner: some View {
        Button {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        } label: {
            Label(String(localized: "session.location.permission_unavailable",
                         defaultValue: "Location access is off. Open Settings to record your route."),
                  systemImage: "location.slash")
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .foregroundStyle(.primary)
                .outboundTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("LiveLocationPermissionWarning")
    }

    private var panelGrabber: some View {
        VStack(spacing: 3) {
            Capsule()
                .fill(Color.secondary.opacity(0.38))
                .frame(width: 42, height: 5)

            Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 28)
        .contentShape(Rectangle())
        .onTapGesture {
            setExpanded(!isExpanded)
        }
        .gesture(panelDragGesture)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(isExpanded
            ? String(localized: "session.panel.collapse.accessibility", defaultValue: "Collapse workout dashboard")
            : String(localized: "session.panel.expand.accessibility", defaultValue: "Expand workout dashboard"))
        .accessibilityAction {
            setExpanded(!isExpanded)
        }
    }

    private var panelDragGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                let baseHeight = isExpanded ? maximumPanelHeight : collapsedHeight
                let proposedHeight = baseHeight - value.translation.height
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    panelDragHeight = min(max(proposedHeight, collapsedHeight), maximumPanelHeight)
                }
            }
            .onEnded { value in
                let baseHeight = isExpanded ? maximumPanelHeight : collapsedHeight
                let projectedHeight = min(
                    max(baseHeight - value.predictedEndTranslation.height, collapsedHeight),
                    maximumPanelHeight
                )
                let midpoint = collapsedHeight + ((maximumPanelHeight - collapsedHeight) * 0.5)
                let shouldExpand = projectedHeight >= midpoint
                withAnimation(panelAnimation) {
                    // Change the shared detent and local geometry together. A second
                    // completion transaction otherwise changes insets after the snap.
                    isExpanded = shouldExpand
                    panelDragHeight = nil
                }
            }
    }

    private var maximumPanelHeight: CGFloat {
        max(expandedHeight, collapsedHeight)
    }

    private var resolvedPanelHeight: CGFloat {
        panelDragHeight ?? (isExpanded ? maximumPanelHeight : collapsedHeight)
    }

    private func panelExpansionProgress(for height: CGFloat) -> CGFloat {
        let range = maximumPanelHeight - collapsedHeight
        guard range > 0 else { return isExpanded ? 1 : 0 }
        return min(max((height - collapsedHeight) / range, 0), 1)
    }

    private var panelAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.3)
    }

    private func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
    }

    private var expandedDashboard: some View {
        VStack(spacing: 0) {
            topRow
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .contentShape(Rectangle())
                .onTapGesture {
                    setExpanded(false)
                }

            if connectivityStore.isOffline {
                OfflineStatusBanner()
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }

            ScrollView {
                VStack(spacing: 18) {
                    heroMetric

                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), spacing: 10),
                            count: dynamicTypeSize.isAccessibilitySize ? 1 : 3
                        ),
                        spacing: 10
                    ) {
                        ExpandedSessionMetric(
                            value: elapsedText,
                            label: String(localized: "summary.stats.time", defaultValue: "Time")
                        )
                        ExpandedSessionMetric(
                            value: displayedDistanceText,
                            label: String(localized: "summary.stats.distance", defaultValue: "Distance")
                        )
                        ExpandedSessionMetric(value: paceText, label: paceLabel)
                        ExpandedSessionMetric(value: movementDetailValue, label: movementDetailLabel)
                        if (intent?.resolvedActivityType ?? .running) == .running {
                            ExpandedSessionMetric(
                                value: cadenceStepsPerMinute.map { $0.formatted(.number) } ?? "—",
                                label: String(localized: "running_cadence.live_label", defaultValue: "Steps / min")
                            )
                            .accessibilityIdentifier("LiveRunningCadence")
                            .task(id: isExpanded) {
                                guard isExpanded else { return }
                                await analyticsManager?.track(.init(.featureExposed, properties: [
                                    .feature: .string("running_cadence_live")
                                ]))
                            }
                        }
                        ExpandedSessionMetric(
                            value: heartRateText,
                            label: String(localized: "session.metric.heart_rate", defaultValue: "Heart rate")
                        )
                    }

                    extraCountdownStrip

                    if let guideMessage, state != .idle {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color.primary)
                                .frame(width: 32, height: 32)
                                .background(OutboundPalette.surface, in: Circle())

                            VStack(alignment: .leading, spacing: 3) {
                                Text(String(localized: "session.dashboard.coach", defaultValue: "Live coach"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(guideMessage)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    liveWorkoutOptionsContent
                    liveWorkoutStructure
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)

            expandedControls
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 24)
                .background(OutboundPalette.surface)
        }
    }

    private var heroMetric: some View {
        VStack(spacing: 8) {
            Text(heroMetricValue)
                .font(.system(size: heroFontSize, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)

            Text(heroMetricLabel)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.secondary)

            if let progress = heroProgress {
                ProgressView(value: progress)
                    .tint(theme.accentColor)
                    .frame(maxWidth: 260)
                    .accessibilityLabel(heroMetricLabel)
                    .accessibilityValue(Text("\(Int((progress * 100).rounded()))%"))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var liveWorkoutStructure: some View {
        let phases = liveWorkoutPhases
        if !phases.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "today.phases", defaultValue: "Workout phases"))
                    .font(.headline)
                    .foregroundStyle(.primary)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(phases.enumerated()), id: \.element.id) { index, phase in
                        let isCurrent = currentPhaseProgress?.index == index
                        let isUpcoming = currentPhaseProgress.map { index > $0.index } ?? false
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(phase.label)
                                        .font(.subheadline.weight(isCurrent ? .bold : .semibold))
                                        .foregroundStyle(.primary)
                                    if let detail = phase.detail, !detail.isEmpty {
                                        Text(detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 8)
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(phaseExtentText(phase))
                                        .font(.subheadline.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if isCurrent {
                                        Text(String(localized: "today.change.current_short", defaultValue: "Current"))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(Color.primary)
                                    } else if isUpcoming {
                                        Text(String(localized: "Up next"))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if isCurrent, let progress = currentPhaseProgress {
                                ProgressView(value: progress.progress)
                                    .tint(theme.accentColor)
                                    .accessibilityLabel(phase.label)
                                    .accessibilityValue(Text("\(Int((progress.progress * 100).rounded()))%"))
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isCurrent ? theme.accentColor.opacity(0.10) : Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityIdentifier("LiveWorkoutStructure")
            .task(id: isExpanded) {
                guard isExpanded else { return }
                await analyticsManager?.track(.init(.featureExposed, properties: [
                    .feature: .string("live_workout_structure")
                ]))
            }
        }
    }

    private var heroMetricValue: String {
        switch displayIntent.activityGoal {
        case .timeSeconds:
            displayedElapsedText
        case .calories:
            displayedDistanceText
        case .distanceMeters, .freestyle:
            displayedDistanceText
        }
    }

    private var heroMetricLabel: String {
        switch displayIntent.activityGoal {
        case .timeSeconds:
            String(localized: "record.goal.time", defaultValue: "Time")
        case .calories:
            String(localized: "record.goal.calories", defaultValue: "Calories")
        case .distanceMeters, .freestyle:
            String(localized: "record.goal.distance", defaultValue: "Distance")
        }
    }

    private var heroProgress: Double? {
        switch displayIntent.activityGoal {
        case .freestyle:
            return nil
        case .distanceMeters(let target):
            guard target > 0 else { return nil }
            return min(max(distanceMeters / target, 0), 1)
        case .timeSeconds(let target):
            guard target > 0 else { return nil }
            return min(max(Double(elapsedSeconds) / Double(target), 0), 1)
        case .calories(let target):
            guard target > 0 else { return nil }
            return min(max((energyKilocalories ?? 0) / Double(target), 0), 1)
        }
    }

    private var expandedActionLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    private var expandedControls: some View {
        VStack(spacing: 12) {
            if let musicPlayback {
                expandedMusicControls(musicPlayback)
            }

            expandedActionLayout {
                if state == .active {
                    HoldToPauseControl(isCompact: false, size: 62, tint: theme.actionColor, onPause: onPause)
                        .frame(maxWidth: .infinity)
                } else {
                    Button(action: expandedPrimaryAction) {
                        Label(expandedPrimaryTitle, systemImage: expandedPrimarySymbol)
                            .font(.headline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 12 : 0)
                            .frame(minHeight: 62)
                            .foregroundStyle(theme.actionForegroundColor)
                            .background(theme.actionColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expandedPrimaryAccessibilityLabel)
                }

                if state == .paused {
                    Button(action: onFinish) {
                        Label(String(localized: "session.action.finish", defaultValue: "Finish"), systemImage: "stop.fill")
                            .font(.headline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 12 : 0)
                            .frame(minHeight: 62)
                            .foregroundStyle(.white)
                            .background(theme.secondaryColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!isFinishEnabled)
                    .opacity(isFinishEnabled ? 1 : 0.55)
                    .accessibilityLabel(String(localized: "session.action.finish.accessibility", defaultValue: "Finish activity"))
                }
            }
        }
    }

    private func expandedMusicControls(_ playback: MusicPlaybackSnapshot) -> some View {
        HStack(spacing: 12) {
            musicIcon(isPlaying: playback.isPlaying, symbolName: "music.note")

            VStack(alignment: .leading, spacing: 3) {
                MarqueeText(text: playback.title)
                    .font(.subheadline.weight(.bold))

                if !playback.subtitle.isEmpty {
                    Text(playback.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onTogglePlayback) {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.body.weight(.bold))
            }
            .buttonStyle(SessionIconButtonStyle(background: theme.accentColor.opacity(0.14), foreground: Color.primary, size: 44))
            .accessibilityLabel(playback.isPlaying
                ? String(localized: "Pause music")
                : String(localized: "session.music.resume", defaultValue: "Resume music"))

            Button(action: onSkipTrack) {
                Image(systemName: "forward.fill")
                    .font(.body.weight(.bold))
            }
            .buttonStyle(SessionIconButtonStyle(background: Color(.secondarySystemBackground), foreground: .primary, size: 44))
            .accessibilityLabel(String(localized: "session.music.skip_track", defaultValue: "Skip track"))
            .disabled(!playback.hasActiveQueue)
        }
        .padding(.horizontal, 14)
        .frame(height: 68)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ExpandedMusicControls")
    }

    private var expandedPrimaryTitle: String {
        switch state {
        case .idle: String(localized: "session.action.start", defaultValue: "Start")
        case .active: String(localized: "session.action.pause", defaultValue: "Pause")
        case .paused: String(localized: "session.action.resume", defaultValue: "Resume")
        }
    }

    private var expandedPrimarySymbol: String {
        switch state {
        case .idle: "record.circle.fill"
        case .active: "pause.fill"
        case .paused: "play.fill"
        }
    }

    private var expandedPrimaryAccessibilityLabel: String {
        switch state {
        case .idle: String(localized: "session.action.start.accessibility", defaultValue: "Start activity")
        case .active: String(localized: "session.action.pause.accessibility", defaultValue: "Pause activity")
        case .paused: String(localized: "session.action.resume.accessibility", defaultValue: "Resume activity")
        }
    }

    private func expandedPrimaryAction() {
        switch state {
        case .idle: onStart()
        case .active: onPause()
        case .paused: onResume()
        }
    }

    @ViewBuilder
    private var compactRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 12) {
                if connectivityStore.isOffline { OfflineStatusBanner(compact: true) }
                HStack(spacing: 12) {
                    primaryControl(size: 54)
                    if state == .paused { compactFinishControl }
                    if let musicPlayback {
                        Button(action: onTogglePlayback) {
                            Image(systemName: musicPlayback.isPlaying ? "pause.fill" : "play.fill")
                                .frame(minWidth: 44, minHeight: 44)
                                .outboundWarningBadge(isVisible: musicNeedsAttention)
                        }
                        .accessibilityValue(musicNeedsAttention ? String(localized: "music.attention.accessibility") : "")
                        .accessibilityLabel(musicPlayback.isPlaying
                            ? String(localized: "Pause music")
                            : String(localized: "session.music.resume", defaultValue: "Resume music"))
                    }
                }
                SessionMetricColumn(value: displayedElapsedText,
                                    label: String(localized: "summary.stats.time", defaultValue: "Time"))
                SessionMetricColumn(value: displayedDistanceText,
                                    label: String(localized: "summary.stats.distance", defaultValue: "Distance"))
            }
        } else {
            standardCompactRow
        }
    }

    private var standardCompactRow: some View {
        HStack(spacing: 10) {
            if connectivityStore.isOffline {
                Image(systemName: "icloud.slash.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
                    .accessibilityLabel(String(localized: "session.offline.accessibility", defaultValue: "Offline. Activity saved on this device and will sync later."))
            }

            if let musicPlayback {
                Button(action: onTogglePlayback) {
                    musicIcon(isPlaying: musicPlayback.isPlaying, symbolName: "music.note")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(musicPlayback.isPlaying
                    ? String(localized: "Pause music")
                    : String(localized: "session.music.resume", defaultValue: "Resume music"))
                .accessibilityValue(musicNeedsAttention ? String(localized: "music.attention.accessibility") : "")
                .accessibilityIdentifier("CollapsedMusicControl")
            }

            SessionMetricColumn(value: displayedElapsedText, label: nil)
                .accessibilityLabel(String(localized: "summary.stats.time", defaultValue: "Time"))
                .accessibilityValue(displayedElapsedText)
                .frame(maxWidth: .infinity)

            primaryControl(size: 54)
                .fixedSize()

            if state == .paused {
                compactFinishControl
                    .fixedSize()
            }

            SessionMetricColumn(value: displayedDistanceText, label: nil)
                .accessibilityLabel(String(localized: "summary.stats.distance", defaultValue: "Distance"))
                .accessibilityValue(displayedDistanceText)
                .frame(maxWidth: .infinity)
        }
        .frame(height: 58)
    }

    private var compactFinishControl: some View {
        Button(action: onFinish) {
            Image(systemName: "stop.fill")
                .font(.system(size: 17, weight: .bold))
        }
        .disabled(!isFinishEnabled)
        .opacity(isFinishEnabled ? 1 : 0.55)
        .buttonStyle(SessionIconButtonStyle(background: theme.actionColor, foreground: .white, size: 44))
        .accessibilityLabel(String(localized: "session.action.finish.accessibility", defaultValue: "Finish activity"))
    }

    private var topRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(activityTitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .accessibilityLabel(activityTitle)

                Text(headerText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .accessibilityLabel(headerText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let companionType {
                Image(systemName: "dog.fill")
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .accessibilityLabel(companionType.displayName)
            }

        }
        .frame(minHeight: 34)
    }

    private var movementDetailValue: String {
        guard intent?.sport == .walk else { return elevationText }
        return walkingStepCount?.formatted(.number) ?? "--"
    }

    private var movementDetailLabel: String {
        intent?.sport == .walk
            ? String(localized: "activity.metric.steps", defaultValue: "Steps")
            : elevationLabel
    }

    @ViewBuilder
    private var extraCountdownStrip: some View {
        if currentPhaseProgress != nil || secondaryRouteName != nil {
            SessionCountdownStrip(
                progressText: currentPhaseProgress.map { progress in
                    String(localized: "session.step.progress", defaultValue: "\(progress.index + 1) of \(progress.count)")
                },
                title: currentPhaseProgress?.phase.label,
                remainingText: currentPhaseProgress.map(phaseRemainingText),
                routeName: secondaryRouteName,
                tint: theme.accentColor
            )
        }
    }

    @ViewBuilder
    private func primaryControl(size: CGFloat = 58) -> some View {
        switch state {
        case .idle:
            Button(action: onStart) {
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 20, weight: .bold))
            }
            .buttonStyle(SessionIconButtonStyle(background: theme.actionColor, foreground: .white, size: size))
            .accessibilityLabel(String(localized: "session.action.start.accessibility", defaultValue: "Start activity"))
        case .active:
            HoldToPauseControl(isCompact: true, size: size, tint: theme.actionColor, onPause: onPause)
        case .paused:
            Button(action: onResume) {
                Image(systemName: "play.fill")
                    .font(.system(size: 20, weight: .bold))
            }
            .buttonStyle(SessionIconButtonStyle(background: theme.actionColor, foreground: .white, size: size))
            .accessibilityLabel(String(localized: "session.action.resume.accessibility", defaultValue: "Resume activity"))
        }
    }

    @ViewBuilder
    private var musicMenu: some View {
        if let musicPlayback {
            StableActionMenu(
                accessibilityLabel: String(localized: "Music controls, \(musicPlayback.title)"),
                items: [
                    .init(id: musicPlayback.isPlaying ? "pause" : "play", title: musicPlayback.isPlaying ? String(localized: "Pause music") : String(localized: "Play music"),
                          symbol: musicPlayback.isPlaying ? "pause.fill" : "play.fill"),
                    .init(id: "skip", title: String(localized: "session.music.skip_track", defaultValue: "Skip track"),
                          symbol: "forward.fill", disabled: !musicPlayback.hasActiveQueue)
                ], onAction: { action in
                    if (action == "pause" && musicPlayback.isPlaying) || (action == "play" && !musicPlayback.isPlaying) { onTogglePlayback() }
                    else if action == "skip" { onSkipTrack() }
                }
            ) {
                musicIcon(isPlaying: musicPlayback.isPlaying, symbolName: "music.note")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Music controls, \(musicPlayback.title)"))
            .accessibilityIdentifier("MusicPlaybackRow")
        } else if showsMusicDisabledState {
            musicIcon(isPlaying: false, symbolName: "music.note.slash")
                .accessibilityLabel(String(localized: "session.music.unavailable", defaultValue: "Music unavailable"))
        } else if let musicErrorMessage, !musicErrorMessage.isEmpty {
            musicIcon(isPlaying: false, symbolName: "exclamationmark.triangle.fill")
                .accessibilityLabel(musicErrorMessage)
        }
    }

    private func musicIcon(isPlaying: Bool, symbolName: String) -> some View {
        ZStack {
            if isPlaying {
                MusicWaveView(isAnimating: true)
            } else {
                Image(systemName: symbolName)
                    .font(.caption.weight(.bold))
            }
        }
        .foregroundStyle(symbolName == "exclamationmark.triangle.fill" ? Color.orange : Color.secondary)
        .frame(width: 34, height: 34)
        .background(Color(.systemGroupedBackground), in: Circle())
        .outboundWarningBadge(isVisible: musicNeedsAttention)
        .accessibilityLabel(String(localized: "record.setup.music", defaultValue: "Music"))
        .accessibilityValue(musicNeedsAttention ? String(localized: "music.attention.accessibility") : "")
    }

    private struct MusicWaveView: View {
        let isAnimating: Bool

        private let barCount = 4

        var body: some View {
            TimelineView(.animation(minimumInterval: 0.18, paused: !isAnimating)) { context in
                HStack(alignment: .center, spacing: 3) {
                    ForEach(0..<barCount, id: \.self) { index in
                        Capsule(style: .continuous)
                            .fill(isAnimating ? Color.orange : Color.secondary.opacity(0.45))
                            .frame(width: 3, height: barHeight(for: index, date: context.date))
                    }
                }
                .frame(width: 24, height: 16, alignment: .center)
            }
            .accessibilityHidden(true)
        }

        private func barHeight(for index: Int, date: Date) -> CGFloat {
            guard isAnimating else { return [6, 10, 8, 5][index] }

            let time = date.timeIntervalSinceReferenceDate
            let phase = time * 5.4 + Double(index) * 0.8
            let normalized = (sin(phase) + 1) / 2
            return 5 + CGFloat(normalized) * 11
        }
    }

    private struct MarqueeText: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        let text: String
        @State private var textWidth: CGFloat = 0
        @State private var animationStart = Date()

        var body: some View {
            GeometryReader { proxy in
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || textWidth <= proxy.size.width)) { context in
                    Text(text)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .background {
                            GeometryReader { textProxy in
                                Color.clear
                                    .onAppear { textWidth = textProxy.size.width }
                                    .onChange(of: textProxy.size.width) { _, width in
                                        textWidth = width
                                        animationStart = Date()
                                    }
                            }
                        }
                        .offset(x: marqueeOffset(containerWidth: proxy.size.width, date: context.date))
                }
                .clipped()
            }
            .frame(height: 20)
            .accessibilityLabel(text)
        }

        private func marqueeOffset(containerWidth: CGFloat, date: Date) -> CGFloat {
            let overflow = max(textWidth - containerWidth, 0)
            guard overflow > 0, !reduceMotion else { return 0 }
            let travelDuration = max(Double(overflow) / 24, 2.5)
            let pauseDuration = 1.2
            let cycleDuration = (travelDuration + pauseDuration) * 2
            let elapsed = date.timeIntervalSince(animationStart).truncatingRemainder(dividingBy: cycleDuration)

            if elapsed < pauseDuration { return 0 }
            if elapsed < pauseDuration + travelDuration {
                return -overflow * CGFloat((elapsed - pauseDuration) / travelDuration)
            }
            if elapsed < (pauseDuration * 2) + travelDuration { return -overflow }
            return -overflow * CGFloat(1 - ((elapsed - (pauseDuration * 2) - travelDuration) / travelDuration))
        }
    }

    private var headerText: String {
        switch state {
        case .idle:
            return String(localized: "session.status.ready", defaultValue: "Ready")
        case .active:
            return String(localized: "session.status.in_progress", defaultValue: "In progress")
        case .paused:
            return String(localized: "session.status.paused", defaultValue: "Paused")
        }
    }

    private var displayIntent: SessionIntent {
        intent ?? .freestyleRun
    }

    private var activityTitle: String {
        if displayIntent.preparedRoute != nil,
           !displayIntent.activityGoal.isFreestyle {
            return displayIntent.activityGoal.title(for: displayIntent.sport)
        }
        return displayIntent.title
    }

    private var secondaryRouteName: String? {
        guard let routeName = displayIntent.routeName,
              !routeName.isEmpty,
              routeName != activityTitle
        else { return nil }
        return routeName
    }

    private var displayedElapsedText: String {
        guard let targetDurationSeconds = displayIntent.resolvedTargetDurationSeconds,
              targetDurationSeconds > 0
        else {
            return elapsedText
        }

        return "\(elapsedText)/\(compactDurationText(seconds: targetDurationSeconds))"
    }

    private var displayedDistanceText: String {
        if let targetCalories = displayIntent.resolvedTargetCalories, targetCalories > 0 {
            let currentCalories = Int((energyKilocalories ?? 0).rounded())
            return "\(currentCalories)/\(targetCalories)kcal"
        }
        guard let targetDistanceMeters = displayIntent.resolvedTargetDistanceMeters,
              targetDistanceMeters > 0
        else {
            return measurementPreferences.unitSystem.distanceString(meters: distanceMeters)
                .replacingOccurrences(of: " ", with: "")
        }

        return compactDistanceProgressText(targetMeters: targetDistanceMeters)
    }

    // Timed prescriptions keep their authored steps. Distance-guided catalog
    // workouts express the same phase sequence through their instruction ranges.
    private struct LiveWorkoutPhase: Identifiable {
        let id: String
        let label: String
        let detail: String?
        let trigger: SessionWorkoutCueTrigger
    }

    private var liveWorkoutPhases: [LiveWorkoutPhase] {
        let timedSteps = displayIntent.workoutSteps.filter { $0.durationSeconds > 0 }
        if !timedSteps.isEmpty {
            var start = 0
            return timedSteps.map { step in
                defer { start += step.durationSeconds }
                return LiveWorkoutPhase(
                    id: step.id, label: step.label, detail: step.detail,
                    trigger: .init(type: .elapsedTime, startMeters: nil, endMeters: nil,
                                   startSeconds: start, endSeconds: start + step.durationSeconds)
                )
            }
        }
        return displayIntent.workoutCues.compactMap { cue in
            switch cue.trigger.type {
            case .distance:
                guard let start = cue.trigger.startMeters, let end = cue.trigger.endMeters,
                      start.isFinite, end.isFinite, end > start else { return nil }
            case .elapsedTime:
                guard let start = cue.trigger.startSeconds, let end = cue.trigger.endSeconds,
                      end > start else { return nil }
            }
            return LiveWorkoutPhase(id: cue.id, label: cue.effort.feel,
                                    detail: cue.instruction, trigger: cue.trigger)
        }
    }

    private var currentPhaseProgress: (index: Int, count: Int, phase: LiveWorkoutPhase, progress: Double)? {
        let phases = liveWorkoutPhases
        for (index, phase) in phases.enumerated() {
            let start: Double
            let end: Double
            let current: Double
            switch phase.trigger.type {
            case .distance:
                start = phase.trigger.startMeters ?? 0
                end = phase.trigger.endMeters ?? start
                current = distanceMeters
            case .elapsedTime:
                start = Double(phase.trigger.startSeconds ?? 0)
                end = Double(phase.trigger.endSeconds ?? 0)
                current = Double(elapsedSeconds)
            }
            if current < end {
                return (index, phases.count, phase, min(1, max(0, (current - start) / (end - start))))
            }
        }
        guard let finalPhase = phases.last else { return nil }
        return (phases.count - 1, phases.count, finalPhase, 1)
    }

    private func phaseExtentText(_ phase: LiveWorkoutPhase) -> String {
        switch phase.trigger.type {
        case .distance:
            let units = measurementPreferences.unitSystem
            return "\(units.distanceString(meters: phase.trigger.startMeters ?? 0)) – \(units.distanceString(meters: phase.trigger.endMeters ?? 0))"
        case .elapsedTime:
            let seconds = (phase.trigger.endSeconds ?? 0) - (phase.trigger.startSeconds ?? 0)
            return Duration.seconds(seconds).formatted(.units(
                allowed: [.hours, .minutes, .seconds], width: .abbreviated
            ).locale(AppLanguage.speechLocale))
        }
    }

    private func phaseRemainingText(
        _ phaseProgress: (index: Int, count: Int, phase: LiveWorkoutPhase, progress: Double)
    ) -> String {
        switch phaseProgress.phase.trigger.type {
        case .distance:
            let remaining = max(0, (phaseProgress.phase.trigger.endMeters ?? 0) - distanceMeters)
            return String(format: String(localized: "session.phase.distance_remaining", defaultValue: "%@ left"),
                          measurementPreferences.unitSystem.distanceString(meters: remaining))
        case .elapsedTime:
            return max(0, (phaseProgress.phase.trigger.endSeconds ?? 0) - elapsedSeconds).formatted()
        }
    }

    private func compactDistanceProgressText(targetMeters: Double) -> String {
        let unitSystem = measurementPreferences.unitSystem
        let currentValue = unitSystem.distanceValue(meters: distanceMeters)
        let targetValue = unitSystem.distanceValue(meters: targetMeters)
        let currentText = compactDecimal(currentValue, fractionDigits: currentValue < 1 ? 2 : 1)
        let targetText = compactDecimal(targetValue, fractionDigits: targetValue.rounded() == targetValue ? 0 : 1)
        return "\(currentText)/\(targetText)\(unitSystem.distanceUnit)"
    }

    private func compactDurationText(seconds: Int) -> String {
        if seconds < 60 {
            return "\(seconds)s"
        }

        if seconds < 3600 {
            let minutes = seconds / 60
            let remainder = seconds % 60
            return remainder == 0 ? "\(minutes)min" : "\(minutes):\(String(format: "%02d", remainder))"
        }

        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return minutes == 0 ? "\(hours)h" : "\(hours)h\(minutes)m"
    }

    private func compactDecimal(_ value: Double, fractionDigits: Int) -> String {
        let formatted = String(format: "%.\(fractionDigits)f", value)
        return formatted
            .replacingOccurrences(of: #"(\.\d*?)0+$"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }

    private var statusColor: Color {
        switch state {
        case .idle: return theme.accentColor
        case .active: return theme.accentColor
        case .paused: return theme.secondaryColor
        }
    }
}

struct OfflineStatusBanner: View {
    var compact = false

    var body: some View {
        Label(String(localized: "session.offline.label", defaultValue: "Offline · activity saved on this device"), systemImage: "icloud.slash.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
            .padding(.horizontal, compact ? 0 : 12)
            .padding(.vertical, compact ? 0 : 9)
            .background(compact ? Color.clear : Color.orange.opacity(0.1))
            .clipShape(Capsule())
            .accessibilityLabel(String(localized: "session.offline.accessibility", defaultValue: "Offline. Activity saved on this device and will sync later."))
    }
}

private struct SessionMetricColumn: View {
    let value: String
    let label: String?

    var body: some View {
        VStack(spacing: label == nil ? 0 : 6) {
            Text(value)
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            if let label {
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(minWidth: value.contains("/") ? 70 : 54, maxWidth: .infinity, minHeight: label == nil ? 28 : nil)
    }
}

private struct ExpandedSessionMetric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 5) {
            Text(value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 72)
        .padding(.horizontal, 6)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct SessionStepCountdown: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let progressText: String
    let title: String
    let remainingText: String
    let tint: Color

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        progressBadge
                        Spacer(minLength: 4)
                        remainingLabel
                    }
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) {
                    progressBadge
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    Spacer(minLength: 2)
                    remainingLabel
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var progressBadge: some View {
        Text(progressText)
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .frame(minHeight: 24)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private var remainingLabel: some View {
        Label(remainingText, systemImage: "clock")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: true, vertical: false)
    }
}

private struct SessionMiniCountdown: View {
    let symbolName: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbolName)
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)

            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 24)
        .background(Color(.systemGroupedBackground), in: Capsule())
    }
}

private struct SessionCountdownStrip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let progressText: String?
    let title: String?
    let remainingText: String?
    let routeName: String?
    let tint: Color

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    phaseCountdown
                    routeCountdown
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 8) {
                        phaseCountdown
                        routeCountdown
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        phaseCountdown
                        routeCountdown
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var phaseCountdown: some View {
        if let progressText, let title, let remainingText {
            SessionStepCountdown(progressText: progressText, title: title, remainingText: remainingText, tint: tint)
        }
    }

    @ViewBuilder
    private var routeCountdown: some View {
        if let routeName {
            SessionMiniCountdown(symbolName: "map.fill", text: routeName, tint: tint)
        }
    }
}

private struct SessionIconButtonStyle: ButtonStyle {
    let background: Color
    let foreground: Color
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .background(background.opacity(configuration.isPressed ? 0.82 : 1), in: Circle())
            .foregroundStyle(foreground)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

enum PhotoCaptureContext: String, Codable {
    case preActivity = "pre_activity"
    case active
    case paused
}

struct PhotoMetadata {
    let takenAt: Date
    let paceAtShot: Double?
    let hrAtShot: Int?
    let distAtShot: Double
    let coordinate: CLLocationCoordinate2D?
    let captureContext: PhotoCaptureContext
    var isImported: Bool = false
}

#if DEBUG
struct DebugRunningPhaseView: View {
    let step: SessionIntentStep
    let index: Int
    let count: Int
    var routeName: String? = nil
    var body: some View {
        SessionCountdownStrip(progressText: "\(index + 1) of \(count)", title: step.label,
            remainingText: String(format: "%d:%02d", step.durationSeconds / 60, step.durationSeconds % 60),
            routeName: routeName, tint: .accentColor)
    }
}
#endif
