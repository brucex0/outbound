import Charts
import MapKit
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Main View

struct ActivityDetailView: View {
    let activity: SavedActivity
    private let eventAttribution: GroupActivityAttribution?
    private let usesStoredActivity: Bool
    private let sharedRouteSplits: TogetherActivitySplitsDTO?
    private let hasRecordedRouteTiming: Bool
    private let showsShareControl: Bool
    private let showsEditControl: Bool
    private let showsPrivateDetails: Bool
    private let explicitRoutePublicationActivityID: String?
    private let supplementalContent: AnyView?
    private let bottomContent: AnyView?
    private let socialIndoorArea: SocialIndoorAreaDTO?
    private let photoPlaceholderCount: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject var activityStore: ActivityStore
    @EnvironmentObject var measurementPreferences: MeasurementPreferences
    @EnvironmentObject var gearStore: GearStore
    @EnvironmentObject private var onboardingStore: OnboardingStore
    @EnvironmentObject private var recognitionStore: RecognitionStore
    @EnvironmentObject private var communityRouteStore: CommunityRouteStore
    @EnvironmentObject private var tooltipCoordinator: TooltipCoordinator
    @State private var shareDestination: ActivityDetailShareDestination?
    @State private var shareError: ShareRouteError?
    @State private var showSplits = false
    @State private var showElevationProfile = false
    @State private var isEditPresented = false
    @State private var confirmsDelete = false
    @State private var deleteFailed = false
    @State private var sheetDetent: ActivityDetailSheetDetent = .split
    @State private var sheetDragHeight: CGFloat?
    @State private var showsCollapsedSheetContent = false
    @State private var selectedPhotoPage = 0
    @State private var lightboxPhotoIndex: Int?
    @State private var isPublishRoutePresented = false
    @State private var publishedRouteMessage: String?
    @State private var groupEventOpenFailureID: UUID?
    @State private var hasTrackedSaveRouteExposure = false
    @State private var hasTrackedSharedSplitsExposure = false
    @State private var hasTrackedCalorieExposure = false
    @State private var hasTrackedSocialIndoorExposure = false

    init(
        activity: SavedActivity,
        eventAttribution: GroupActivityAttribution? = nil,
        usesStoredActivity: Bool = true,
        hasRecordedRouteTiming: Bool = true,
        sharedRouteSplits: TogetherActivitySplitsDTO? = nil,
        showsShareControl: Bool = true,
        showsEditControl: Bool = true,
        showsPrivateDetails: Bool = true,
        routePublicationActivityID: String? = nil,
        supplementalContent: AnyView? = nil,
        bottomContent: AnyView? = nil,
        photoPlaceholderCount: Int = 0,
        socialIndoorArea: SocialIndoorAreaDTO? = nil
    ) {
        self.socialIndoorArea = socialIndoorArea
        self.activity = activity
        self.eventAttribution = eventAttribution
        self.usesStoredActivity = usesStoredActivity
        self.hasRecordedRouteTiming = hasRecordedRouteTiming
        self.sharedRouteSplits = sharedRouteSplits
        self.showsShareControl = showsShareControl
        self.showsEditControl = showsEditControl
        self.showsPrivateDetails = showsPrivateDetails
        explicitRoutePublicationActivityID = routePublicationActivityID
        self.supplementalContent = supplementalContent
        self.bottomContent = bottomContent
        self.photoPlaceholderCount = max(0, photoPlaceholderCount)
    }

    private var currentActivity: SavedActivity {
        guard usesStoredActivity else { return activity }
        return activityStore.activity(id: activity.id) ?? activityStore.activityAfterJournalAdoption(activity.id) ?? activity
    }

    private var journalEntry: ActivityJournalEntry? {
        guard usesStoredActivity, showsPrivateDetails else { return nil }
        return activityStore.activityJournals[currentActivity.id]
    }

    private var startArea: ActivityStartArea? {
        guard usesStoredActivity, showsPrivateDetails else { return nil }
        return activityStore.activityStartAreas[currentActivity.id]
    }

    private var displayedStartArea: String? {
        currentActivity.hasRoute ? nil : startArea?.displayName
    }

    private var activityRecognitions: [ActivityRecognitionDisplay] {
        recognitionStore.activityDisplays(for: currentActivity.id)
    }

    private var unitSystem: MeasurementUnitSystem { measurementPreferences.unitSystem }

    private var routeCoordinates: [CLLocationCoordinate2D] {
        currentActivity.routeCoordinates
    }

    private var routeCoordinateSegments: [[CLLocationCoordinate2D]] {
        currentActivity.routeCoordinateSegments
    }

    private var routePublicationActivityID: String? {
        if let explicitRoutePublicationActivityID { return explicitRoutePublicationActivityID }
        guard usesStoredActivity else { return nil }
        return currentActivity.sync?.serverActivityId
            ?? currentActivity.sync?.clientActivityId
            ?? currentActivity.id.uuidString
    }

    private var canPublishRoute: Bool {
        currentActivity.hasRoute && routePublicationActivityID != nil
    }

    private var routePublicationEntrySource: String {
        usesStoredActivity ? "me_activity_detail" : "social_activity_detail"
    }

    // MARK: Computed values

    private var primaryStat: String {
        unitSystem.distanceString(meters: currentActivity.distanceM)
    }

    private var activityStats: [DetailActivityStat] {
        var stats = [
            DetailActivityStat(label: String(localized: "Distance"), value: primaryStat),
            DetailActivityStat(
                label: currentActivity.activityType == .cycling ? String(localized: "activity.metric.avg_speed", defaultValue: "Avg Speed") : String(localized: "activity.metric.avg_pace", defaultValue: "Avg Pace"),
                value: currentActivity.activityType == .cycling ? unitSystem.speedString(meters: currentActivity.distanceM, seconds: Double(currentActivity.durationSecs)) : currentActivity.activityType.plausibleAveragePace(
                    durationSeconds: Double(currentActivity.durationSecs),
                    distanceMeters: currentActivity.distanceM
                )?.paceString(for: unitSystem) ?? "—"
            ),
            DetailActivityStat(label: String(localized: "activity.metric.moving_time", defaultValue: "Moving Time"), value: currentActivity.durationSecs.formatted()),
            DetailActivityStat(label: String(localized: "activity.metric.elapsed_time", defaultValue: "Elapsed Time"), value: currentActivity.elapsedDurationSecs.formatted()),
        ]
        if currentActivity.activityType == .walking,
           let walkingStepCount = currentActivity.walkingStepCount {
            stats.append(DetailActivityStat(
                label: String(localized: "activity.metric.steps", defaultValue: "Steps"),
                value: walkingStepCount.formatted(.number)
            ))
        }
        if let kilocalories = displayedKilocalories {
            stats.append(DetailActivityStat(
                label: String(localized: "activity.metric.calories", defaultValue: "Calories"),
                value: WorkoutCalorieEstimator.calorieValue(kilocalories)
            ))
        }
        stats.append(
            DetailActivityStat(
                label: String(localized: "activity.metric.elevation_gain", defaultValue: "Elev Gain"),
                value: currentActivity.elevationGainM.map { unitSystem.elevationString(meters: $0) } ?? "—"
            )
        )
        return stats
    }

    private var calorieEstimate: WorkoutCalorieEstimate {
        WorkoutCalorieEstimator.estimate(
            for: currentActivity,
            weightKilograms: onboardingStore.latestWeightKilograms
        )
    }

    private var displayedKilocalories: Int? {
        if showsPrivateDetails { return calorieEstimate.kilocalories }
        return currentActivity.energyKilocalories.flatMap { $0 > 0 ? $0 : nil }
    }

    private var splits: [ActivitySplit] {
        if let sharedRouteSplits {
            let recorded = unitSystem == .metric ? sharedRouteSplits.metric : sharedRouteSplits.imperial
            return recorded.compactMap { split in
                guard split.distanceMeters.isFinite, split.distanceMeters > 0,
                      split.timeSeconds.isFinite, split.timeSeconds >= 0 else { return nil }
                return ActivitySplit(
                    number: split.number,
                    timeSeconds: Int(split.timeSeconds.rounded()),
                    pace: split.timeSeconds / (split.distanceMeters / 1000),
                    distanceMeters: split.distanceMeters,
                    elevationChangeM: split.elevationChangeM,
                    heartRateBPM: nil
                )
            }
        }
        // Shape-only previews use placeholder timestamps, which cannot establish pace.
        guard hasRecordedRouteTiming else { return [] }
        return computeSplits(from: currentActivity.routePoints, unitSystem: unitSystem)
    }

    private var paceSegments: [(startIndex: Int, endIndex: Int, pace: Double)] {
        guard hasRecordedRouteTiming else { return [] }
        return computePaceSegments(from: currentActivity.routePoints)
    }

    private var elevationProfilePoints: [ActivityElevationProfilePoint] {
        computeElevationProfilePoints(from: currentActivity.routePoints)
    }

    // MARK: Body

