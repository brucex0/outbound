import MapKit
import PhotosUI
import SwiftUI
import UIKit

struct PostRunSummaryView: View {
    @EnvironmentObject var measurementPreferences: MeasurementPreferences
    @EnvironmentObject var personalizationStore: PersonalizationStore
    @EnvironmentObject private var onboardingStore: OnboardingStore
    @EnvironmentObject private var tooltipCoordinator: TooltipCoordinator
    @Environment(\.analyticsManager) private var analyticsManager
    private let recordedSummary: ActivitySummary
    @ObservedObject var indoorDraft: IndoorActivityDraft
    var indoorLocation: IndoorWorkoutLocation?
    private var summary: ActivitySummary { indoorDraft.effectiveSummary(recordedSummary, type: activityType) }
    let activityType: ActivityType
    let weightKilograms: Double?
    let photos: [(UIImage, PhotoMetadata)]
    let reflection: FinishReflection
    private let recordedRecognitionPreviews: [RecognitionPreview]
    private var recognitionPreviews: [RecognitionPreview] { indoorDraft.reviewRecognitions(recordedRecognitionPreviews) }
    let guidanceReport: LiveGuidanceSessionReport
    let workoutID: String
    let completedWorkoutContext: CompletedWorkoutDisplayContext?
    let onGuidanceFeedback: (LiveGuidanceFeedback) -> Void
    let onDiscardPrompted: () -> Void
    let onSave: ([(UIImage, PhotoMetadata)], FinishReflection, Int?, String?) async -> Bool
    let onDiscard: () -> Void
    @State private var draftPhotos: [PostRunPhoto]
    @State private var selectedPhotoIDs: Set<UUID> = []
    @State private var previewedPhotoID: UUID?
    @State private var isCameraPresented = false
    @State private var importedPhotoItems: [PhotosPickerItem] = []
    @State private var isFeedbackPresented = false
    @State private var sessionEffortRating: Int?
    @State private var selectedEffort: RunEffort?
    @State private var continuationCapacity: ContinuationCapacity?
    @State private var selectedGuidanceFeedback: LiveGuidanceFeedback?
    @State private var isIndoorTotalsEditing = false
    @State private var isSubmitting = false
    @State private var didTrackSaveIneligible = false
    @State private var isWeightInputPresented = false
    @State private var isDiscardConfirmationPresented = false

    init(
        summary: ActivitySummary,
        indoorDraft: IndoorActivityDraft? = nil,
        indoorLocation: IndoorWorkoutLocation? = nil,
        activityType: ActivityType = .running,
        weightKilograms: Double? = nil,
        photos: [(UIImage, PhotoMetadata)],
        reflection: FinishReflection,
        recognitionPreviews: [RecognitionPreview],
        guidanceReport: LiveGuidanceSessionReport = .empty,
        workoutID: String = "freestyle-run",
        completedWorkoutContext: CompletedWorkoutDisplayContext? = nil,
        onGuidanceFeedback: @escaping (LiveGuidanceFeedback) -> Void = { _ in },
        onDiscardPrompted: @escaping () -> Void = {},
        onSave: @escaping ([(UIImage, PhotoMetadata)], FinishReflection, Int?, String?) async -> Bool,
        onDiscard: @escaping () -> Void
    ) {
        self.recordedSummary = summary
        self.indoorDraft = indoorDraft ?? IndoorActivityDraft()
        self.indoorLocation = indoorLocation
        self.activityType = activityType
        self.weightKilograms = weightKilograms
        self.photos = photos
        self.reflection = reflection
        self.recordedRecognitionPreviews = recognitionPreviews
        self.guidanceReport = guidanceReport
        self.workoutID = workoutID
        self.completedWorkoutContext = completedWorkoutContext
        self.onGuidanceFeedback = onGuidanceFeedback
        self.onDiscardPrompted = onDiscardPrompted
        self.onSave = onSave
        self.onDiscard = onDiscard
        _draftPhotos = State(initialValue: photos.map(PostRunPhoto.init))
    }

    private var saveEligibility: ActivitySaveEligibility {
        ActivitySaveEligibility.evaluate(
            durationSecs: summary.durationSecs,
            distanceM: summary.distanceM
        )
    }

    private var isSaveEligible: Bool {
        saveEligibility == .eligible
    }

    private var saveButtonTitle: String {
        isSaveEligible
            ? String(localized: "common.save", defaultValue: "Save")
            : String(localized: "summary.action.too_short", defaultValue: "Too short to save")
    }