    var body: some View {
        GeometryReader { proxy in
            let sheetHeight = sheetDetent.height(in: proxy)
            let interactiveSheetHeight = sheetDragHeight ?? sheetHeight

            ZStack(alignment: .bottom) {
                backgroundMedia(bottomInset: interactiveSheetHeight, topInset: proxy.safeAreaInsets.top)

                activitySheet(height: interactiveSheetHeight, proxy: proxy)
                    .simultaneousGesture(sheetDragGesture(in: proxy))
            }
            .overlay(alignment: .bottom) {
                if groupEventOpenFailureID != nil {
                    Text(String(localized: "group.activity.open_error", table: "GroupActivity"))
                        .outboundTextStyle(.supporting)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, OutboundSpacing.screen)
                        .padding(.vertical, OutboundSpacing.compact)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.horizontal, OutboundSpacing.screen)
                        .padding(.bottom, proxy.safeAreaInsets.bottom + OutboundSpacing.screen)
                        .allowsHitTesting(false)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle(currentActivity.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: groupEventOpenFailureID) {
            guard let failureID = groupEventOpenFailureID else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if groupEventOpenFailureID == failureID { groupEventOpenFailureID = nil }
        }
        .task(id: currentActivity.id) {
            guard usesStoredActivity, showsPrivateDetails else { return }
            await activityStore.refreshActivityDetails(currentActivity.id)
            await activityStore.correctElevationIfNeeded(for: currentActivity.id)
        }
        .task(id: usesStoredActivity && showsPrivateDetails ? currentActivity.startAreaCoordinate : nil) {
            guard usesStoredActivity, showsPrivateDetails else { return }
            await activityStore.indexStartArea(for: currentActivity.id)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if showsShareControl {
                    Button {
                        shareDestination = .card(currentActivity)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(String(localized: "activity.share", defaultValue: "Share activity"))
                }

                if canPublishRoute {
                    Button {
                        openPublishRouteSheet()
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            Image(systemName: "map")
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 8, weight: .bold))
                                .offset(x: 3, y: 3)
                        }
                        .frame(width: 24, height: 24)
                    }
                    .accessibilityLabel(
                        String(
                            localized: "activity.route.publish.accessibility_label",
                            defaultValue: "Save route to the community"
                        )
                    )
                    .coordinatedTooltip(
                        .saveRoute,
                        isEligible: canPublishRoute && !isPublishRoutePresented,
                        text: String(localized: "tooltip.save_route", defaultValue: "Save this route to use again"),
                        arrowEdge: .top
                    )
                }

                if showsEditControl {
                    Button {
                        isEditPresented = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .accessibilityLabel(String(localized: "activity.edit", defaultValue: "Edit activity"))
                }

                if usesStoredActivity && showsPrivateDetails {
                    Button(role: .destructive) {
                        confirmsDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(String(localized: "activity.delete", defaultValue: "Delete activity"))
                }
            }
        }
        .confirmationDialog(
            String(localized: "activity.delete.title", defaultValue: "Delete this activity?"),
            isPresented: $confirmsDelete,
            titleVisibility: .visible
        ) {
            Button(String(localized: "activity.delete", defaultValue: "Delete activity"), role: .destructive) {
                deleteActivity()
            }
            Button(String(localized: "activity.cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "activity.delete.body", defaultValue: "It will be removed from this device and your synced history. This cannot be undone."))
        }
        .alert(
            String(localized: "activity.history.delete.failed.title", defaultValue: "Unable to Delete Activity"),
            isPresented: $deleteFailed
        ) {
            Button(String(localized: "common.ok", defaultValue: "OK"), role: .cancel) {}
        } message: {
            Text(String(localized: "activity.history.delete.failed.message", defaultValue: "This activity could not be deleted. Please try again."))
        }
        .sheet(isPresented: $isPublishRoutePresented) {
            PublishRouteSheet(activity: currentActivity) { name in
                guard let routePublicationActivityID else { return false }
                track(.init(.routePublishStarted, properties: [
                    .entrySource: .string(routePublicationEntrySource),
                ]))
                guard let route = await communityRouteStore.publish(
                    activityID: routePublicationActivityID,
                    name: name
                ) else {
                    track(.init(.routePublishFailed, properties: [
                        .entrySource: .string(routePublicationEntrySource),
                        .errorCategory: .string("request_failed"),
                    ]))
                    return false
                }
                track(.init(.routePublishCompleted, properties: [
                    .entrySource: .string(routePublicationEntrySource),
                ]))
                let successFormat = String(
                    localized: "activity.route.publish.success_format",
                    defaultValue: "%@ is now available to the community."
                )
                publishedRouteMessage = String(
                    format: successFormat,
                    locale: .autoupdatingCurrent,
                    route.name
                )
                return true
            }
        }
        .overlay(alignment: .top) {
            if let publishedRouteMessage {
                Text(publishedRouteMessage)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).shadow(radius: 8).padding(.top, 8)
            }
        }
        .task(id: publishedRouteMessage) {
            guard publishedRouteMessage != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            publishedRouteMessage = nil
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $shareDestination) { destination in
            switch destination {
            case .card(let activity):
                ActivitySharePreview(
                    activity: activity,
                    unitSystem: unitSystem,
                    source: .activityDetail,
                    indoorArea: showsPrivateDetails
                        ? activity.indoor?.workoutLocation.flatMap { SocialIndoorAreaDTO.coarsened($0) }
                        : socialIndoorArea
                )
            case .routeFile(let url):
                SystemShareSheet(activityItems: [url])
            }
        }
        .alert(item: $shareError) { error in
            Alert(title: Text(String(localized: "activity.share_route.unable", defaultValue: "Unable to Share Route")), message: Text(error.message))
        }
        .sheet(isPresented: $isEditPresented) {
            EditActivityView(
                activity: currentActivity,
                journal: usesStoredActivity && showsPrivateDetails ? (journalEntry ?? ActivityJournalEntry()) : nil,
                account: activityStore.activityAccountContext,
                startArea: startArea
            )
                .environmentObject(activityStore)
                .environmentObject(gearStore)
        }
        .fullScreenCover(isPresented: lightboxIsPresented) {
            ActivityPhotoLightbox(
                photos: currentActivity.photos,
                selectedIndex: $selectedPhotoPage,
                imageURL: { activityStore.imageURL(for: $0) },
                onZoom: { control in
                    track(.init(.photoZoomed, properties: [
                        .sourceType: .string("activity_detail"),
                        .control: .string(control),
                    ]))
                },
                onClose: { lightboxPhotoIndex = nil }
            )
        }
        .onChange(of: currentActivity.photos.count) { _, count in
            if count == 0 {
                selectedPhotoPage = 0
            } else if selectedPhotoPage >= count {
                selectedPhotoPage = max(0, count - 1)
            }
        }
        .onAppear {
            selectFirstLocatedPhotoIfNeeded()
            if !showsPrivateDetails, currentActivity.indoor?.isIndoor == true, !hasTrackedSocialIndoorExposure {
                hasTrackedSocialIndoorExposure = true
                track(.init(.featureExposed, properties: [
                    .feature: .string(socialIndoorArea == nil ? "social_indoor_run" : "social_indoor_area"),
                    .sourceType: .string("social_activity_detail"),
                ]))
            }
            if sharedRouteSplits != nil, !hasTrackedSharedSplitsExposure {
                hasTrackedSharedSplitsExposure = true
                track(.init(.featureExposed, properties: [
                    .feature: .string("social_activity_recorded_splits"),
                ]))
            }
            if !activityRecognitions.isEmpty {
                track(.init(.activityRecognitionViewed, properties: [
                    .sourceType: .string(routePublicationEntrySource),
                    .countBucket: .string(ProductAnalyticsBucket.count(activityRecognitions.count)),
                ]))
            }
            if displayedKilocalories != nil, !hasTrackedCalorieExposure {
                hasTrackedCalorieExposure = true
                track(.init(.featureExposed, properties: [
                    .feature: .string("completed_workout_calories"),
                    .sourceType: .string(routePublicationEntrySource),
                ]))
            }
            if canPublishRoute, !hasTrackedSaveRouteExposure {
                hasTrackedSaveRouteExposure = true
                track(.init(.featureExposed, properties: [
                    .feature: .string("save_route"),
                ]))
            }
        }
    }

    @ViewBuilder
    private func backgroundMedia(bottomInset: CGFloat, topInset: CGFloat) -> some View {
        if let socialIndoorArea {
            ActivityMapSurface(safeZone: ActivityMapSafeZone(bottomInset: bottomInset)) {
                SocialIndoorAreaMap(area: socialIndoorArea, captionTopInset: topInset)
            }.ignoresSafeArea()
        } else if showsPrivateDetails, currentActivity.indoor?.isIndoor == true, let location = currentActivity.indoor?.workoutLocation {
            ActivityMapSurface(safeZone: ActivityMapSafeZone(bottomInset: bottomInset)) {
                IndoorWorkoutLocationMap(location: location)
            }.ignoresSafeArea()
        } else if currentActivity.indoor?.isIndoor == true {
            IndoorWorkoutPlaceholder(isRunning: currentActivity.activityType == .running)
                .safeAreaPadding(.top, topInset)
                .safeAreaPadding(.bottom, bottomInset)
                .ignoresSafeArea()
        } else {
        ActivityRouteMapView(
            routeCoordinates: routeCoordinates,
            routeCoordinateSegments: routeCoordinateSegments,
            paceSegments: paceSegments,
            photos: currentActivity.photos,
            bottomInset: bottomInset,
            isRouteProminent: sheetDetent != .expanded,
            selectedPhotoID: selectedPhotoID,
            onPhotoSelected: { photoID in
                openPhotoPreview(photoID: photoID, sourceType: "route_annotation")
            }
        )
        .ignoresSafeArea()
        }
    }

    // MARK: - Sheet

    private func activitySheet(height: CGFloat, proxy: GeometryProxy) -> some View {
        let isExpandedHeight = height >= ActivityDetailSheetDetent.expanded.height(in: proxy) - 1
        let isShowingCollapsedSummary = showsCollapsedSheetContent && sheetDetent == .collapsed && sheetDragHeight == nil
        let topRadius: CGFloat = isExpandedHeight ? 0 : 22

        return VStack(spacing: 0) {
            sheetGrabber
                .padding(.top, 8)
                .padding(.bottom, sheetDetent == .collapsed ? 2 : 6)

            ZStack(alignment: .top) {
                collapsedSummary
                    .opacity(isShowingCollapsedSummary ? 1 : 0)
                    .allowsHitTesting(isShowingCollapsedSummary)

                ScrollView(showsIndicators: sheetDetent == .expanded) {
                    VStack(spacing: 0) {
                        if let supplementalContent {
                            supplementalContent
                        }
                        if usesStoredActivity, !activityRecognitions.isEmpty {
                            RecognitionActivitySection(previews: activityRecognitions)
                                .padding(.top, 14)
                        }
                        statsHeroSection
                        if showsPrivateDetails, showsMetadataSection { metadataSection }
                        if showsPrivateDetails, currentActivity.activityType == .running,
                           let cadence = currentActivity.cadence, !(cadence.samples ?? []).isEmpty {
                            RunningCadenceChartView(summary: cadence)
                                .padding(16)
                        }
                        elevationProfileSection
                        if !splits.isEmpty { splitsSection }
                        if showsPrivateDetails { guideHeroCard(currentActivity.reflection) }
                        if let bottomContent { bottomContent }
                    }
                    .padding(.bottom, proxy.safeAreaInsets.bottom + 24)
                }
                .scrollDisabled(sheetDetent != .expanded)
                .opacity(isShowingCollapsedSummary ? 0 : 1)
                .allowsHitTesting(!isShowingCollapsedSummary)
            }
            .animation(.easeInOut(duration: 0.16), value: isShowingCollapsedSummary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .background(Color(.systemBackground))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: topRadius, topTrailingRadius: topRadius))
        .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: -6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private var sheetGrabber: some View {
        Capsule()
            .fill(Color.secondary.opacity(0.35))
            .frame(width: 42, height: 5)
            .onTapGesture {
                showsCollapsedSheetContent = false
                sheetDetent = sheetDetent == .expanded ? .split : .expanded
            }
    }

    private var collapsedSummary: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(primaryStat)
                    .font(.title3.bold().monospacedDigit())
                CompletedWorkoutTitleView(title: showsPrivateDetails ? currentActivity.completedWorkoutDisplayTitle : currentActivity.title,
                                          context: showsPrivateDetails ? currentActivity.completedWorkoutDisplayContext : nil,
                                          titleFont: .caption)
                    .foregroundStyle(.secondary)
                if !showsPrivateDetails, currentActivity.indoor?.isIndoor == true {
                    SocialIndoorRunLabel(isRunning: currentActivity.activityType == .running)
                }
                GarminActivityAttribution(source: currentActivity.source, lineLimit: 1)
            }

            Spacer(minLength: 8)

            ForEach(activityStats.prefix(2)) { stat in
                VStack(alignment: .trailing, spacing: 2) {
                    Text(stat.value)
                        .font(.subheadline.bold().monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(stat.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            showsCollapsedSheetContent = false
            sheetDetent = .split
        }
    }

    private func sheetDragGesture(in proxy: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                if showsCollapsedSheetContent {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showsCollapsedSheetContent = false
                    }
                }

                let currentHeight = sheetDetent.height(in: proxy)
                let proposedHeight = currentHeight - value.translation.height
                let clampedHeight = min(
                    max(proposedHeight, sheetDetent.minimumHeight(in: proxy)),
                    sheetDetent.maximumHeight(in: proxy)
                )
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    sheetDragHeight = clampedHeight
                }
            }
            .onEnded { value in
                let projectedHeight = sheetDetent.height(in: proxy) - value.predictedEndTranslation.height
                let target = ActivityDetailSheetDetent.snapTarget(
                    from: sheetDetent,
                    translation: value.translation.height,
                    projectedHeight: projectedHeight,
                    in: proxy
                )
                let targetHeight = target.height(in: proxy)
                withAnimation(.snappy(duration: 0.28)) {
                    sheetDragHeight = targetHeight
                } completion: {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        sheetDetent = target
                        sheetDragHeight = nil
                    }
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showsCollapsedSheetContent = target == .collapsed
                    }
                }
            }
    }

    // MARK: - Elevation Profile

    @ViewBuilder
    private var elevationProfileSection: some View {
        if elevationProfilePoints.count > 1 {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.snappy) { showElevationProfile.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        Text(String(localized: "activity.elevation.section", defaultValue: "Elevation"))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if let elevationGainM = currentActivity.elevationGainM {
                            Text(unitSystem.elevationString(meters: elevationGainM))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showElevationProfile ? 180 : 0))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showElevationProfile {
                    VStack(alignment: .leading, spacing: 8) {
                        elevationChart
                        if let metadata = currentActivity.route?.elevationMetadata,
                           let attributionURL = URL(string: metadata.attributionURL) {
                            Link(
                                String(
                                    localized: "activity.elevation.terrain_attribution",
                                    defaultValue: "Terrain data from Mapzen and source agencies"
                                ),
                                destination: attributionURL
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .transition(.opacity)
                }
            }
            .background(Color(.systemBackground))
        }
    }

    private var elevationChart: some View {
        let yDomain = elevationChartDomain(points: elevationProfilePoints, unitSystem: unitSystem)
        let xDomain = elevationChartDistanceDomain(points: elevationProfilePoints, unitSystem: unitSystem)

        return Chart(elevationProfilePoints) { point in
            AreaMark(
                x: .value("Distance", unitSystem.distanceValue(meters: point.distanceMeters)),
                yStart: .value("Baseline", yDomain.lowerBound),
                yEnd: .value("Elevation", unitSystem.elevationValue(meters: point.altitudeMeters))
            )
            .foregroundStyle(Color.orange.opacity(0.14))

            LineMark(
                x: .value("Distance", unitSystem.distanceValue(meters: point.distanceMeters)),
                y: .value("Elevation", unitSystem.elevationValue(meters: point.altitudeMeters))
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.25, lineCap: .round, lineJoin: .round))
            .foregroundStyle(Color.orange)
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: [xDomain.lowerBound, xDomain.upperBound]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color(.separator).opacity(0.35))
                AxisValueLabel {
                    if let distance = value.as(Double.self) {
                        Text(distance, format: .number.precision(.fractionLength(0...1)))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartYAxis(.hidden)
        .chartOverlay(alignment: .topTrailing) { _ in
            Text("\(Int(yDomain.upperBound.rounded())) \(unitSystem.elevationUnit)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 112)
    }

    // MARK: - Stats Hero

    private var statsHeroSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                CompletedWorkoutTitleView(title: showsPrivateDetails ? currentActivity.completedWorkoutDisplayTitle : currentActivity.title,
                                          context: showsPrivateDetails ? currentActivity.completedWorkoutDisplayContext : nil,
                                          titleFont: .title3.weight(.bold), fallbackLineLimit: 2)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 20)
                if currentActivity.activityEventID != nil || eventAttribution != nil {
                    GroupActivityAttributionView(
                        eventID: currentActivity.activityEventID,
                        activityType: currentActivity.activityType.rawValue,
                        attribution: eventAttribution,
                        presentation: .subtitle,
                        onOpenFailure: { groupEventOpenFailureID = UUID() }
                    )
                    .padding(.horizontal, 20)
                }
                if !showsPrivateDetails, currentActivity.indoor?.isIndoor == true {
                    SocialIndoorRunLabel(isRunning: currentActivity.activityType == .running).padding(.horizontal, 20)
                }
                GarminActivityAttribution(source: currentActivity.source)
                    .padding(.horizontal, 20)

                if let companionType = currentActivity.companionType {
                    companionType.savedPill(dogs: currentActivity.dogs)
                        .padding(.horizontal, 20)
                }

                if usesStoredActivity && showsPrivateDetails {
                    NutritionBetaEntry(context: .completed(currentActivity))
                        .padding(.horizontal, OutboundSpacing.screen)
                }
            }

            if !currentActivity.photos.isEmpty || photoPlaceholderCount > 0 {
                activityPhotoStrip
            }
            if let journalEntry {
                ActivityJournalDetailSection(
                    entry: journalEntry,
                    isAccountJournal: activityStore.activityAccountContext.owner.hasPrefix("account:")
                )
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 20),
                    GridItem(.flexible(), spacing: 20),
                ],
                alignment: .leading,
                spacing: 18
            ) {
                ForEach(activityStats) { stat in
                    DetailStatCell(label: stat.label, value: stat.value)
                }
            }
            .padding(.horizontal, 28)
        }
        .padding(.top, 22)
        .padding(.bottom, 24)
        .background(Color(.systemBackground))
    }

    private var selectedPhotoID: UUID? {
        currentActivity.photos.indices.contains(selectedPhotoPage)
            ? currentActivity.photos[selectedPhotoPage].id
            : nil
    }

    private func selectFirstLocatedPhotoIfNeeded() {
        guard currentActivity.photos.indices.contains(selectedPhotoPage),
              currentActivity.photos[selectedPhotoPage].coordinate == nil,
              let locatedIndex = currentActivity.photos.firstIndex(where: { $0.coordinate != nil })
        else { return }
        selectedPhotoPage = locatedIndex
    }

    private var lightboxIsPresented: Binding<Bool> {
        Binding(
            get: { lightboxPhotoIndex != nil },
            set: { if !$0 { lightboxPhotoIndex = nil } }
        )
    }

    private var activityPhotoStrip: some View {
        ScrollViewReader { reader in
            ActivityPhotoCarousel(horizontalPadding: 20) {
                ForEach(Array(currentActivity.photos.enumerated()), id: \.element.id) { index, photo in
                    ActivityPhotoThumbnail(
                        caption: photoCaption(photo, index: index, compact: true),
                        isSelected: photo.id == selectedPhotoID,
                        action: {
                            if selectedPhotoPage == index {
                                openPhotoPreview(at: index, sourceType: "activity_detail_carousel")
                            } else {
                                withAnimation(.snappy) { selectedPhotoPage = index }
                            }
                        }
                    ) {
                        if let url = activityStore.imageURL(for: photo, thumbnailPixelHeight: 232) {
                            LocalImageView(url: url, maxPixelSize: 232) { Color(.secondarySystemBackground) }
                        }
                    }
                    .id(photo.id)
                    .accessibilityIdentifier("SavedActivityPhoto-\(index)")
                    .accessibilityLabel(photoCaption(photo, index: index, compact: false))
                    .accessibilityHint(photo.id == selectedPhotoID
                        ? String(localized: "activity.photos.open", defaultValue: "Open photo full screen")
                        : String(localized: "activity.photos.locate", defaultValue: "Show this photo on the map"))
                }
                ForEach(0..<photoPlaceholderCount, id: \.self) { _ in
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemBackground))
                        ProgressView()
                            .tint(.secondary)
                    }
                    .frame(width: 116, height: 104)
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: selectedPhotoPage) { _, index in
                guard currentActivity.photos.indices.contains(index) else { return }
                withAnimation(.snappy) { reader.scrollTo(currentActivity.photos[index].id, anchor: .center) }
            }
        }
    }

    private func openPhotoPreview(photoID: UUID, sourceType: String) {
        guard let index = currentActivity.photos.firstIndex(where: { $0.id == photoID }) else { return }
        openPhotoPreview(at: index, sourceType: sourceType)
    }

    private func openPhotoPreview(at index: Int, sourceType: String) {
        guard currentActivity.photos.indices.contains(index) else { return }
        selectedPhotoPage = index
        lightboxPhotoIndex = index
        track(.init(.photoPreviewed, properties: [
            .sourceType: .string(sourceType),
        ]))
    }

    private func photoCaption(_ photo: SavedPhoto, index: Int, compact: Bool) -> String {
        if index == 0 { return String(localized: "activity.photos.start", defaultValue: "Start") }
        if index == currentActivity.photos.count - 1 { return String(localized: "activity.photos.finish", defaultValue: "Finish") }
        let distance = unitSystem.distanceString(meters: photo.distAtShot, fractionDigits: 1)
        return compact ? distance : String(localized: "Photo at \(distance)")
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let area = displayedStartArea {
                ActivityMetadataRow(icon: "mappin", title: String(localized: "activity.start_area.title", defaultValue: "Start area"), detail: area)
            }

            if currentActivity.source.kind != .outbound {
                ActivityMetadataRow(
                    icon: sourceIcon,
                    title: sourceTitle,
                    detail: currentActivity.source.deviceName ?? sourceDetail
                )
            }

            if let gear = currentActivity.gear {
                ActivityMetadataRow(icon: "shoeprints.fill", title: String(localized: "activity.meta.shoes", defaultValue: "Shoes"), detail: gear.shoeName)
            }

            if currentActivity.indoor?.isIndoor == true {
                ActivityMetadataRow(icon: currentActivity.activityType == .cycling ? "figure.indoor.cycle" : "house", title: currentActivity.activityType == .cycling ? String(localized: "indoor.bike", defaultValue: "Stationary bike") : IndoorEquipmentType(activityType: currentActivity.activityType) != nil ? String(localized: "activity.meta.treadmill", defaultValue: "Treadmill") : String(localized: "indoor.workout", defaultValue: "Indoor workout"), detail: IndoorEquipmentType(activityType: currentActivity.activityType) != nil ? String(localized: "indoor.workout", defaultValue: "Indoor workout") : "")
            }

            if usesStoredActivity, showsPrivateDetails, AuthStore.currentUserId != nil,
               activityStore.activityAccountContext == ActivityAccountBoundary.current,
               let ownedActivity = activityStore.activity(id: currentActivity.id),
               EquipmentDisplayPhotoStore.hasCorrection(ownedActivity) {
                EquipmentDisplayPhotoSection(activity: ownedActivity, account: activityStore.activityAccountContext)
                    .id(activityStore.activityAccountContext.epoch)
            }

            if let cadence = currentActivity.cadence,
               cadence.averageStepsPerMinute != nil || cadence.maxStepsPerMinute != nil {
                ActivityMetadataRow(
                    icon: "metronome.fill",
                    title: currentActivity.activityType == .running
                        ? String(localized: "running_cadence.live_label", defaultValue: "Steps / min")
                        : String(localized: "activity.meta.cadence.title", defaultValue: "Cadence"),
                    detail: [
                        cadence.averageStepsPerMinute.map { String(format: (currentActivity.activityType == .running
                            ? String(localized: "running_cadence.average_format", defaultValue: "Avg %d steps / min")
                            : String(localized: "activity.meta.cadence.average", defaultValue: "Avg %d spm")), locale: .autoupdatingCurrent, $0) },
                        cadence.maxStepsPerMinute.map { String(format: (currentActivity.activityType == .running
                            ? String(localized: "running_cadence.maximum_format", defaultValue: "Max %d steps / min")
                            : String(localized: "activity.meta.cadence.maximum", defaultValue: "Max %d spm")), locale: .autoupdatingCurrent, $0) }
                    ].compactMap { $0 }.joined(separator: " • ")
                )
            }

            if let zones = currentActivity.heartRateZones {
                HeartRateZonesMiniView(summary: zones)
            }
        }
        .padding(16)
        .background(Color(.systemBackground))
    }

    private var showsMetadataSection: Bool {
        displayedStartArea != nil
            || currentActivity.source.kind != .outbound
            || currentActivity.gear != nil
            || currentActivity.indoor?.isIndoor == true
            || currentActivity.cadence?.averageStepsPerMinute != nil
            || currentActivity.cadence?.maxStepsPerMinute != nil
            || currentActivity.heartRateZones != nil
    }

    private var sourceTitle: String {
        if currentActivity.manualEdits != nil { return String(localized: "activity.source.edited", defaultValue: "Edited activity") }
        return currentActivity.source.displayName
    }

    private var sourceDetail: String {
        if let edits = currentActivity.manualEdits {
            return edits.editedFields.map { field in
                switch field {
                case "title": String(localized: "Title")
                case "date": String(localized: "Date")
                case "shoe": String(localized: "activity.meta.shoes", defaultValue: "Shoes")
                case "distance": String(localized: "indoor.metric.distance", defaultValue: "Distance")
                case "duration": String(localized: "indoor.metric.duration", defaultValue: "Workout time")
                case "calories": String(localized: "indoor.calories.label", defaultValue: "Calories")
                case "elevation": String(localized: "indoor.metric.elevation", defaultValue: "Elevation gain")
                default: field
                }
            }.joined(separator: ", ")
        }
        switch currentActivity.source.kind {
        case .outbound: return String(localized: "activity.source.outbound", defaultValue: "Recorded in Plainstride")
        case .appleHealth: return String(localized: "activity.source.apple_health", defaultValue: "Imported from Apple Health")
        case .garminViaHealth: return String(localized: "activity.source.garmin_via_health", defaultValue: "Garmin via Apple Health")
        case .garmin: return String(localized: "activity.source.garmin", defaultValue: "Imported from Garmin Connect")
        case .manual: return String(localized: "activity.source.manual", defaultValue: "Manual entry")
        case .strava: return String(localized: "activity.source.strava", defaultValue: "Imported from Strava")
        case .importedFile: return String(localized: "activity.source.imported_file", defaultValue: "Imported file")
        }
    }

    private var sourceIcon: String {
        if currentActivity.manualEdits != nil { return "pencil" }
        switch currentActivity.source.kind {
        case .outbound: return "iphone"
        case .appleHealth, .garminViaHealth: return "heart.text.square.fill"
        case .manual: return "square.and.pencil"
        case .garmin, .strava, .importedFile: return "doc.badge.arrow.up"
        }
    }

    // MARK: - Splits

    private var splitsSection: some View {
        let fastestPace = splits.map(\.pace).filter { $0 > 0 }.min() ?? 0
        let showElevation = splits.contains { $0.elevationChangeM != nil }

        return VStack(spacing: 0) {
            Button {
                let willShowSplits = !showSplits
                withAnimation(.snappy) { showSplits = willShowSplits }
                if willShowSplits {
                    track(.init(.activitySplitsViewed, properties: [
                        .sourceType: .string(usesStoredActivity ? "me_activity_detail" : "social_activity_detail"),
                        .countBucket: .string(ProductAnalyticsBucket.count(splits.count)),
                    ]))
                }
            } label: {
                HStack {
                    Text(String(localized: "activity.splits.title", defaultValue: "Splits"))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(splits.count) \(unitSystem.distanceUnit)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showSplits ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showSplits {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(unitSystem.distanceUnit.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, alignment: .leading)
                        Text(String(localized: "activity.splits.pace", defaultValue: "Pace"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 54, alignment: .leading)
                        Spacer()
                        if showElevation {
                            Text(String(localized: "activity.splits.elev", defaultValue: "Elev"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .trailing)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 8)

                    ForEach(splits) { split in
                        SplitRow(
                            split: split,
                            unitSystem: unitSystem,
                            paceFraction: splitPaceFraction(
                                pace: split.pace,
                                fastestPace: fastestPace
                            ),
                            showElevation: showElevation
                        )
                    }
                }
                .padding(.bottom, 10)
                .transition(.opacity)
            }
        }
        .background(Color(.systemBackground))
    }

    // MARK: - Guide Hero Card

    private func guideHeroCard(_ reflection: FinishReflection?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "figure.run.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text(reflection?.title ?? String(localized: "activity.guide.reflection_title", defaultValue: "A moment to reflect"))
                        .font(.subheadline.weight(.semibold))
                    Text(String(localized: "activity.guide.companion", defaultValue: "Your companion"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(reflection?.body ?? String(localized: "activity.guide.reflection_body", defaultValue: "You showed up and added another honest effort to your story. Notice what felt strong and carry that into the next one."))
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if !currentActivity.guideNudge.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(currentActivity.guideNudge)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(16)
        .background(Color.orange.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }

    private func track(_ event: ProductAnalyticsEvent) {
        guard let analyticsManager else { return }
        Task { await analyticsManager.track(event) }
    }

    private func deleteActivity() {
        Task {
            do {
                try await activityStore.delete(currentActivity)
                track(.init(.activityDeleted, properties: [
                    .sourceType: .string("activity_detail"),
                    .countBucket: .string(ProductAnalyticsBucket.count(1)),
                ]))
                dismiss()
            } catch {
                deleteFailed = true
            }
        }
    }

    private func openPublishRouteSheet() {
        let waitsForTipDismissal = tooltipCoordinator.isPresented(.saveRoute)
        tooltipCoordinator.dismiss(.saveRoute, outcome: "opened")
        guard waitsForTipDismissal else {
            isPublishRoutePresented = true
            return
        }
        Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            isPublishRoutePresented = true
        }
    }

    private func shareRoute(_ format: RouteExportFormat) {
        Task {
            do {
                let url = try await activityStore.exportRoute(for: currentActivity, format: format)
                shareDestination = .routeFile(url)
            } catch {
                shareError = ShareRouteError(message: error.localizedDescription)
            }
        }
    }
}

private struct PublishRouteSheet: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    let activity: SavedActivity
    let onPublish: (String) async -> Bool
    @State private var name: String
    @State private var isPublishing = false
    @State private var errorMessage: String?

    init(activity: SavedActivity, onPublish: @escaping (String) async -> Bool) {
        self.activity = activity
        self.onPublish = onPublish
        _name = State(initialValue: activity.title)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(
                    String(
                        localized: "activity.route.publish.name_label",
                        defaultValue: "Route name"
                    )
                ) {
                    TextField(
                        String(
                            localized: "activity.route.publish.name_prompt",
                            defaultValue: "Route name"
                        ),
                        text: $name
                    )
                    .outboundInputFocus($focusedInput, equals: "name")
                    .submitLabel(.done)
                    .inputSubmissionAnalytics(.routePublish)
                    .onSubmit { focusedInput = nil }
                }
                Section {
                    Label(
                        String(
                            localized: "activity.route.publish.discoverability",
                            defaultValue: "Everyone can discover and save this route."
                        ),
                        systemImage: "globe.americas.fill"
                    )
                    Text(
                        String(
                            localized: "activity.route.publish.privacy",
                            defaultValue: "Plainstride removes activity times and trims the beginning and end of longer routes before publishing."
                        )
                    )
                        .font(.footnote).foregroundStyle(.secondary)
                } header: {
                    Text(
                        String(
                            localized: "activity.route.publish.public_label",
                            defaultValue: "Public route"
                        )
                    )
                }
            }
            .navigationTitle(
                String(
                    localized: "activity.route.publish.title",
                    defaultValue: "Save Route"
                )
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(
                        isPublishing
                            ? String(
                                localized: "activity.route.publish.in_progress",
                                defaultValue: "Publishing…"
                            )
                            : String(
                                localized: "activity.route.publish.confirm",
                                defaultValue: "Publish"
                            )
                    ) {
                        focusedInput = nil
                        isPublishing = true
                        Task {
                            if await onPublish(name.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                dismiss()
                            } else {
                                isPublishing = false
                                withAnimation {
                                    errorMessage = String(
                                        localized: "activity.route.publish.error",
                                        defaultValue: "Route could not be published. Try again."
                                    )
                                }
                            }
                        }
                    }
                    .disabled(isPublishing || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .overlay(alignment: .top) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 8)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: errorMessage) {
            guard errorMessage != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation { errorMessage = nil }
        }
        .presentationDetents([.medium])
    }
}
// MARK: - Sheet Detents

private enum ActivityDetailSheetDetent: CaseIterable {
    case collapsed
    case split
    case expanded

    func height(in proxy: GeometryProxy) -> CGFloat {
        let availableHeight = proxy.size.height
        switch self {
        case .collapsed:
            return min(132 + proxy.safeAreaInsets.bottom, availableHeight * 0.28)
        case .split:
            return min(max(340, availableHeight * 0.48), availableHeight * 0.62)
        case .expanded:
            return maximumHeight(in: proxy)
        }
    }

    func minimumHeight(in proxy: GeometryProxy) -> CGFloat {
        Self.collapsed.height(in: proxy)
    }

    func maximumHeight(in proxy: GeometryProxy) -> CGFloat {
        proxy.size.height + proxy.safeAreaInsets.bottom
    }

    static func nearest(to height: CGFloat, in proxy: GeometryProxy) -> ActivityDetailSheetDetent {
        allCases.min {
            abs($0.height(in: proxy) - height) < abs($1.height(in: proxy) - height)
        } ?? .split
    }

    static func snapTarget(
        from current: ActivityDetailSheetDetent,
        translation: CGFloat,
        projectedHeight: CGFloat,
        in proxy: GeometryProxy
    ) -> ActivityDetailSheetDetent {
        if translation < -56 {
            switch current {
            case .collapsed:
                return .split
            case .split, .expanded:
                return .expanded
            }
        }

        if translation > 56 {
            switch current {
            case .collapsed:
                return .collapsed
            case .split:
                return .collapsed
            case .expanded:
                return .split
            }
        }

        return nearest(to: projectedHeight, in: proxy)
    }
}

// MARK: - Photo Lightbox

private struct ActivityPhotoLightbox: View {
    let photos: [SavedPhoto]
    @Binding var selectedIndex: Int
    let imageURL: (SavedPhoto) -> URL?
    let onZoom: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $selectedIndex) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    if let url = imageURL(photo) {
                        ZoomableActivityPhotoView(
                            url: url,
                            isActive: selectedIndex == index,
                            onZoom: onZoom
                        )
                            .padding(.vertical, 72)
                            .tag(index)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(lightboxCaption(photo, index: index))
                            .accessibilityHint(String(
                                localized: "activity.photos.zoom_hint",
                                defaultValue: "Pinch or double tap to zoom the photo"
                            ))
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack {
                HStack {
                    Text(String(localized: "Photo \(selectedIndex + 1) of \(photos.count)"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel(String(localized: "activity.photos.close", defaultValue: "Close photo"))
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)

                Spacer()

                if photos.indices.contains(selectedIndex) {
                    let photo = photos[selectedIndex]
                    Text(lightboxCaption(photo, index: selectedIndex))
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 24)
                }
            }
        }
        .statusBarHidden()
    }

    private func lightboxCaption(_ photo: SavedPhoto, index: Int) -> String {
        if index == 0 { return String(localized: "activity.photos.trailhead_start", defaultValue: "Trailhead start") }
        if index == photos.count - 1 { return String(localized: "activity.photos.finish_line", defaultValue: "Finish line") }
        return String(localized: "Activity moment \(index + 1)")
    }
}

private struct ZoomableActivityPhotoView: UIViewRepresentable {
    let url: URL
    let isActive: Bool
    let onZoom: (String) -> Void

    func makeUIView(context: Context) -> ZoomingPhotoScrollView {
        let scrollView = ZoomingPhotoScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.bouncesZoom = true
        scrollView.decelerationRate = .fast
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.panGestureRecognizer.isEnabled = false

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        context.coordinator.scrollView = scrollView
        context.coordinator.update(url: url, in: scrollView)
        return scrollView
    }

    func updateUIView(_ scrollView: ZoomingPhotoScrollView, context: Context) {
        context.coordinator.onZoom = onZoom
        context.coordinator.update(url: url, in: scrollView)
        if !isActive {
            context.coordinator.resetZoom(in: scrollView)
        }
    }

    static func dismantleUIView(_ uiView: ZoomingPhotoScrollView, coordinator: Coordinator) {
        coordinator.cancelImageLoad()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onZoom: onZoom)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: ZoomingPhotoScrollView?
        var onZoom: (String) -> Void

        private var representedURL: URL?
        private var localImageTask: Task<Void, Never>?

        init(onZoom: @escaping (String) -> Void) {
            self.onZoom = onZoom
        }

        func update(url: URL, in scrollView: ZoomingPhotoScrollView) {
            guard representedURL != url else { return }
            representedURL = url
            cancelImageLoad()
            resetZoom(in: scrollView)
            scrollView.imageView.image = ActivityPhotoCache.shared.cachedImage(for: url)
            if scrollView.imageView.image != nil { return }

            localImageTask = Task { @MainActor [weak self, weak scrollView] in
                let image = await ActivityPhotoCache.shared.image(for: url)
                guard let self,
                      let scrollView,
                      self.representedURL == url,
                      !Task.isCancelled else { return }
                scrollView.imageView.image = image
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? ZoomingPhotoScrollView)?.imageView
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            onZoom("pinch")
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let scrollView = scrollView as? ZoomingPhotoScrollView else { return }
            scrollView.panGestureRecognizer.isEnabled = scrollView.zoomScale > scrollView.minimumZoomScale + 0.01
            scrollView.centerZoomedImage()
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView else { return }
            onZoom("double_tap")

            if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 {
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
                return
            }

            let targetScale = min(2.5, scrollView.maximumZoomScale)
            let point = recognizer.location(in: scrollView.imageView)
            let width = scrollView.bounds.width / targetScale
            let height = scrollView.bounds.height / targetScale
            let zoomRect = CGRect(
                x: point.x - width / 2,
                y: point.y - height / 2,
                width: width,
                height: height
            )
            scrollView.zoom(to: zoomRect, animated: true)
        }

        func resetZoom(in scrollView: ZoomingPhotoScrollView) {
            guard scrollView.zoomScale != scrollView.minimumZoomScale else {
                scrollView.panGestureRecognizer.isEnabled = false
                return
            }
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: false)
            scrollView.panGestureRecognizer.isEnabled = false
            scrollView.contentOffset = .zero
            scrollView.centerZoomedImage()
        }

        func cancelImageLoad() {
            localImageTask?.cancel()
            localImageTask = nil
        }
    }
}

private final class ZoomingPhotoScrollView: UIScrollView {
    let imageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.backgroundColor = .black
        return imageView
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        addSubview(imageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == minimumZoomScale {
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
        }
        centerZoomedImage()
    }

    func centerZoomedImage() {
        let boundsSize = bounds.size
        var center = CGPoint(x: contentSize.width / 2, y: contentSize.height / 2)
        if contentSize.width < boundsSize.width {
            center.x = boundsSize.width / 2
        }
        if contentSize.height < boundsSize.height {
            center.y = boundsSize.height / 2
        }
        imageView.center = center
    }
}

// MARK: - Route Map

private struct ActivityRouteMapView: View {
    let routeCoordinates: [CLLocationCoordinate2D]
    let routeCoordinateSegments: [[CLLocationCoordinate2D]]
    let paceSegments: [(startIndex: Int, endIndex: Int, pace: Double)]
    let photos: [SavedPhoto]
    let bottomInset: CGFloat
    let isRouteProminent: Bool
    var selectedPhotoID: UUID? = nil
    let onPhotoSelected: (UUID) -> Void

    var body: some View {
        Group {
            if routeCoordinates.count > 1 {
                ActivityRouteMapRepresentable(
                    routeCoordinates: routeCoordinates,
                    routeCoordinateSegments: routeCoordinateSegments,
                    paceSegments: paceSegments,
                    photos: photos,
                    bottomInset: bottomInset,
                    isRouteProminent: isRouteProminent,
                    selectedPhotoID: selectedPhotoID,
                    onPhotoSelected: onPhotoSelected
                )
            } else {
                Color(.systemGroupedBackground)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "map")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text(String(localized: "activity.map.no_route", defaultValue: "No route data"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
            }
        }
    }
}

private struct ActivityRouteMapRepresentable: UIViewRepresentable {
    let routeCoordinates: [CLLocationCoordinate2D]
    let routeCoordinateSegments: [[CLLocationCoordinate2D]]
    let paceSegments: [(startIndex: Int, endIndex: Int, pace: Double)]
    let photos: [SavedPhoto]
    let bottomInset: CGFloat
    let isRouteProminent: Bool
    let selectedPhotoID: UUID?
    let onPhotoSelected: (UUID) -> Void

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.pointOfInterestFilter = .excludingAll
        mapView.isPitchEnabled = false
        mapView.backgroundColor = .secondarySystemBackground
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.routeCoordinates = routeCoordinates
        context.coordinator.routeCoordinateSegments = routeCoordinateSegments
        context.coordinator.paceSegments = paceSegments
        context.coordinator.photos = photos
        context.coordinator.bottomInset = bottomInset
        context.coordinator.isRouteProminent = isRouteProminent
        context.coordinator.selectedPhotoID = selectedPhotoID
        context.coordinator.onPhotoSelected = onPhotoSelected
        context.coordinator.refresh(mapView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPhotoSelected: onPhotoSelected)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var routeCoordinates: [CLLocationCoordinate2D] = []
        var routeCoordinateSegments: [[CLLocationCoordinate2D]] = []
        var paceSegments: [(startIndex: Int, endIndex: Int, pace: Double)] = []
        var photos: [SavedPhoto] = []
        var bottomInset: CGFloat = 0
        var isRouteProminent = true
        var selectedPhotoID: UUID?
        var onPhotoSelected: (UUID) -> Void