    private var saveButtonAccessibilityLabel: String {
        isSaveEligible
            ? String(localized: "summary.action.save", defaultValue: "Save activity")
            : String(localized: "summary.action.too_short", defaultValue: "Too short to save")
    }

    private var ineligibleExplanation: String {
        String(localized: "summary.save.ineligible.explanation", defaultValue: "Record at least 5 minutes or 500 meters to save this activity.")
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            reviewContent
        }
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $isFeedbackPresented) {
            WorkoutFeedbackView(
                sessionEffortRating: $sessionEffortRating,
                showsSessionEffort: activityType == .running,
                selectedEffort: $selectedEffort,
                continuationCapacity: $continuationCapacity,
                selectedGuidanceFeedback: $selectedGuidanceFeedback,
                guidanceReport: guidanceReport
            )
        }
        .sheet(isPresented: $isWeightInputPresented) {
            CalorieWeightInputView()
                .environmentObject(measurementPreferences)
                .environmentObject(onboardingStore)
        }
        .onAppear {
            guard !isSaveEligible, !didTrackSaveIneligible else { return }
            didTrackSaveIneligible = true
            Task {
                await analyticsManager?.track(.init(.activitySaveIneligibleShown, properties: [
                    .activityType: .string(activityType.rawValue),
                    .durationBucket: .string(ProductAnalyticsBucket.duration(seconds: summary.durationSecs)),
                    .distanceBucket: .string(ProductAnalyticsBucket.distance(meters: summary.distanceM))
                ]))
            }
        }
        .overlay(alignment: .top) {
            HStack {
                closeButton
                Spacer()
                saveButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
        .fullScreenCover(isPresented: photoViewerPresented) {
            PostRunPhotoViewer(
                photos: draftPhotos,
                initialPhotoID: previewedPhotoID
            )
        }
        .fullScreenCover(isPresented: $isCameraPresented) {
            PostRunCameraView { image in
                draftPhotos.append(PostRunPhoto(image: image, metadata: finishPhotoMetadata))
                Task {
                    await analyticsManager?.track(.init(.photoCaptured, properties: [
                        .sourceType: .string("finish_review"),
                        .locationAttached: .boolean(finishPhotoMetadata.coordinate != nil),
                    ]))
                }
            }
        }
        .onChange(of: importedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(from: items) }
        }
        .alert(
            String(localized: "summary.discard.confirmation.title", defaultValue: "Discard unsaved activity?"),
            isPresented: $isDiscardConfirmationPresented
        ) {
            Button(String(localized: "summary.action.discard", defaultValue: "Discard activity"), role: .destructive) {
                onDiscard()
            }
            Button(
                String(localized: "summary.discard.confirmation.keep_editing", defaultValue: "Keep editing"),
                role: .cancel
            ) {}
        } message: {
            Text(String(
                localized: "summary.discard.confirmation.message",
                defaultValue: "This activity hasn’t been saved. If you close now, it will be permanently discarded."
            ))
        }
    }

    private var reviewContent: some View {
        VStack(spacing: 0) {
            mediaPager
            if indoorDraft.isIndoor {
                indoorWorkoutDetails
            } else {
                Text(String(localized: "summary.workout_details", defaultValue: "Workout details"))
                    .outboundTextStyle(.sectionHeading).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, OutboundSpacing.screen).padding(.top, OutboundSpacing.screen)
                statsSection
            }
            reflectionSection
            if isSaveEligible { feedbackEntryPoint }
            photoReviewSection
            if let primaryRecognition = recognitionPreviews.first { recognitionSection(primaryRecognition) }
            if activityType == .running, let cadence = summary.cadence {
                RunningCadenceChartView(summary: cadence)
                    .padding(.horizontal, 20)
            }
            if !isSaveEligible {
                saveEligibilitySection
            }
            if showsMotivationalHighlight { motivationSection }
        }
        .padding(.bottom, 24)
    }

    private var indoorWorkoutDetails: some View {
        IndoorWorkoutDetails(
            draft: indoorDraft,
            type: IndoorEquipmentType(activityType: activityType),
            summary: summary,
            energy: displayedEnergy,
            unitSystem: measurementPreferences.unitSystem,
            isEditing: $isIndoorTotalsEditing,
            onAddWeight: addCalorieWeightAction
        ) {
            indoorReadOnlyMetrics
        }
        .disabled(isSubmitting)
    }

    private var addCalorieWeightAction: (() -> Void)? {
        guard calorieEstimate.unavailableReason == .missingWeight else { return nil }
        return openCalorieWeight
    }

    private var closeButton: some View {
        Button {
            guard !isSubmitting else { return }
            if isSaveEligible {
                onDiscardPrompted()
                isDiscardConfirmationPresented = true
            } else {
                onDiscard()
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .bold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .disabled(isSubmitting)
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .background(.ultraThinMaterial, in: Circle())
        .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
        .accessibilityLabel(String(localized: "common.close", defaultValue: "Close"))
        .accessibilityIdentifier("ClosePostRunSummaryButton")
    }

    private var mediaPager: some View {
        TabView {
            if indoorDraft.isIndoor, let indoorLocation {
                IndoorWorkoutLocationMap(location: indoorLocation).tag("indoor")
            } else if summary.trackPoints.count > 1 {
                routeMap
                    .tag("route")
            }
            ForEach(draftPhotos) { photo in
                Image(uiImage: photo.image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .tag(photo.id.uuidString)
            }
            if summary.trackPoints.count <= 1 && draftPhotos.isEmpty && !(indoorDraft.isIndoor && indoorLocation != nil) {
                LinearGradient(
                    colors: [.orange.opacity(0.8), .red.opacity(0.6)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .tag("placeholder")
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: 280)
        .clipped()
        .overlay(alignment: .bottom) {
            LinearGradient(
                colors: [.clear, .black.opacity(0.55)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 120)
        }
    }

    private var statsSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SummaryStatColumn(
                    label: String(localized: "summary.stats.distance", defaultValue: "Distance"),
                    value: measurementPreferences.unitSystem.distanceValueString(meters: summary.distanceM),
                    unit: measurementPreferences.unitSystem.distanceUnit
                )
                Divider().frame(height: 48)
                SummaryStatColumn(
                    label: String(localized: "activity.metric.moving_time", defaultValue: "Moving Time"),
                    value: summary.durationSecs.formatted(),
                    unit: ""
                )
                if let pace = summary.avgPace {
                    Divider().frame(height: 48)
                    SummaryStatColumn(label: activityType == .cycling ? String(localized: "activity.metric.avg_speed", defaultValue: "Avg Speed") : String(localized: "summary.stats.avg_pace", defaultValue: "Avg Pace"), value: activityType == .cycling ? measurementPreferences.unitSystem.speedString(meters: summary.distanceM, seconds: Double(summary.durationSecs)) : pace.paceString(for: measurementPreferences.unitSystem), unit: "")
                }
            }

            Divider().padding(.vertical, 12)

            HStack(spacing: 0) {
                SummaryStatColumn(
                    label: String(localized: "activity.metric.elapsed_time", defaultValue: "Elapsed Time"),
                    value: (indoorDraft.isIndoor ? max(recordedSummary.durationSecs, Int(recordedSummary.endedAt.timeIntervalSince(recordedSummary.startedAt))) : max(summary.durationSecs, Int(summary.endedAt.timeIntervalSince(summary.startedAt)))).formatted(),
                    unit: ""
                )
                Divider().frame(height: 48)
                SummaryStatColumn(
                    label: String(localized: "summary.stats.elev_gain", defaultValue: "Elev Gain"),
                    value: measurementPreferences.unitSystem.elevationValueString(meters: summary.elevationGainM),
                    unit: measurementPreferences.unitSystem.elevationUnit
                )
                if activityType == .running, let average = summary.cadence?.averageStepsPerMinute {
                    Divider().frame(height: 48)
                    SummaryStatColumn(
                        label: String(localized: "running_cadence.average_label", defaultValue: "Avg. steps / min"),
                        value: average.formatted(.number),
                        unit: ""
                    )
                }
                if activityType == .walking, let walkingStepCount = summary.walkingStepCount {
                    Divider().frame(height: 48)
                    SummaryStatColumn(
                        label: String(localized: "activity.metric.steps", defaultValue: "Steps"),
                        value: walkingStepCount.formatted(.number),
                        unit: ""
                    )
                }
                Divider().frame(height: 48)
                if displayedEnergy == nil && calorieEstimate.unavailableReason == .missingWeight {
                    Button {
                        isWeightInputPresented = true
                        Task {
                            await analyticsManager?.track(.init(.preferenceChanged, properties: [
                                .changeType: .string("calorie_weight_prompt"),
                                .selectionType: .string("post_run_summary_opened"),
                            ]))
                        }
                    } label: {
                        SummaryStatColumn(
                            label: String(localized: "activity.metric.calories", defaultValue: "Calories"),
                            value: "—",
                            unit: ""
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(String(
                        localized: "activity.calories.add_weight.hint",
                        defaultValue: "Add your weight to calculate calories"
                    ))
                } else {
                    SummaryStatColumn(
                        label: String(localized: "activity.metric.calories", defaultValue: "Calories"),
                        value: displayedEnergy.map { kilocalories in
                            WorkoutCalorieEstimator.calorieValue(kilocalories)
                        } ?? "—",
                        unit: ""
                    )
                }
                if let averageHeartRate = summary.healthMetrics?.averageHeartRateBPM {
                    Divider().frame(height: 48)
                    SummaryStatColumn(label: String(localized: "summary.stats.avg_hr", defaultValue: "Avg HR"), value: "\(averageHeartRate)", unit: "bpm")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var indoorReadOnlyMetrics: some View {
        IndoorReviewMetric(label: String(localized: "activity.metric.elapsed_time", defaultValue: "Elapsed Time"),
                          value: max(recordedSummary.durationSecs, Int(recordedSummary.endedAt.timeIntervalSince(recordedSummary.startedAt))).formatted(), unit: "", alignsWithInput: isIndoorTotalsEditing)
        IndoorReviewMetric(label: String(localized: "summary.stats.elev_gain", defaultValue: "Elev Gain"),
                          value: measurementPreferences.unitSystem.elevationValueString(meters: summary.elevationGainM), unit: measurementPreferences.unitSystem.elevationUnit, alignsWithInput: isIndoorTotalsEditing)
        if activityType == .running, let average = summary.cadence?.averageStepsPerMinute {
            IndoorReviewMetric(label: String(localized: "running_cadence.average_label", defaultValue: "Avg. steps / min"), value: average.formatted(.number), unit: "", alignsWithInput: isIndoorTotalsEditing)
        }
        if activityType == .walking, let steps = summary.walkingStepCount {
            IndoorReviewMetric(label: String(localized: "activity.metric.steps", defaultValue: "Steps"), value: steps.formatted(.number), unit: "", alignsWithInput: isIndoorTotalsEditing)
        }
        if let heartRate = summary.healthMetrics?.averageHeartRateBPM {
            IndoorReviewMetric(label: String(localized: "summary.stats.avg_hr", defaultValue: "Avg HR"), value: heartRate.formatted(), unit: "bpm", alignsWithInput: isIndoorTotalsEditing)
        }
    }
    private var showsMotivationalHighlight: Bool {
        reflection.highlightKind != .completionDuration
    }
    private func openCalorieWeight() {
        guard calorieEstimate.unavailableReason == .missingWeight else { return }
        isWeightInputPresented = true
        Task { await analyticsManager?.track(.init(.preferenceChanged, properties: [
            .changeType: .string("calorie_weight_prompt"), .selectionType: .string("post_run_summary_opened")
        ])) }
    }

    private var displayedEnergy: Int? {
        indoorDraft.isIndoor ? indoorDraft.energy(summary: summary, type: activityType, weight: onboardingStore.latestWeightKilograms ?? weightKilograms) : calorieEstimate.kilocalories
    }

    private var calorieEstimate: WorkoutCalorieEstimate {
        WorkoutCalorieEstimator.estimate(
            for: summary,
            activityType: activityType,
            weightKilograms: onboardingStore.latestWeightKilograms ?? weightKilograms
        )
    }

    private var reflectionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let completedWorkoutContext {
                CompletedWorkoutTitleView(title: BuiltinWorkoutText.localized(completedWorkoutContext.workoutTitle),
                                          context: completedWorkoutContext, titleFont: .title2.bold())
            } else {
                Text(reflection.title)
                    .font(.title2.bold())
            }
            Text(reflection.body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let progressNote = reflection.progressNote {
                Text(progressNote)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsMotivationalHighlight {
                Text(reflection.highlight).font(.subheadline.bold()).foregroundStyle(.orange)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 8)
    }

    private func recognitionSection(_ preview: RecognitionPreview) -> some View {
        RecognitionHeroBadge(preview: preview, secondaryCount: recognitionPreviews.count - 1)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var motivationSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "figure.run.circle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            Text(reflection.highlight)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var feedbackEntryPoint: some View {
        Button {
            isFeedbackPresented = true
            Task {
                await analyticsManager?.track(.init(.workoutFeedbackOpened, properties: [
                    .sourceType: .string("finish_review")
                ]))
            }
        } label: {
            HStack(spacing: 12) {
                Label(String(localized: "workout.feedback.title", defaultValue: "Feedback"), systemImage: "bubble.left")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if sessionEffortRating != nil || selectedEffort != nil || selectedGuidanceFeedback != nil {
                    Image(systemName: "checkmark.circle.fill")
                        .accessibilityLabel(String(localized: "workout.feedback.added", defaultValue: "Feedback added"))
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
            }
            .padding(16)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
        .accessibilityIdentifier("WorkoutFeedbackButton")
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private var routeMapPosition: MapCameraPosition {
        let coords = summary.trackPoints.map(\.coordinate)
        let lats = coords.map(\.latitude)
        let lngs = coords.map(\.longitude)
        let center = CLLocationCoordinate2D(
            latitude: (lats.min()! + lats.max()!) / 2,
            longitude: (lngs.min()! + lngs.max()!) / 2
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max((lats.max()! - lats.min()!) * 1.6, 0.005),
            longitudeDelta: max((lngs.max()! - lngs.min()!) * 1.6, 0.005)
        )
        return .region(MKCoordinateRegion(center: center, span: span))
    }

    private var routeMap: some View {
        Map(position: .constant(routeMapPosition)) {
            ForEach(Array(summary.trackSegments.enumerated()), id: \.offset) { _, segment in
                MapPolyline(coordinates: segment.map(\.coordinate))
                    .stroke(.orange, lineWidth: 4)
            }
            ForEach(draftPhotos) { photo in
                if let coordinate = photo.metadata.coordinate {
                    Annotation(
                        String(localized: "activity.map.photo", defaultValue: "Activity photo"),
                        coordinate: coordinate
                    ) {
                        Image(uiImage: photo.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 42, height: 42)
                            .clipShape(Circle())
                            .overlay {
                                Circle()
                                    .stroke(.white, lineWidth: 1.5)
                            }
                            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .disabled(true)
    }

    private var finishPhotoMetadata: PhotoMetadata {
        PhotoMetadata(
            takenAt: Date(),
            paceAtShot: summary.avgPace,
            hrAtShot: summary.healthMetrics?.averageHeartRateBPM,
            distAtShot: summary.distanceM,
            coordinate: summary.trackPoints.last?.coordinate,
            captureContext: .paused
        )
    }

    private var photoReviewSection: some View {
        ActivityPhotoReviewSection(
            photos: draftPhotos,
            selectedPhotoIDs: $selectedPhotoIDs,
            importedPhotoItems: $importedPhotoItems,
            identifierPrefix: "Finish",
            onCapture: {
                Task {
                    await analyticsManager?.track(.init(.photoCaptureAttempted, properties: [
                        .sourceType: .string("finish_review")
                    ]))
                }
                isCameraPresented = true
            },
            onRemove: removeSelectedPhotos,
            onMove: movePhoto,
            thumbnail: finishPhotoThumbnail
        )
    }

    private var photoViewerPresented: Binding<Bool> {
        Binding(
            get: { previewedPhotoID != nil },
            set: { if !$0 { previewedPhotoID = nil } }
        )
    }

    private func finishPhotoThumbnail(_ photo: PostRunPhoto, index: Int) -> some View {
        ActivityPhotoThumbnail(
            caption: finishPhotoCaption(photo, index: index),
            isSelected: selectedPhotoIDs.contains(photo.id),
            action: { handlePhotoTap(photo) }
        ) {
            Image(uiImage: photo.image)
                .resizable()
                .scaledToFill()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(finishPhotoCaption(photo, index: index))
        .accessibilityIdentifier("FinishPhotoThumbnail-\(index)")
        .accessibilityAddTraits(selectedPhotoIDs.contains(photo.id) ? .isSelected : [])
        .accessibilityHint(String(localized: "summary.photos.long_press_hint", defaultValue: "Touch and hold to select; drag to reorder"))
    }

    private func handlePhotoTap(_ photo: PostRunPhoto) {
        if selectedPhotoIDs.isEmpty {
            previewedPhotoID = photo.id
            Task {
                await analyticsManager?.track(.init(.photoPreviewed, properties: [
                    .sourceType: .string("finish_review"),
                ]))
            }
        } else {
            togglePhotoSelection(photo.id)
        }
    }

    private func togglePhotoSelection(_ photoID: UUID) {
        tooltipCoordinator.dismiss(.photoManagement, outcome: "used")
        if selectedPhotoIDs.contains(photoID) {
            selectedPhotoIDs.remove(photoID)
        } else {
            selectedPhotoIDs.insert(photoID)
        }
    }

    private func removeSelectedPhotos() {
        let removedCount = selectedPhotoIDs.count
        draftPhotos.removeAll { selectedPhotoIDs.contains($0.id) }
        selectedPhotoIDs.removeAll()
        guard removedCount > 0 else { return }
        Task {
            await analyticsManager?.track(.init(.photoRemoved, properties: [
                .sourceType: .string("finish_review"),
            ]))
        }
    }

    private func movePhoto(_ sourceID: UUID, to destinationID: UUID) -> Bool {
        guard sourceID != destinationID,
              let sourceIndex = draftPhotos.firstIndex(where: { $0.id == sourceID }),
              let destinationIndex = draftPhotos.firstIndex(where: { $0.id == destinationID })
        else { return false }

        let photo = draftPhotos.remove(at: sourceIndex)
        draftPhotos.insert(photo, at: min(destinationIndex, draftPhotos.count))
        Task {
            await analyticsManager?.track(.init(.photoReordered, properties: [
                .sourceType: .string("finish_review"),
            ]))
        }
        return true
    }

    private func finishPhotoCaption(_ photo: PostRunPhoto, index: Int) -> String {
        if photo.isImported {
            // Imported photos carry a real capture time, so their caption is
            // driven by position in the activity rather than array position.
            switch photo.metadata.captureContext {
            case .preActivity:
                return String(localized: "activity.photos.start", defaultValue: "Start")
            case .paused:
                return String(localized: "activity.photos.finish", defaultValue: "Finish")
            case .active:
                return measurementPreferences.unitSystem.distanceString(meters: photo.metadata.distAtShot, fractionDigits: 1)
            }
        }
        if photo.metadata.captureContext == .preActivity {
            return String(localized: "activity.photos.start", defaultValue: "Start")
        }
        if index == draftPhotos.count - 1 || photo.metadata.captureContext == .paused {
            return String(localized: "activity.photos.finish", defaultValue: "Finish")
        }
        return measurementPreferences.unitSystem.distanceString(meters: photo.metadata.distAtShot, fractionDigits: 1)
    }

    private func importPhotos(from items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        await analyticsManager?.track(.init(.photoCaptureAttempted, properties: [
            .sourceType: .string("finish_photo_library"),
        ]))

        let placement = ActivityPhotoPlacementContext(summary: summary)
        var importedCount = 0
        var locatedCount = 0
        for item in items {
            guard let imported = await ActivityPhotoImporter.importItem(item) else { continue }
            let metadata = placement.metadata(for: imported)
            draftPhotos.append(PostRunPhoto(image: imported.image, metadata: metadata, isImported: true))
            importedCount += 1
            if metadata.coordinate != nil { locatedCount += 1 }
        }

        if importedCount > 0 {
            await analyticsManager?.track(.init(.photoCaptured, properties: [
                .sourceType: .string("finish_photo_library"),
                .locationAttached: .boolean(locatedCount > 0),
            ]))
        }

        importedPhotoItems = []
    }

    private var saveEligibilitySection: some View {
        Text(ineligibleExplanation)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.top, 12)
            .accessibilityIdentifier("PostRunSaveEligibilityExplanation")
    }

    private var saveButton: some View {
        Button {
            guard !isSubmitting, !isIndoorTotalsEditing, isSaveEligible else { return }
            isSubmitting = true
            if let selectedEffort {
                Task {
                    await personalizationStore.submitFeedback(
                        effort: selectedEffort,
                        continuationCapacity: continuationCapacity,
                        workoutID: workoutID,
                        activityID: nil
                    )
                }
            }
            if let selectedGuidanceFeedback {
                onGuidanceFeedback(selectedGuidanceFeedback)
            }
            Task {
                let didSave = await onSave(draftPhotos.map { ($0.image, $0.metadata) }, reflection, activityType == .running ? sessionEffortRating : nil, selectedEffort.map { $0 == .tooHard ? "tooHard" : $0 == .easy ? "feltEasy" : "completed" })
                if !didSave {
                    isSubmitting = false
                }
            }
        } label: {
            ZStack {
                Text(saveButtonTitle)
                    .font(.subheadline.weight(.bold))
                    .opacity(isSubmitting ? 0 : 1)

                if isSubmitting {
                    ProgressView()
                        .tint(.white)
                }
            }
            .frame(minWidth: 44)
            .padding(.horizontal, 12)
            .frame(height: 44)
        }
        .disabled(isSubmitting || isIndoorTotalsEditing || !isSaveEligible)
        .buttonStyle(.plain)
        .foregroundStyle(isSaveEligible ? .white : .secondary)
        .background(isSaveEligible ? Color.orange : Color(.tertiarySystemFill), in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
        .accessibilityLabel(saveButtonAccessibilityLabel)
        .accessibilityIdentifier("SavePostRunSummaryButton")
    }
}

struct PostRunPhoto: Identifiable {
    let id: UUID
    let image: UIImage
    let metadata: PhotoMetadata
    /// True when the photo came from the user's library rather than the
    /// in-app camera. Imported photos carry metadata recovered from EXIF.
    var isImported: Bool { metadata.isImported }

    init(id: UUID = UUID(), image: UIImage, metadata: PhotoMetadata, isImported: Bool = false) {
        self.id = id
        self.image = image
        var metadata = metadata
        metadata.isImported = metadata.isImported || isImported
        self.metadata = metadata
    }

    init(_ photo: (UIImage, PhotoMetadata)) {
        self.init(image: photo.0, metadata: photo.1)
    }
}

struct PostRunPhotoViewer: View {
    let photos: [PostRunPhoto]
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPhotoID: UUID

    init(photos: [PostRunPhoto], initialPhotoID: UUID?) {
        self.photos = photos
        _selectedPhotoID = State(initialValue: initialPhotoID ?? photos.first?.id ?? UUID())
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            TabView(selection: $selectedPhotoID) {
                ForEach(photos) { photo in
                    Image(uiImage: photo.image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tag(photo.id)
                        .accessibilityLabel(String(localized: "summary.photos.preview", defaultValue: "Activity photo"))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))

            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "common.close", defaultValue: "Close"))
            .accessibilityIdentifier("CloseFinishPhotoPreviewButton")
            .padding(.top, 12)
            .padding(.trailing, 16)
        }
    }
}

struct PostRunCameraView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraController()
    @State private var isCapturing = false
    let onCapture: (UIImage) -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreviewLayer(session: camera.session).ignoresSafeArea()

            VStack {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.title3.bold())
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityIdentifier("activity.photo.close")
                    Spacer()
                    Button { camera.flipCamera() } label: {
                        Image(systemName: "camera.rotate.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .foregroundStyle(.white)
                .padding()

                Spacer()

                Button {
                    guard !isCapturing else { return }
                    isCapturing = true
                    camera.capturePhoto { image in
                        DispatchQueue.main.async {
                            isCapturing = false
                            guard let image else { return }
                            onCapture(image)
                            dismiss()
                        }
                    }
                } label: {
                    Circle()
                        .fill(.white)
                        .frame(width: 72, height: 72)
                        .overlay(Circle().stroke(.white.opacity(0.65), lineWidth: 5).padding(-7))
                }
                .disabled(isCapturing)
                .accessibilityLabel(String(localized: "summary.photos.capture", defaultValue: "Take photo"))
                .padding(.bottom, 32)
            }
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}

#if DEBUG
struct DebugPostRunSummaryHarness: View {
    @State private var savedPhotoCount: Int?
    @State private var saveAttempts = 0
    @State private var effortRoundtripVerified = false

    var body: some View {
        PostRunSummaryView(
            summary: Self.summary,
            photos: Self.photos,
            reflection: FinishReflection(
                title: "Good finish",
                body: "You got the session done and kept the finish simple.",
                highlight: "Photos are ready to review.",
                progressNote: nil
            ),
            recognitionPreviews: [],
            onSave: { selectedPhotos, reflection, rating, quality in
                saveAttempts += 1
                if ProcessInfo.processInfo.arguments.contains("-OutboundDebugFailFirstEffortSave"), saveAttempts == 1 { return false }
                let receipt = ProcessInfo.processInfo.arguments.contains("-OutboundDebugReceiptRoundtrip")
                    ? PerformedWorkoutReference(policyVersion: "performed-workout-v1", issuanceId: "synthetic-issued", revision: String(repeating: "a", count: 64), plannedWorkoutId: "synthetic-slot", planVersionId: "synthetic-version", performedAsIssued: true, workoutEditId: nil, workoutRevision: nil) : nil
                var savedForCleanup: SavedActivity?
                do {
                    let saved = try await ActivityPersistence.shared.save(summary: Self.summary, photos: [], activityType: .running,
                        title: "Synthetic effort roundtrip", guideNudge: "", reflection: reflection, goal: nil, energyKilocalories: nil,
                        source: .outboundRecorded, gear: nil, manualEdits: nil, indoor: nil, cadence: nil, heartRateZones: nil,
                        recordingSession: nil, activityEventID: nil, followedRoute: nil, recognitionBadgeIDs: [], companionType: nil,
                        sessionEffortRating: rating, performedWorkoutReference: receipt, plannedWorkoutCompletionQuality: quality)
                    savedForCleanup = saved
                    let loaded = try await ActivityPersistence.shared.load().first { $0.id == saved.id }
                    let copied = saved.withRoute(saved.route)
                    let encoded = try JSONEncoder().encode(copied)
                    let decoded = try JSONDecoder().decode(SavedActivity.self, from: encoded)
                    let privateExtras = ActivityClientExtras(from: decoded)
                    effortRoundtripVerified = loaded != nil && loaded?.sessionEffortRating == rating && copied.sessionEffortRating == rating
                        && decoded.sessionEffortRating == rating && privateExtras.sessionEffortRating == rating
                        && loaded?.performedWorkoutReference == receipt && copied.performedWorkoutReference == receipt
                        && decoded.performedWorkoutReference == receipt && privateExtras.performedWorkoutReference == receipt
                        && privateExtras.plannedWorkoutCompletionQuality == quality
                    print("[planning_debug] saved_metadata_roundtrip verified=\(effortRoundtripVerified) receipt=\(receipt != nil) suitability=\(quality != nil)")
                    try await ActivityPersistence.shared.delete(saved)
                    savedForCleanup = nil
                    savedPhotoCount = selectedPhotos.count
                    return effortRoundtripVerified
                } catch {
                    print("[planning_debug] session_effort_roundtrip_failed category=local_persistence")
                    if let saved = savedForCleanup {
                        do { try await ActivityPersistence.shared.delete(saved) }
                        catch { print("[planning_debug] session_effort_cleanup_failed category=local_persistence") }
                    }
                    return false
                }
            },
            onDiscard: {}
        )
        .overlay(alignment: .topTrailing) {
            if let savedPhotoCount {
                Text("Saved \(savedPhotoCount) · effort persisted \(effortRoundtripVerified)")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 16)
                    .padding(.trailing, 16)
            }
        }
    }

    private static var summary: ActivitySummary {
        let start = Date().addingTimeInterval(-28 * 60)
        let route = [
            CLLocation(latitude: 37.7793, longitude: -122.4192),
            CLLocation(latitude: 37.7819, longitude: -122.4147),
            CLLocation(latitude: 37.7857, longitude: -122.4104)
        ]
        return ActivitySummary(
            startedAt: start,
            endedAt: Date(),
            durationSecs: 28 * 60,
            distanceM: 4820,
            avgPace: 348,
            elevationGainM: 34,
            trackPoints: route
        )
    }

    private static var photos: [(UIImage, PhotoMetadata)] {
        [photo(index: 1), photo(index: 2), photo(index: 3)]
    }

    private static func photo(index: Int) -> (UIImage, PhotoMetadata) {
        let offset = Double(index)
        let coordinate = CLLocationCoordinate2D(
            latitude: 37.7793 + offset * 0.002,
            longitude: -122.4192 + offset * 0.002
        )
        let metadata = PhotoMetadata(
            takenAt: Date().addingTimeInterval(offset * -180),
            paceAtShot: 348,
            hrAtShot: 142 + index,
            distAtShot: offset * 1100,
            coordinate: coordinate,
            captureContext: .active
        )
        return (debugPhoto(index: index), metadata)
    }

    private static func debugPhoto(index: Int) -> UIImage {
        let size = CGSize(width: 900, height: 1200)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let colors: [(UIColor, UIColor)] = [
                (.systemOrange, .systemBlue),
                (.systemGreen, .systemIndigo),
                (.systemPink, .systemTeal)
            ]
            let pair = colors[(index - 1) % colors.count]

            pair.0.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            pair.1.setFill()
            context.fill(CGRect(x: 0, y: size.height * 0.56, width: size.width, height: size.height * 0.44))

            UIColor.white.withAlphaComponent(0.95).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 104, y: 120, width: 210, height: 210))

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 78, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph
            ]
            "Run Photo\n\(index)".draw(
                in: CGRect(x: 84, y: 430, width: size.width - 168, height: 230),
                withAttributes: attributes
            )
        }
    }
}

#Preview {
    DebugPostRunSummaryHarness()
        .environmentObject(MeasurementPreferences())
}

#endif

private struct SummaryStatColumn: View {
    let label: String
    let value: String
    let unit: String

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value)
                    .font(.title.bold().monospacedDigit())
                if !unit.isEmpty {
                    Text(unit).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