        private var previousRouteSignature: String?
        private var previousPhotoSignature: String?
        private var previousBottomInset: CGFloat?
        private var previousProminence: Bool?
        private var previousMapSize: CGSize?
        private var hasSetInitialRegion = false
        private var previousSelectedPhotoID: UUID?

        init(onPhotoSelected: @escaping (UUID) -> Void) {
            self.onPhotoSelected = onPhotoSelected
        }

        func refresh(_ mapView: MKMapView) {
            let segmentSignature = routeCoordinateSegments.map(\.count).map(String.init).joined(separator: ",")
            let routeSignature = "\(routeCoordinates.count)-\(segmentSignature)-\(routeCoordinates.first?.latitude ?? 0)-\(routeCoordinates.last?.longitude ?? 0)-\(isRouteProminent)"
            if routeSignature != previousRouteSignature {
                mapView.removeOverlays(mapView.overlays)
                addRouteOverlays(to: mapView)
                previousRouteSignature = routeSignature
            }

            let photoSignature = photos
                .map { "\($0.id.uuidString):\($0.relativePath):\($0.coordinate?.latitude.description ?? "nil"):\($0.coordinate?.longitude.description ?? "nil")" }
                .joined(separator: ",")
            if photoSignature != previousPhotoSignature {
                mapView.removeAnnotations(mapView.annotations)
                let annotations = photos.compactMap(ActivityRoutePhotoAnnotation.init(photo:))
                mapView.addAnnotations(annotations)
                ActivityDiagnosticLog.notice(.persistence, "Route photo annotations refreshed photos=\(ActivityDiagnosticLog.countBucket(photos.count)) pins=\(ActivityDiagnosticLog.countBucket(annotations.count))")
                previousPhotoSignature = photoSignature
            }

            if selectedPhotoID != previousSelectedPhotoID {
                updateSelectedPhoto(in: mapView)
                previousSelectedPhotoID = selectedPhotoID
            }

            let insetChanged = abs((previousBottomInset ?? -1) - bottomInset) > 6
            let prominenceChanged = previousProminence != isRouteProminent
            let sizeChanged = previousMapSize != mapView.bounds.size
            if mapView.bounds.width > 10,
               mapView.bounds.height > 10,
               insetChanged || prominenceChanged || sizeChanged || !hasSetInitialRegion {
                fitRoute(in: mapView, animated: hasSetInitialRegion)
                previousBottomInset = bottomInset
                previousProminence = isRouteProminent
                previousMapSize = mapView.bounds.size
                hasSetInitialRegion = true
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? ActivityRoutePolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }

            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.strokeColor = polyline.strokeColor
            renderer.lineWidth = polyline.lineWidth
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let photoAnnotation = annotation as? ActivityRoutePhotoAnnotation else { return nil }
            let identifier = "activity-photo"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? ActivityRoutePhotoAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            if let photoView = view as? ActivityRoutePhotoAnnotationView {
                photoView.setImage(from: photoAnnotation.imageURL)
                photoView.displayPriority = .required
                photoView.transform = photoAnnotation.photoID == selectedPhotoID
                    ? CGAffineTransform(scaleX: 1.22, y: 1.22)
                    : .identity
                photoView.isAccessibilityElement = true
                photoView.accessibilityLabel = String(
                    localized: "activity.map.photo",
                    defaultValue: "Activity photo"
                )
                photoView.accessibilityHint = String(
                    localized: "activity.photos.open",
                    defaultValue: "Open photo full screen"
                )
            }
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let photoAnnotation = view.annotation as? ActivityRoutePhotoAnnotation else { return }
            onPhotoSelected(photoAnnotation.photoID)
            DispatchQueue.main.async {
                mapView.deselectAnnotation(photoAnnotation, animated: false)
            }
        }

        private func updateSelectedPhoto(in mapView: MKMapView) {
            for annotation in mapView.annotations {
                guard let photoAnnotation = annotation as? ActivityRoutePhotoAnnotation,
                      let view = mapView.view(for: annotation) else { continue }
                UIView.animate(withDuration: 0.22) {
                    view.transform = photoAnnotation.photoID == self.selectedPhotoID
                        ? CGAffineTransform(scaleX: 1.22, y: 1.22)
                        : .identity
                }
            }
            guard let selectedPhotoID,
                  let annotation = mapView.annotations.compactMap({ $0 as? ActivityRoutePhotoAnnotation })
                    .first(where: { $0.photoID == selectedPhotoID }) else { return }
            mapView.setCenter(annotation.coordinate, animated: true)
        }

        private func addRouteOverlays(to mapView: MKMapView) {
            guard routeCoordinates.count > 1 else { return }

            if routeCoordinateSegments.count > 1 {
                for coordinates in routeCoordinateSegments where coordinates.count > 1 {
                    let shadow = ActivityRoutePolyline(coordinates: coordinates, count: coordinates.count)
                    shadow.strokeColor = UIColor.black.withAlphaComponent(0.18)
                    shadow.lineWidth = isRouteProminent ? 8 : 6
                    mapView.addOverlay(shadow, level: .aboveRoads)

                    let route = ActivityRoutePolyline(coordinates: coordinates, count: coordinates.count)
                    route.strokeColor = .systemOrange
                    route.lineWidth = isRouteProminent ? 5 : 4
                    mapView.addOverlay(route, level: .aboveRoads)
                }
                return
            }

            let shadow = ActivityRoutePolyline(coordinates: routeCoordinates, count: routeCoordinates.count)
            shadow.strokeColor = UIColor.black.withAlphaComponent(0.18)
            shadow.lineWidth = isRouteProminent ? 8 : 6
            mapView.addOverlay(shadow, level: .aboveRoads)

            if paceSegments.isEmpty {
                let route = ActivityRoutePolyline(coordinates: routeCoordinates, count: routeCoordinates.count)
                route.strokeColor = .systemOrange
                route.lineWidth = isRouteProminent ? 5 : 4
                mapView.addOverlay(route, level: .aboveRoads)
                return
            }

            for segment in paceSegments {
                guard segment.startIndex < routeCoordinates.count,
                      segment.endIndex < routeCoordinates.count,
                      segment.endIndex > segment.startIndex else { continue }
                let coordinates = Array(routeCoordinates[segment.startIndex...segment.endIndex])
                let route = ActivityRoutePolyline(coordinates: coordinates, count: coordinates.count)
                route.strokeColor = paceUIColor(segment.pace)
                route.lineWidth = isRouteProminent ? 5 : 4
                mapView.addOverlay(route, level: .aboveRoads)
            }
        }

        private func fitRoute(in mapView: MKMapView, animated: Bool) {
            guard routeCoordinates.count > 1 else { return }
            guard mapView.bounds.width > 10, mapView.bounds.height > 10 else { return }

            var mapRect = MKMapRect.null
            for coordinate in routeCoordinates {
                let point = MKMapPoint(coordinate)
                let pointRect = MKMapRect(x: point.x, y: point.y, width: 1, height: 1)
                mapRect = mapRect.union(pointRect)
            }

            if mapRect.width < 250 {
                mapRect = mapRect.insetBy(dx: -250, dy: 0)
            }
            if mapRect.height < 250 {
                mapRect = mapRect.insetBy(dx: 0, dy: -250)
            }

            let mapHeight = max(mapView.bounds.height, 1)
            let topInset = isRouteProminent ? CGFloat(104) : CGFloat(72)
            let minimumRouteViewportHeight = max(160, mapHeight * 0.20)
            let maximumBottomInset = max(0, mapHeight - topInset - minimumRouteViewportHeight)
            let clampedBottom = min(bottomInset + 40, maximumBottomInset)
            let padding = UIEdgeInsets(top: topInset, left: 40, bottom: clampedBottom, right: 40)
            mapView.setVisibleMapRect(mapRect, edgePadding: padding, animated: animated)
        }
    }
}

private final class ActivityRoutePolyline: MKPolyline {
    var strokeColor: UIColor = .systemOrange
    var lineWidth: CGFloat = 5
}

private final class ActivityRoutePhotoAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let photoID: UUID
    let imageURL: URL

    init?(photo: SavedPhoto) {
        guard let photoCoordinate = photo.coordinate else { return nil }
        photoID = photo.id
        imageURL = ActivityPhotoCache.shared.renderedURL(
            for: photo,
            thumbnailPixelHeight: ActivityRoutePhotoAnnotationView.thumbnailPixelHeight
        )
        coordinate = CLLocationCoordinate2D(
            latitude: photoCoordinate.latitude,
            longitude: photoCoordinate.longitude
        )
        super.init()
    }
}

private final class ActivityRoutePhotoAnnotationView: MKAnnotationView {
    static let thumbnailPixelHeight: CGFloat = 84

    private let thumbnailView = UIImageView()
    private var representedImageURL: URL?
    private var imageLoadTask: Task<Void, Never>?

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 42, height: 42)
        centerOffset = CGPoint(x: 0, y: -21)
        collisionMode = .circle
        canShowCallout = false

        thumbnailView.frame = bounds
        thumbnailView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.layer.cornerRadius = 21
        thumbnailView.layer.borderColor = UIColor.white.cgColor
        thumbnailView.layer.borderWidth = 1.5
        addSubview(thumbnailView)

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageLoadTask?.cancel()
        imageLoadTask = nil
        representedImageURL = nil
        showPlaceholder()
    }

    func setImage(from url: URL) {
        imageLoadTask?.cancel()
        imageLoadTask = nil
        representedImageURL = url

        if let image = ActivityPhotoCache.shared.cachedImage(for: url, maxPixelSize: Self.thumbnailPixelHeight) {
            setThumbnail(image)
            return
        }

        showPlaceholder()
        imageLoadTask = Task { @MainActor [weak self] in
            let image = await ActivityPhotoCache.shared.image(for: url, maxPixelSize: Self.thumbnailPixelHeight)
            guard let self, !Task.isCancelled, self.representedImageURL == url else { return }
            if let image {
                self.setThumbnail(image)
            }
        }
    }

    private func showPlaceholder() {
        setThumbnail(nil)
    }

    private func setThumbnail(_ image: UIImage?) {
        thumbnailView.image = image ?? UIImage(systemName: "camera.fill")
        thumbnailView.tintColor = .white
        thumbnailView.backgroundColor = image == nil ? .systemOrange : .secondarySystemBackground
    }
}

// MARK: - Split Model

private struct ActivitySplit: Identifiable {
    let number: Int
    let timeSeconds: Int
    let pace: Double
    let distanceMeters: Double
    let elevationChangeM: Double?
    let heartRateBPM: Int?
    var id: Int { number }
}

private struct ActivityElevationProfilePoint: Identifiable {
    let id: Int
    let distanceMeters: Double
    let altitudeMeters: Double
}

// MARK: - Split Row

private struct SplitRow: View {
    let split: ActivitySplit
    let unitSystem: MeasurementUnitSystem
    let paceFraction: Double
    let showElevation: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text("\(split.number)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .leading)

            Text(split.pace.paceString(for: unitSystem))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.primary)
                .frame(width: 54, alignment: .leading)

            GeometryReader { proxy in
                let barWidth = max(18, proxy.size.width * paceFraction)
                Capsule()
                    .fill(Color.blue)
                    .frame(width: barWidth, height: 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(height: 18)

            if showElevation {
                Text(split.elevationChangeM.map { signedElevationString(meters: $0, unitSystem: unitSystem) } ?? "--")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 3)
    }
}

// MARK: - Helper Types

private struct ShareRouteError: Identifiable {
    let id = UUID()
    let message: String
}

private enum ActivityDetailShareDestination: Identifiable {
    case card(SavedActivity)
    case routeFile(URL)

    var id: String {
        switch self {
        case .card(let activity): "card-\(activity.id)"
        case .routeFile(let url): "route-\(url)"
        }
    }
}

private struct DetailActivityStat: Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

private struct DetailStatCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ActivityMetadataRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.orange)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail.isEmpty ? "--" : detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
        }
    }
}

private struct HeartRateZonesMiniView: View {
    let summary: ActivityHeartRateZoneSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Heart-rate zones", systemImage: "heart.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("Max \(summary.estimatedMaxHeartRate)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 3) {
                ForEach(summary.zones) { zone in
                    Capsule()
                        .fill(zone.seconds > 0 ? Color.orange : Color(.tertiarySystemFill))
                        .frame(maxWidth: .infinity)
                        .frame(height: 8)
                }
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private enum EditableActivityPhoto: Identifiable {
    case saved(SavedPhoto)
    case added(PostRunPhoto)

    var id: UUID {
        switch self { case .saved(let photo): photo.id; case .added(let photo): photo.id }
    }
    var captureContext: PhotoCaptureContext {
        switch self { case .saved(let photo): photo.captureContext; case .added(let photo): photo.metadata.captureContext }
    }
    var distance: Double {
        switch self { case .saved(let photo): photo.distAtShot; case .added(let photo): photo.metadata.distAtShot }
    }
}

private struct EditActivitySaveButtonStyle: ButtonStyle {
    @Environment(\.outboundTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        // Resolve the ink and fill together, including while a save is in flight.
        let kind: OutboundButtonKind = isEnabled ? .primary : .secondary

        configuration.label
            .outboundTextStyle(.button)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, OutboundSpacing.standard)
            .padding(.vertical, OutboundSpacing.compact)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(kind.foreground(in: theme))
            .background(kind.surface(in: theme), in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(isEnabled && configuration.isPressed ? 0.98 : 1)
    }
}

private struct EditActivityView: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject var activityStore: ActivityStore
    @EnvironmentObject var gearStore: GearStore

    @EnvironmentObject var measurementPreferences: MeasurementPreferences
    @State private var activity: SavedActivity
    @State private var title: String
    @State private var startedAt: Date
    @State private var distanceText: String
    @State private var hoursText: String
    @State private var minutesText: String
    @State private var secondsText: String
    @State private var initialDistanceText = ""
    @State private var units: MeasurementUnitSystem = .metric
    @State private var confirmDiscard = false
    @State private var showsJournalConflict = false
    @State private var latestJournal: ActivityJournalEntry?
    @State private var showsMergedActivity = false
    @State private var openedJournal: ActivityJournalEntry?
    @State private var startAreaDraft: ActivityStartAreaDraft
    @State private var showsStartAreaEditor = false
    @State private var latestStartArea: ActivityStartArea?
    @State private var showsStartAreaConflict = false
    @State private var showsJournalFields = false
    @State private var didTrackJournalExpansion = false
    @State private var editorAccount: ActivityAccountContext
    @State private var journalNote: String
    @State private var journalTagsText: String
    @State private var shoeID: UUID?
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var draftPhotos: [EditableActivityPhoto]
    @State private var selectedPhotoIDs: Set<UUID> = []
    @State private var importedPhotoItems: [PhotosPickerItem] = []
    @State private var isCameraPresented = false
    @State private var previewedPhotoID: UUID?
    @State private var isImporting = false
    @EnvironmentObject private var tooltipCoordinator: TooltipCoordinator

    init(activity: SavedActivity, journal: ActivityJournalEntry?, account: ActivityAccountContext, startArea: ActivityStartArea?) {
        _activity = State(initialValue: activity)
        _openedJournal = State(initialValue: journal)
        _startAreaDraft = State(initialValue: ActivityStartAreaDraft(startArea))
        _editorAccount = State(initialValue: account)
        _journalNote = State(initialValue: journal?.note ?? "")
        _journalTagsText = State(initialValue: journal?.tags.joined(separator: ", ") ?? "")
        _draftPhotos = State(initialValue: activity.photos.map(EditableActivityPhoto.saved))
        _title = State(initialValue: activity.title)
        _startedAt = State(initialValue: activity.startedAt)
        _distanceText = State(initialValue: String(format: "%.2f", activity.distanceM / 1000))
        _hoursText = State(initialValue: String(activity.durationSecs / 3600))
        _minutesText = State(initialValue: String(activity.durationSecs / 60 % 60))
        _secondsText = State(initialValue: String(activity.durationSecs % 60))
        _shoeID = State(initialValue: activity.gear?.shoeID)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    editorCard("Activity") {
                        LabeledContent("Title") {
                            TextField("Title", text: $title)
                                .outboundInputFocus($focusedInput, equals: "title")
                                .submitLabel(.done)
                                .inputSubmissionAnalytics(.activityEdit)
                                .onSubmit { focusedInput = nil }
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("EditActivityTitle")
                        }
                        DatePicker("Date", selection: $startedAt)
                    }

                    ActivityPhotoReviewSection(
                        photos: draftPhotos,
                        selectedPhotoIDs: $selectedPhotoIDs,
                        importedPhotoItems: $importedPhotoItems,
                        identifierPrefix: "EditActivity",
                        onCapture: {
                            trackPhoto(.photoCaptureAttempted)
                            isCameraPresented = true
                        },
                        onRemove: removeSelectedPhotos,
                        onMove: movePhoto,
                        thumbnail: photoThumbnail
                    )
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))

                    if openedJournal != nil {
                        journalDisclosure
                    }
                    if canEditStartArea {
                        startAreaRow
                    }

                    editorCard("activity.edit.details") {
                        HStack {
                            Text("Distance")
                            Spacer()
                            TextField("Distance", text: $distanceText)
                                .submitLabel(.done)
                                .onSubmit { focusedInput = nil }
                                .outboundInputFocus($focusedInput, equals: "distanceText")
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                            Text(units.distanceUnit).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading) {
                            Text("Duration")
                            HStack {
                                durationInput("activity.edit.hours", text: $hoursText, focusID: "hours")
                                durationInput("activity.edit.minutes", text: $minutesText, focusID: "minutes")
                                durationInput("activity.edit.seconds", text: $secondsText, focusID: "seconds")
                            }
                        }
                        LabeledContent("session.metric.average_pace", value: pacePreview)
                        if !validMetrics {
                            Text("activity.edit.invalid").font(.caption).foregroundStyle(.red)
                        }
                    }

                    editorCard("Gear") {
                        Picker("Shoes", selection: $shoeID) {
                            Text("None").tag(UUID?.none)
                            ForEach(gearStore.activeShoes) { shoe in
                                Text(shoe.displayName).tag(Optional(shoe.id))
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .outboundDismissKeyboardOnOutsideTap(isEnabled: focusedInput != nil) { focusedInput = nil }
            .disabled(isSaving || isImporting)
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await save() }
                } label: {
                    Text(isSaving ? String(localized: "Saving…") : String(localized: "activity.edit.save"))
                }
                .buttonStyle(EditActivitySaveButtonStyle())
                .disabled(isSaving || isImporting || !canSave)
                .padding()
                .background(.bar)
            }
            .navigationTitle("Edit Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasChanges { confirmDiscard = true } else { dismiss() } }
                        .disabled(isSaving || isImporting)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges || isSaving || isImporting)
        .onChange(of: activityStore.activityAccountContext) { _, account in
            if account != editorAccount { dismiss() }
        }
        .onChange(of: canEditStartArea) { _, canEdit in
            guard !canEdit else { return }
            showsStartAreaEditor = false
            showsStartAreaConflict = false
            latestStartArea = nil
            startAreaDraft = ActivityStartAreaDraft(startAreaDraft.baseline)
        }
        .onAppear {
            guard initialDistanceText.isEmpty else { return }
            units = measurementPreferences.unitSystem
            distanceText = units.distanceValueString(meters: activity.distanceM)
            initialDistanceText = distanceText
            Task { await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("activity_editor")
            ])) }
        }
        .outboundInputBoundary(isActive: !confirmDiscard && !showsJournalConflict && !showsMergedActivity)
        .confirmationDialog("activity.edit.discard", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("activity.edit.discard.action", role: .destructive) { dismiss() }
            Button("Cancel", role: .cancel) {}
        }
        .alert(
            String(localized: "activity.journal.conflict.title", defaultValue: "Journal updated"),
            isPresented: $showsJournalConflict,
            presenting: latestJournal
        ) { latest in
            Button(String(localized: "activity.journal.conflict.review", defaultValue: "Review combined draft")) {
                guard let journalEdit else { return }
                let review = journalEdit.reviewDraft(including: latest)
                openedJournal = latest
                journalNote = review.note
                journalTagsText = review.tags.joined(separator: ", ")
                showsJournalFields = true
            }
            Button(String(localized: "summary.discard.confirmation.keep_editing", defaultValue: "Keep editing"), role: .cancel) {}
        } message: { _ in
            Text(String(
                localized: "activity.journal.conflict.message",
                defaultValue: "The saved journal changed while you were editing. Combine the latest changes with your draft and review it before saving."
            ))
        }
        .alert(
            String(localized: "activity.start_area.conflict.title", defaultValue: "Start area updated"),
            isPresented: $showsStartAreaConflict,
            presenting: latestStartArea
        ) { latest in
            Button(String(localized: "activity.start_area.conflict.use_saved", defaultValue: "Use saved area")) {
                startAreaDraft = ActivityStartAreaDraft(latest)
            }
            Button(String(localized: "activity.start_area.conflict.keep_draft", defaultValue: "Keep my draft"), role: .cancel) {
                startAreaDraft.rebase(onto: latest)
            }
        } message: { latest in
            Text(latest.displayName ?? String(localized: "activity.start_area.none", defaultValue: "No start area"))
        }
        .alert(
            String(localized: "activity.journal.activity_merged.title", defaultValue: "Activity merged"),
            isPresented: $showsMergedActivity
        ) {
            if hasStartAreaChanges {
                Button(String(localized: "activity.start_area.merged.save", defaultValue: "Save private edits")) {
                    Task { await save(privateDetailsOnly: true) }
                }
            } else if journalEdit?.hasChanges == true {
                Button(String(localized: "activity.journal.activity_merged.save_journal", defaultValue: "Save journal only")) {
                    Task { await save(privateDetailsOnly: true) }
                }
            }
            Button(String(localized: "summary.discard.confirmation.keep_editing", defaultValue: "Keep editing"), role: .cancel) {}
        } message: {
            if hasStartAreaChanges {
                Text(String(localized: "activity.start_area.merged.message",
                            defaultValue: "You can save the start area and journal on the merged activity. Your other edits will be discarded."))
            } else if journalEdit?.hasChanges == true {
                Text(String(
                    localized: "activity.journal.activity_merged.journal_message",
                    defaultValue: "You can save your journal on the merged activity. Your other edits will be discarded."
                ))
            } else {
                Text(String(
                    localized: "activity.journal.activity_merged.message",
                    defaultValue: "Your draft is still here. Open the merged activity to make changes to the saved copy."
                ))
            }
        }
        .overlay(alignment: .top) {
            if let saveError {
                Text(saveError)
                    .font(.subheadline.weight(.semibold))
                    .padding()
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 12)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .task(id: saveError) {
            guard saveError != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            saveError = nil
        }
        .outboundInputBoundary(isActive: !showsStartAreaEditor && !isCameraPresented && previewedPhotoID == nil)
        .sheet(isPresented: $showsStartAreaEditor) {
            ActivityStartAreaForm(draft: startAreaDraft) { draft in
                if canEditStartArea { startAreaDraft = draft }
            }
        }
        .fullScreenCover(isPresented: $isCameraPresented) {
            PostRunCameraView { image in
                draftPhotos.append(.added(PostRunPhoto(image: image, metadata: photoMetadata)))
                trackPhoto(.photoCaptured, locationAttached: photoMetadata.coordinate != nil)
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { previewedPhotoID != nil }, set: { if !$0 { previewedPhotoID = nil } }
        )) {
            NavigationStack {
                TabView(selection: $previewedPhotoID) {
                    ForEach(draftPhotos) { photo in
                        Group {
                            switch photo {
                            case .saved(let saved):
                                if let url = activityStore.imageURL(for: saved) {
                                    ZoomableActivityPhotoView(url: url, isActive: previewedPhotoID == photo.id, onZoom: { _ in })
                                }
                            case .added(let added):
                                Image(uiImage: added.image).resizable().scaledToFit()
                            }
                        }
                        .tag(Optional(photo.id))
                    }
                }
                .tabViewStyle(.page)
                .background(.black)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "common.close", defaultValue: "Close")) { previewedPhotoID = nil }
                            .accessibilityIdentifier("CloseEditActivityPhotoPreviewButton")
                    }
                }
            }
        }
        .onChange(of: importedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(items) }
        }
    }

    private func editorCard<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            content()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private var journalDisclosure: some View {
        DisclosureGroup(isExpanded: $showsJournalFields) {
            if showsJournalFields {
                journalFields
                    .padding(.top, OutboundSpacing.compact)
            }
        } label: {
            ActivityJournalDisclosureLabel(title: String(localized: "activity.journal.title", defaultValue: "Journal"))
        }
        .padding(OutboundSpacing.screen)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: OutboundRadius.card))
        .accessibilityIdentifier("EditActivityJournalDisclosure")
        .onChange(of: showsJournalFields) { _, expanded in
            if expanded, !didTrackJournalExpansion {
                didTrackJournalExpansion = true
                Task {
                    await analyticsManager?.track(.init(.featureExposed, properties: [
                        .feature: .string("activity_journal"), .result: .string("opened_editor")
                    ]))
                }
            }
            if !expanded, focusedInput == "journalNote" || focusedInput == "journalTags" {
                focusedInput = nil
            }
        }
    }

    private var journalFields: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            ActivityJournalPrivacyLabel(isAccountJournal: editorAccount.owner.hasPrefix("account:"))
            ActivityJournalNoteField(note: $journalNote, focus: $focusedInput, field: "journalNote")
                .task {
                    guard showsJournalFields, !Task.isCancelled else { return }
                    focusedInput = "journalNote"
                }
            TextField(
                String(localized: "activity.journal.tags", defaultValue: "Tags"),
                text: $journalTagsText
            )
            .textFieldStyle(.roundedBorder)
            .outboundInputFocus($focusedInput, equals: "journalTags")
            .submitLabel(.done)
            .onSubmit { focusedInput = nil }
            .accessibilityIdentifier("ActivityJournalTags")
            Text(String(localized: "activity.journal.tags.hint", defaultValue: "Separate tags with commas."))
                .outboundTextStyle(.caption)
                .foregroundStyle(.secondary)
            if editorAccount.owner.hasPrefix("account:"), !journalDraft.fitsServerLimits {
                Text(String(localized: "activity.journal.sync_limit", defaultValue: "This journal is too large to sync. Shorten it to save it to your account."))
                    .outboundTextStyle(.caption)
                    .foregroundStyle(.secondary)
            }
            if !reusableJournalTags.isEmpty {
                Menu {
                    ForEach(reusableJournalTags, id: \.self) { tag in
                        Button {
                            journalTagsText = (journalDraft.tags + [tag]).joined(separator: ", ")
                        } label: {
                            Text(verbatim: tag)
                        }
                    }
                } label: {
                    Label(
                        String(localized: "activity.journal.tags.reuse", defaultValue: "Use an existing tag"),
                        systemImage: "tag"
                    )
                    .outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
            }
        }
    }

    private var canEditStartArea: Bool {
        guard openedJournal != nil, activityStore.activityAccountContext == editorAccount else { return false }
        let currentActivity = activityStore.activity(id: activity.id)
            ?? activityStore.activityAfterJournalAdoption(activity.id)
            ?? activity
        return !currentActivity.hasRoute
    }

    private var hasStartAreaChanges: Bool { canEditStartArea && startAreaDraft.hasChanges }

    private var startAreaRow: some View {
        let area = startAreaDraft.edit()?.value ?? startAreaDraft.baseline
        let summary = area?.displayName ?? String(localized: "activity.start_area.none", defaultValue: "No start area")
        let stacksText = dynamicTypeSize.isAccessibilitySize
        let textLayout = stacksText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: OutboundSpacing.compact))
            : AnyLayout(HStackLayout(spacing: OutboundSpacing.compact))

        return Button {
            guard canEditStartArea, !showsStartAreaEditor else { return }
            focusedInput = nil
            showsStartAreaEditor = true
            Task {
                await analyticsManager?.track(.init(.featureExposed, properties: [
                    .feature: .string("activity_start_area"), .result: .string("opened_editor")
                ]))
            }
        } label: {
            HStack(spacing: OutboundSpacing.compact) {
                textLayout {
                    Text("activity.start_area.title")
                        .outboundTextStyle(.sectionHeading)
                        .layoutPriority(1)
                    if !stacksText { Spacer(minLength: 0) }
                    Text(verbatim: summary)
                        .outboundTextStyle(.supporting)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(stacksText ? .leading : .trailing)
                        .lineLimit(stacksText ? 2 : 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, OutboundSpacing.screen)
            .padding(.vertical, OutboundSpacing.standard)
            .outboundTapTarget()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: OutboundRadius.card))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("activity.start_area.title"))
        .accessibilityValue(Text(verbatim: summary))
        .accessibilityIdentifier("EditActivityStartAreaRow")
    }

    private var journalDraft: ActivityJournalEntry {
        ActivityJournalEntry(note: journalNote, tags: ActivityJournalEntry.parseTags(journalTagsText))
    }

    private var reusableJournalTags: [String] {
        let currentIDs = Set(journalDraft.tags.map(ActivityJournalEntry.tagID))
        return activityStore.activityJournalTags.filter { !currentIDs.contains(ActivityJournalEntry.tagID($0)) }
    }

    private var journalEdit: ActivityJournalEdit? {
        openedJournal.map { ActivityJournalEdit(baseline: $0, draft: journalDraft) }
    }

    private var photoMetadata: PhotoMetadata {
        PhotoMetadata(takenAt: Date(), paceAtShot: activity.avgPace,
                      hrAtShot: activity.healthMetrics?.averageHeartRateBPM,
                      distAtShot: activity.distanceM, coordinate: activity.routeCoordinates.last, captureContext: .paused)
    }

    private var photosChanged: Bool { draftPhotos.map(\.id) != activity.photos.map(\.id) }

    private func trackPhoto(_ name: ProductEventName, locationAttached: Bool = false) {
        var properties: [ProductPropertyKey: AnalyticsValue] = [.sourceType: .string("activity_edit")]
        if name == .photoCaptured { properties[.locationAttached] = .boolean(locationAttached) }
        Task { await analyticsManager?.track(.init(name, properties: properties)) }
    }

    private func photoThumbnail(_ photo: EditableActivityPhoto, index: Int) -> some View {
        ActivityPhotoThumbnail(caption: photoCaption(photo), isSelected: selectedPhotoIDs.contains(photo.id), action: {
            if selectedPhotoIDs.isEmpty {
                previewedPhotoID = photo.id
                trackPhoto(.photoPreviewed)
            } else { togglePhoto(photo.id) }
        }) {
            switch photo {
            case .saved(let saved):
                if let url = activityStore.imageURL(for: saved, thumbnailPixelHeight: 232) {
                    LocalImageView(url: url, maxPixelSize: 232) { Color(.secondarySystemBackground) }
                }
            case .added(let added):
                Image(uiImage: added.image).resizable().scaledToFill()
            }
        }
        .accessibilityLabel(photoCaption(photo))
        .accessibilityIdentifier("EditActivityPhoto-\(index)")
        .accessibilityAddTraits(selectedPhotoIDs.contains(photo.id) ? .isSelected : [])
        .accessibilityHint(String(localized: "summary.photos.long_press_hint", defaultValue: "Touch and hold to select; drag to reorder"))
    }

    private func photoCaption(_ photo: EditableActivityPhoto) -> String {
        switch photo.captureContext {
        case .preActivity: return String(localized: "activity.photos.start", defaultValue: "Start")
        case .paused: return String(localized: "activity.photos.finish", defaultValue: "Finish")
        case .active: return units.distanceString(meters: photo.distance, fractionDigits: 1)
        }
    }

    private func togglePhoto(_ id: UUID) {
        tooltipCoordinator.dismiss(.photoManagement, outcome: "used")
        if selectedPhotoIDs.contains(id) { selectedPhotoIDs.remove(id) } else { selectedPhotoIDs.insert(id) }
    }

    private func removeSelectedPhotos() {
        draftPhotos.removeAll { selectedPhotoIDs.contains($0.id) }
        selectedPhotoIDs.removeAll()
        trackPhoto(.photoRemoved)
    }

    private func movePhoto(_ source: UUID, to destination: UUID) -> Bool {
        guard source != destination,
              let from = draftPhotos.firstIndex(where: { $0.id == source }),
              let to = draftPhotos.firstIndex(where: { $0.id == destination }) else { return false }
        let photo = draftPhotos.remove(at: from)
        draftPhotos.insert(photo, at: min(to, draftPhotos.count))
        trackPhoto(.photoReordered)
        return true
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isImporting = true
        defer { isImporting = false; importedPhotoItems = [] }
        trackPhoto(.photoCaptureAttempted)
        let placement = ActivityPhotoPlacementContext(activity: activityStore.activity(id: activity.id) ?? activity)
        for item in items {
            guard let imported = await ActivityPhotoImporter.importItem(item) else {
                ActivityDiagnosticLog.error(.persistence, "Activity edit photo import failed: unavailable image or metadata")
                saveError = String(localized: "activity.photos.save_error", defaultValue: "Couldn’t update photos")
                continue
            }
            let metadata = placement.metadata(for: imported)
            draftPhotos.append(.added(PostRunPhoto(image: imported.image, metadata: metadata, isImported: true)))
            trackPhoto(.photoCaptured, locationAttached: metadata.coordinate != nil)
        }
    }

    private func durationInput(_ label: LocalizedStringKey, text: Binding<String>, focusID: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: text)
                .submitLabel(.done)
                .onSubmit { focusedInput = nil }
                .outboundInputFocus($focusedInput, equals: focusID)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var editedDistance: Double {
        if distanceText == initialDistanceText { return activity.distanceM }
        let formatter = NumberFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.numberStyle = .decimal
        let decimalSeparator = formatter.decimalSeparator ?? "."
        let normalized = distanceText.replacingOccurrences(of: decimalSeparator, with: ".")
        guard normalized.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789.").contains($0) }),
              let value = Double(normalized) else { return .nan }
        return units.distanceMeters(from: value)
    }

    private var editedDuration: Int {
        // Keep empty/intermediate text in each field; derive metrics without rewriting drafts.
        guard let hours = Int(hoursText.isEmpty ? "0" : hoursText),
              let minutes = Int(minutesText.isEmpty ? "0" : minutesText),
              let seconds = Int(secondsText.isEmpty ? "0" : secondsText),
              (0...999).contains(hours), (0...59).contains(minutes), (0...59).contains(seconds) else { return 0 }
        return hours * 3600 + minutes * 60 + seconds
    }
    private var validMetrics: Bool {
        editedDistance.isFinite && editedDistance >= 0 && editedDuration > 0
    }
    private var pacePreview: String {
        guard validMetrics, let pace = activity.activityType.plausibleAveragePace(
            durationSeconds: Double(editedDuration), distanceMeters: editedDistance
        ) else { return "—" }
        return units.paceString(secondsPerKilometer: pace)
    }

    private var hasActivityChanges: Bool {
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let distanceM = editedDistance
        let durationSecs = editedDuration

        return (!cleanedTitle.isEmpty && cleanedTitle != activity.title)
            || startedAt != activity.startedAt
            || distanceText != initialDistanceText || abs(distanceM - activity.distanceM) > 0.5
            || durationSecs != activity.durationSecs
            || shoeID != activity.gear?.shoeID
            || photosChanged
    }

    private var hasPrivateChanges: Bool { journalEdit?.hasChanges == true || hasStartAreaChanges }
    private var hasChanges: Bool { hasActivityChanges || hasPrivateChanges }
    private var canSave: Bool { hasChanges && (!hasActivityChanges || validMetrics) }

    private func save(privateDetailsOnly: Bool = false) async {
        focusedInput = nil
        let journal = journalEdit
        let startArea = canEditStartArea ? startAreaDraft.edit() : nil
        let hasSaveableDraft = privateDetailsOnly ? hasPrivateChanges : canSave
        guard !isSaving, !isImporting, hasSaveableDraft else { return }
        isSaving = true
        defer { isSaving = false }
        let distanceM = editedDistance
        let durationSecs = editedDuration
        let selectedShoe = shoeID.flatMap { id in gearStore.shoes.first { $0.id == id } }
        do {
            try await ActivityAccountBoundary.$operation.withValue(editorAccount) {
                try ActivityAccountBoundary.validate()
                let savedStartArea: ActivityStartArea?
                if hasActivityChanges && !privateDetailsOnly {
                    savedStartArea = try await activityStore.updateActivity(
                        activity,
                        title: title,
                        startedAt: startedAt,
                        distanceM: distanceM,
                        durationSecs: durationSecs,
                        gear: gearStore.attachment(for: selectedShoe),
                        journal: journal,
                        startArea: startArea
                    )
                } else if hasPrivateChanges {
                    savedStartArea = try await activityStore.updatePrivateDetails(journal: journal, startArea: startArea, for: activity.id)
                } else {
                    savedStartArea = nil
                }
                if let journal, journal.hasChanges { openedJournal = journal.draft }
                if let savedStartArea {
                    startAreaDraft = ActivityStartAreaDraft(savedStartArea)
                }
                if photosChanged && !privateDetailsOnly {
                    let kept = draftPhotos.compactMap { photo -> SavedPhoto? in
                        if case .saved(let saved) = photo { return saved }; return nil
                    }
                    let added = draftPhotos.compactMap { photo -> PostRunPhoto? in
                        if case .added(let added) = photo { return added }; return nil
                    }
                    let baseIDs = kept.map(\.id) + added.map(\.id)
                    let order = draftPhotos.compactMap { photo in baseIDs.firstIndex(of: photo.id) }
                    try await activityStore.updatePhotos(for: activity, keeping: kept,
                        adding: added.map { ($0.image, $0.metadata) }, photoOrder: order)
                }
                try ActivityAccountBoundary.validate()
            }
            await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("activity_editor_saved")
            ]))
            dismiss()
        } catch ActivityStartAreaConflict.changed(let latest) {
            ActivityDiagnosticLog.notice(.persistence, "Activity start area save requires review reason=start_area_changed")
            if canEditStartArea {
                latestStartArea = latest
                showsStartAreaConflict = true
            }
        } catch ActivityJournalWriteConflict.changed(let latest) {
            latestJournal = latest
            showsJournalConflict = true
            ActivityDiagnosticLog.notice(.persistence, "Activity journal save requires review reason=journal_changed")
        } catch ActivityJournalWriteConflict.activityMerged {
            showsMergedActivity = true
            ActivityDiagnosticLog.notice(.persistence, "Activity edit requires review reason=activity_merged")
        } catch ActivityJournalWriteConflict.activityUnavailable {
            saveError = String(localized: "activity.journal.activity_unavailable", defaultValue: "This activity is unavailable. Your draft is still here.")
            ActivityDiagnosticLog.notice(.persistence, "Activity edit failed reason=activity_unavailable")
        } catch is CancellationError {
            // The editor is dismissed when its owning account changes.
        } catch {
            NSLog("Activity metadata save failed: domain=%@ code=%ld", (error as NSError).domain, (error as NSError).code)
            saveError = String(localized: "Couldn’t save activity")
        }
    }
}

private struct ActivityStartAreaForm: View {
    private enum Field: String {
        case city = "City"
        case region = "Region"
        case country = "Country"
    }

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    @State private var draft: ActivityStartAreaDraft
    let onDone: (ActivityStartAreaDraft) -> Void

    init(draft: ActivityStartAreaDraft, onDone: @escaping (ActivityStartAreaDraft) -> Void) {
        _draft = State(initialValue: draft)
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    areaField("activity.start_area.city", text: $draft.city, field: .city)
                    areaField("activity.start_area.region", text: $draft.region, field: .region)
                    areaField("activity.start_area.country", text: $draft.country, field: .country)
                } footer: {
                    ActivityJournalPrivacyLabel(isAccountJournal: false)
                }

                if draft.hasText {
                    Section {
                        Button("activity.start_area.clear", role: .destructive) {
                            focusedField = nil
                            draft.clear()
                        }
                        .accessibilityIdentifier("EditActivityClearStartArea")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .outboundDismissKeyboardOnOutsideTap(isEnabled: focusedField != nil) { focusedField = nil }
            .navigationTitle(Text("activity.start_area.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() }
                        .accessibilityIdentifier("EditActivityStartAreaCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.done", defaultValue: "Done")) {
                        focusedField = nil
                        onDone(draft)
                        dismiss()
                    }
                    .accessibilityIdentifier("EditActivityStartAreaDone")
                }
            }
        }
    }

    private func areaField(_ label: LocalizedStringKey, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(label)
                .outboundTextStyle(.supporting)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("", text: text)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.words)
                .outboundInputFocus($focusedField, equals: field)
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
                .frame(minHeight: 44)
                .accessibilityLabel(Text(label))
                .accessibilityIdentifier("EditActivityStartArea" + field.rawValue)
        }
    }
}

// MARK: - Computation Helpers

private func computeSplits(from points: [SavedRoutePoint], unitSystem: MeasurementUnitSystem) -> [ActivitySplit] {
    guard points.count > 1 else { return [] }

    let splitDistanceMeters: Double = unitSystem == .metric ? 1000 : 1609.344
    var splits: [ActivitySplit] = []
    var splitNumber = 1
    var splitDistance = 0.0
    var splitTime = 0.0
    var splitElevationChange = 0.0
    var hasSplitElevation = false

    for i in 1..<points.count {
        let start = points[i - 1]
        let end = points[i]

        // A resumed recording begins a new route segment. The timestamp gap before
        // this point is paused time, not moving time, and must not affect splits.
        guard !end.startsNewSegment else { continue }

        let edgeDistance = haversineDistance(
            lat1: start.latitude,
            lon1: start.longitude,
            lat2: end.latitude,
            lon2: end.longitude
        )
        guard edgeDistance > 0, edgeDistance.isFinite else { continue }

        let edgeTime = max(0, end.timestamp.timeIntervalSince(start.timestamp))
        var consumedDistance = 0.0

        while consumedDistance < edgeDistance {
            let remainingEdgeDistance = edgeDistance - consumedDistance
            let remainingSplitDistance = splitDistanceMeters - splitDistance
            let distanceToConsume = min(remainingEdgeDistance, remainingSplitDistance)
            let startFraction = consumedDistance / edgeDistance
            let endFraction = (consumedDistance + distanceToConsume) / edgeDistance

            splitDistance += distanceToConsume
            splitTime += edgeTime * (distanceToConsume / edgeDistance)

            if let startAltitude = start.altitude, let endAltitude = end.altitude {
                splitElevationChange += (endAltitude - startAltitude) * (endFraction - startFraction)
                hasSplitElevation = true
            }

            consumedDistance += distanceToConsume

            if splitDistance >= splitDistanceMeters - 0.001 {
                splits.append(ActivitySplit(
                    number: splitNumber,
                    timeSeconds: Int(splitTime.rounded()),
                    pace: splitTime / (splitDistance / 1000),
                    distanceMeters: splitDistance,
                    elevationChangeM: hasSplitElevation ? splitElevationChange : nil,
                    heartRateBPM: nil
                ))
                splitNumber += 1
                splitDistance = 0
                splitTime = 0
                splitElevationChange = 0
                hasSplitElevation = false
            }
        }
    }

    if splitDistance > 20 {
        splits.append(ActivitySplit(
            number: splitNumber,
            timeSeconds: Int(splitTime.rounded()),
            pace: splitTime / (splitDistance / 1000),
            distanceMeters: splitDistance,
            elevationChangeM: hasSplitElevation ? splitElevationChange : nil,
            heartRateBPM: nil
        ))
    }

    return splits
}

private func computeElevationProfilePoints(from points: [SavedRoutePoint]) -> [ActivityElevationProfilePoint] {
    guard points.count > 1 else { return [] }
    let distances = cumulativeDistances(from: points)

    return points.enumerated().compactMap { index, point in
        guard let altitude = point.altitude else { return nil }
        if let verticalAccuracy = point.verticalAccuracy, verticalAccuracy < 0 {
            return nil
        }
        return ActivityElevationProfilePoint(
            id: index,
            distanceMeters: distances[index],
            altitudeMeters: altitude
        )
    }
}

private func elevationChartDomain(
    points: [ActivityElevationProfilePoint],
    unitSystem: MeasurementUnitSystem
) -> ClosedRange<Double> {
    let values = points.map { unitSystem.elevationValue(meters: $0.altitudeMeters) }
    guard let minimum = values.min(), let maximum = values.max() else {
        return 0...1
    }

    let spread = maximum - minimum
    let padding = max(spread * 0.25, unitSystem == .metric ? 8 : 25)
    return (minimum - padding)...(maximum + padding)
}

private func elevationChartDistanceDomain(
    points: [ActivityElevationProfilePoint],
    unitSystem: MeasurementUnitSystem
) -> ClosedRange<Double> {
    let maximum = points
        .map { unitSystem.distanceValue(meters: $0.distanceMeters) }
        .max() ?? 1
    return 0...max(maximum, 0.1)
}

private func maxElevationMeters(from points: [ActivityElevationProfilePoint]) -> Double? {
    points.map(\.altitudeMeters).max()
}

private func splitPaceFraction(pace: Double, fastestPace: Double) -> Double {
    guard pace.isFinite, fastestPace.isFinite, pace > 0, fastestPace > 0 else {
        return 0.85
    }
    // Relative speed keeps near-equal paces near-equal instead of stretching
    // a small difference across the entire chart width.
    return max(0, min(1, fastestPace / pace))
}

private func signedElevationString(meters: Double, unitSystem: MeasurementUnitSystem) -> String {
    let value = Int(unitSystem.elevationValue(meters: meters).rounded())
    if value > 0 {
        return "+\(value)"
    }
    return "\(value)"
}

private func computePaceSegments(from points: [SavedRoutePoint]) -> [(startIndex: Int, endIndex: Int, pace: Double)] {
    guard points.count > 2 else { return [] }

    let segmentSize = 15
    var result: [(Int, Int, Double)] = []

    var segStart = 0
    while segStart < points.count - 1 {
        let segEnd = min(segStart + segmentSize, points.count - 1)
        let startLoc = points[segStart]
        let endLoc = points[segEnd]
        let dist = haversineDistance(
            lat1: startLoc.latitude, lon1: startLoc.longitude,
            lat2: endLoc.latitude, lon2: endLoc.longitude
        )
        let time = endLoc.timestamp.timeIntervalSince(startLoc.timestamp)
        let pace = dist > 0 && time > 0 ? time / (dist / 1000) : 0
        result.append((segStart, segEnd, pace))
        segStart = segEnd
    }

    return result
}

private func cumulativeDistances(from points: [SavedRoutePoint]) -> [Double] {
    guard !points.isEmpty else { return [] }
    var distances = [Double](repeating: 0, count: points.count)
    for i in 1..<points.count {
        let d = haversineDistance(
            lat1: points[i-1].latitude, lon1: points[i-1].longitude,
            lat2: points[i].latitude, lon2: points[i].longitude
        )
        distances[i] = distances[i-1] + d
    }
    return distances
}

private func haversineDistance(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
    let r = 6_371_000.0
    let dLat = (lat2 - lat1) * .pi / 180
    let dLon = (lon2 - lon1) * .pi / 180
    let a = sin(dLat / 2) * sin(dLat / 2)
        + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180)
        * sin(dLon / 2) * sin(dLon / 2)
    return r * 2 * atan2(sqrt(a), sqrt(1 - a))
}

private func paceUIColor(_ pace: Double) -> UIColor {
    guard pace > 0, pace.isFinite else { return .systemOrange }
    let fast: Double = 240  // 4:00/km
    let slow: Double = 420  // 7:00/km
    let t = max(0, min(1, (pace - fast) / (slow - fast)))
    if t < 0.5 {
        let u = t / 0.5
        return UIColor(red: u, green: 1, blue: 0, alpha: 1)
    } else {
        let u = (t - 0.5) / 0.5
        return UIColor(red: 1, green: 1 - u, blue: 0, alpha: 1)
    }
}
