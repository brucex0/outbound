import SwiftUI

struct ActivityHistoryView: View {
    @EnvironmentObject var activityStore: ActivityStore
    @EnvironmentObject var recognitionStore: RecognitionStore
    @EnvironmentObject private var onboardingStore: OnboardingStore
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @Environment(\.analyticsManager) private var analyticsManager
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @State private var selectedActivityIDs: Set<UUID> = []
    @State private var isSelecting = false
    @State private var confirmsDeletion = false
    @State private var deletionFailed = false
    @State private var visibleActivityCount = Self.pageSize
    @State private var hasTrackedCalorieExposure = false
    @State private var isLoadingPage = false
    @State private var paginationToast: String?
    @State private var searchText = ""
    @State private var selectedTagID: String?
    @State private var selectedYear: Int?
    @State private var startAreaBatch = 0
    @State private var isIndexingStartAreas = false
    @State private var pendingRequestedAreaBatch: Int?
    @State private var hasTrackedYearFilter = false
    @State private var hasTrackedJournalSearch = false
    @State private var hasTrackedJournalTag = false

    private struct StartAreaIndexRequest: Equatable {
        let account: ActivityAccountContext
        let readyIDs: [UUID]
        let batch: Int
    }

    private static let pageSize = 20

    private var visibleActivities: [SavedActivity] {
        guard activityStore.activityAccountContext == ActivityAccountBoundary.current else { return [] }
        guard filter.isActive else { return Array(activityStore.activities.prefix(visibleActivityCount)) }
        let journals = activityStore.activityJournals
        let areas = activityStore.activityStartAreas
        let calendar = historyCalendar
        return activityStore.activities.filter { activity in
            filter.matches(title: activity.title, displayedTitle: activity.completedWorkoutDisplayTitle,
                           entry: journals[activity.id], startArea: areas[activity.id],
                           startedInYear: calendar.component(.year, from: activity.startedAt))
        }
    }

    private var filter: ActivityJournalFilter {
        ActivityJournalFilter(query: searchText, tagID: selectedTagID, year: selectedYear)
    }

    private var historyCalendar: Calendar {
        var calendar = calendar
        calendar.timeZone = timeZone
        return calendar
    }

    private var availableYears: [Int] {
        let calendar = historyCalendar
        return Set(activityStore.activities.map { calendar.component(.year, from: $0.startedAt) })
            .union(selectedYear.map { [$0] } ?? []).sorted(by: >)
    }

    private var canLoadOlderActivities: Bool {
        activityStore.hasMoreRemoteActivities && AuthStore.currentUserId != nil
    }

    var body: some View {
        let indexRequest = StartAreaIndexRequest(account: activityStore.activityAccountContext,
                                                 readyIDs: activityStore.activityStartAreaReadyIDs, batch: startAreaBatch)
        Group {
            if activityStore.activities.isEmpty {
                VStack {
                    emptyState
                    if activityStore.hasMoreRemoteActivities && AuthStore.currentUserId != nil { paginationRow.padding() }
                }
            } else {
                list
            }
        }
        .navigationTitle("My Activities")
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: String(localized: "activity.history.search", defaultValue: "Search activities or places")
        )
        .toolbar {
            if !activityStore.activities.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelecting
                        ? String(localized: "activity.history.selection.done", defaultValue: "Done")
                        : String(localized: "activity.history.selection.select", defaultValue: "Select")
                    ) {
                        isSelecting.toggle()
                        if !isSelecting { selectedActivityIDs.removeAll() }
                    }
                }
            }
            if isSelecting {
                ToolbarItem(placement: .bottomBar) {
                    Button(role: .destructive) {
                        confirmsDeletion = true
                    } label: {
                        Label(
                            String(localized: "activity.history.delete.selected", defaultValue: "Delete Selected"),
                            systemImage: "trash"
                        )
                    }
                    .disabled(selectedActivityIDs.isEmpty)
                }
            }
        }
        .confirmationDialog(
            deletionConfirmationTitle,
            isPresented: $confirmsDeletion,
            titleVisibility: .visible
        ) {
            Button(deletionButtonTitle, role: .destructive) { deleteSelectedActivities() }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "activity.history.delete.message", defaultValue: "This cannot be undone."))
        }
        .alert(
            String(localized: "activity.history.delete.failed.title", defaultValue: "Unable to Delete Activities"),
            isPresented: $deletionFailed
        ) {
            Button(String(localized: "common.ok", defaultValue: "OK"), role: .cancel) {}
        } message: {
            Text(String(localized: "activity.history.delete.failed.message", defaultValue: "Some activities could not be deleted. Please try again."))
        }
        .overlay(alignment: .top) {
            if let paginationToast {
                Label(paginationToast, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .task(id: paginationToast) {
            guard paginationToast != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            paginationToast = nil
        }
        .task(id: indexRequest) { await indexStartAreas(indexRequest) }
        .onChange(of: filter) { _, filter in
            selectedActivityIDs.removeAll()
            trackJournalFilterIfNeeded(filter)
        }
        .onChange(of: activityStore.activityAccountContext) { _, _ in
            searchText = ""
            selectedTagID = nil
            selectedYear = nil
            pendingRequestedAreaBatch = nil
            selectedActivityIDs.removeAll()
        }
        .onAppear { trackCalorieExposureIfNeeded() }
        .onChange(of: visibleActivities) { _, _ in trackCalorieExposureIfNeeded() }
        .onChange(of: onboardingStore.latestWeightKilograms) { _, _ in trackCalorieExposureIfNeeded() }
    }

    private var list: some View {
        let visibleRows = visibleActivities
        let tags = activityStore.activityJournalTags
        let years = availableYears
        return List {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: OutboundSpacing.compact) { filters(tags: tags, years: years) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: OutboundSpacing.compact) { filters(tags: tags, years: years) }
            }
            .listRowSeparator(.hidden)
            if filter.isActive && visibleRows.isEmpty {
                ContentUnavailableView(
                    String(localized: "activity.journal.search.empty", defaultValue: "No matching activities"),
                    systemImage: "magnifyingglass"
                )
                .listRowSeparator(.hidden)
            }
            ForEach(visibleRows) { activity in
                HStack(spacing: 12) {
                    if isSelecting {
                        Image(systemName: selectedActivityIDs.contains(activity.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selectedActivityIDs.contains(activity.id) ? OutboundPalette.companion : .secondary)
                            .accessibilityHidden(true)
                    }
                    ActivityRowCard(activity: activity, activityStore: activityStore)
                }
                .task(id: activity.id) { await activityStore.ensureActivityRouteLoaded(activity.id) }
                .contentShape(Rectangle())
                .onTapGesture {
                    if isSelecting {
                        toggleSelection(for: activity.id)
                    } else {
                        appNavigationStore.openSharedDestination(.savedActivity(activity))
                    }
                }
                .accessibilityAddTraits(isSelecting && selectedActivityIDs.contains(activity.id) ? .isSelected : [])
                .listRowInsets(.init(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .onDelete { indexSet in
                let activitiesToDelete = indexSet.compactMap { index in
                    visibleRows.indices.contains(index) ? visibleRows[index] : nil
                }
                Task {
                    for activity in activitiesToDelete {
                        try? await activityStore.delete(activity)
                    }
                }
            }
            .deleteDisabled(isSelecting)

            if filter.isActive {
                if canLoadOlderActivities {
                    Button {
                        Task { await loadOlderSearchResults() }
                    } label: {
                        Text(String(localized: "activity.journal.search.older", defaultValue: "Load older activities"))
                            .outboundTapTarget()
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                    .disabled(isLoadingPage)
                    .listRowSeparator(.hidden)
                }
                if filter.isSearching {
                    if isIndexingStartAreas || activityStore.hasUnindexedStartAreas(in: activityStore.activityStartAreaReadyIDs) {
                        Button {
                            startAreaBatch += 1
                            pendingRequestedAreaBatch = startAreaBatch
                        } label: {
                            Text(isIndexingStartAreas
                                 ? String(localized: "activity.history.search.indexing", defaultValue: "Looking up start areas…")
                                 : String(localized: "activity.history.search.index_more", defaultValue: "Look up more start areas"))
                                .outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                        .disabled(isIndexingStartAreas)
                        .listRowSeparator(.hidden)
                    }
                    Text(String(localized: "activity.history.search.coverage",
                                defaultValue: "Search covers activities loaded on this iPhone. Some start areas may be unavailable."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowSeparator(.hidden)
                }
            } else if visibleRows.count < activityStore.activities.count || canLoadOlderActivities {
                paginationRow
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
    }

    @ViewBuilder
    private func filters(tags: [String], years: [Int]) -> some View {
        if !tags.isEmpty || selectedTagID != nil { tagFilter(tags: tags) }
        yearFilter(years: years)
    }

    private func yearFilter(years: [Int]) -> some View {
        Menu {
            Picker(String(localized: "activity.history.year", defaultValue: "Year"), selection: $selectedYear) {
                Text(String(localized: "activity.history.year.all", defaultValue: "All years"))
                    .tag(Int?.none)
                ForEach(years, id: \.self) { year in
                    Text(year, format: .number.grouping(.never)).tag(Optional(year))
                }
            }
        } label: {
            Label(selectedYear.map { $0.formatted(.number.grouping(.never)) }
                  ?? String(localized: "activity.history.year", defaultValue: "Year"), systemImage: "calendar")
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.choice(isSelected: selectedYear != nil)))
        .accessibilityLabel(String(localized: "activity.history.year", defaultValue: "Year"))
        .accessibilityValue(selectedYear?.formatted(.number.grouping(.never))
                            ?? String(localized: "activity.history.year.all", defaultValue: "All years"))
        .accessibilityIdentifier("ActivityHistoryYearFilter")
    }

    private func tagFilter(tags: [String]) -> some View {
        let selectedTag = tags.first { ActivityJournalEntry.tagID($0) == selectedTagID }
        return Menu {
            Picker(
                String(localized: "activity.journal.tags", defaultValue: "Tags"),
                selection: $selectedTagID
            ) {
                Text(String(localized: "activity.journal.tags.all", defaultValue: "All tags"))
                    .tag(String?.none)
                ForEach(tags, id: \.self) { tag in
                    Text(verbatim: tag).tag(Optional(ActivityJournalEntry.tagID(tag)))
                }
            }
        } label: {
            Label(
                selectedTag ?? String(localized: "activity.journal.tags.filter", defaultValue: "Filter by tag"),
                systemImage: "tag"
            )
            .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.choice(isSelected: selectedTagID != nil)))
        .accessibilityIdentifier("ActivityJournalTagFilter")
    }

    private func indexStartAreas(_ request: StartAreaIndexRequest) async {
        guard activityStore.hasUnindexedStartAreas(in: request.readyIDs) else {
            isIndexingStartAreas = false
            if pendingRequestedAreaBatch == request.batch { pendingRequestedAreaBatch = nil }
            return
        }
        isIndexingStartAreas = true
        // Visible rows can hydrate their existing thumbnails together. Coalesce that burst.
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        let succeeded = await activityStore.indexHistoryStartAreas(request.readyIDs, account: request.account)
        guard !Task.isCancelled else { return }
        isIndexingStartAreas = false
        if pendingRequestedAreaBatch == request.batch {
            pendingRequestedAreaBatch = nil
            if !succeeded {
                paginationToast = String(localized: "activity.history.search.lookup_failed",
                                         defaultValue: "Couldn’t look up start areas. Try again later.")
            }
        }
    }

    private func loadOlderSearchResults() async {
        guard !isLoadingPage else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        if !(await activityStore.loadMoreRemoteActivities()) {
            paginationToast = String(localized: "activity.history.load_more.failed", defaultValue: "Couldn’t load older activities. Please try again.")
        }
    }

    private func trackJournalFilterIfNeeded(_ filter: ActivityJournalFilter) {
        if filter.isSearching && !hasTrackedJournalSearch {
            hasTrackedJournalSearch = true
            trackJournalInteraction("searched")
        }
        if selectedTagID != nil && !hasTrackedJournalTag {
            hasTrackedJournalTag = true
            trackJournalInteraction("filtered_by_tag")
        }
        if selectedYear != nil && !hasTrackedYearFilter {
            hasTrackedYearFilter = true
            Task {
                await analyticsManager?.track(.init(.featureExposed, properties: [
                    .feature: .string("activity_start_area"), .result: .string("filtered_by_year")
                ]))
            }
        }
    }

    private func trackJournalInteraction(_ result: String) {
        Task {
            await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("activity_journal"),
                .result: .string(result)
            ]))
        }
    }

    private var paginationRow: some View {
        AutomaticPaginationRow(pageID: visibleActivityCount) {
            await loadNextPage()
        }
    }

    private func loadNextPage() async {
        guard !isLoadingPage else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        let priorCount = min(activityStore.activities.count, visibleActivityCount)
        let targetCount = visibleActivityCount + Self.pageSize
        var succeeded = true
        while activityStore.activities.count < targetCount && activityStore.hasMoreRemoteActivities && AuthStore.currentUserId != nil {
            guard await activityStore.loadMoreRemoteActivities() else {
                succeeded = false
                paginationToast = String(localized: "activity.history.load_more.failed", defaultValue: "Couldn’t load older activities. Please try again.")
                break
            }
        }
        visibleActivityCount = min(activityStore.activities.count, targetCount)
        let appendedCount = max(0, visibleActivityCount - priorCount)
        let page = Int(ceil(Double(visibleActivityCount) / Double(Self.pageSize)))
        await analyticsManager?.track(.init(.paginatedListPageLoaded, properties: [
            .sourceType: .string("activity_history"),
            .countBucket: .string(ProductAnalyticsBucket.count(appendedCount)),
            .pageDepthBucket: .string(ProductAnalyticsBucket.pageDepth(page)),
            .result: .string(succeeded ? "success" : "failure")
        ]))
    }

    private func trackCalorieExposureIfNeeded() {
        guard !hasTrackedCalorieExposure,
              visibleActivities.contains(where: {
                  WorkoutCalorieEstimator.estimate(
                      for: $0,
                      weightKilograms: onboardingStore.latestWeightKilograms
                  ).kilocalories != nil
              })
        else { return }
        hasTrackedCalorieExposure = true
        Task {
            await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("completed_workout_calories"),
            ]))
        }
    }

    private var selectedActivities: [SavedActivity] {
        activityStore.activities.filter { selectedActivityIDs.contains($0.id) }
    }

    private var deletionConfirmationTitle: String {
        let count = selectedActivityIDs.count
        if count == 1 {
            return String(localized: "activity.history.delete.confirmation.one", defaultValue: "Delete Activity?")
        }
        let format = String(localized: "activity.history.delete.confirmation.many", defaultValue: "Delete %lld Activities?")
        return String.localizedStringWithFormat(format, count)
    }

    private var deletionButtonTitle: String {
        let count = selectedActivityIDs.count
        if count == 1 {
            return String(localized: "activity.history.delete.action.one", defaultValue: "Delete Activity")
        }
        let format = String(localized: "activity.history.delete.action.many", defaultValue: "Delete %lld Activities")
        return String.localizedStringWithFormat(format, count)
    }

    private func toggleSelection(for id: UUID) {
        if selectedActivityIDs.contains(id) {
            selectedActivityIDs.remove(id)
        } else {
            selectedActivityIDs.insert(id)
        }
    }

    private func deleteSelectedActivities() {
        let activitiesToDelete = selectedActivities
        let count = activitiesToDelete.count
        guard count > 0 else { return }
        Task {
            do {
                try await activityStore.delete(activitiesToDelete)
                selectedActivityIDs.removeAll()
                isSelecting = false
                await analyticsManager?.track(.init(.activityDeleted, properties: [
                    .sourceType: .string("activity_history"),
                    .countBucket: .string(ProductAnalyticsBucket.count(count))
                ]))
            } catch {
                selectedActivityIDs.formIntersection(Set(activityStore.activities.map(\.id)))
                deletionFailed = true
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "figure.run.circle")
                .font(.system(size: 56))
                .foregroundStyle(.orange)
            Text("No activities yet")
                .font(.title3.bold())
            Text("Tap Record to start your first activity.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ActivityRowCard: View {
    @EnvironmentObject private var recognitionStore: RecognitionStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @EnvironmentObject private var onboardingStore: OnboardingStore
    let activity: SavedActivity
    let activityStore: ActivityStore

    private var recognitionPreview: RecognitionPreview? {
        recognitionStore.topRecognition(for: activity.id)
    }

    private var calorieEstimate: WorkoutCalorieEstimate {
        WorkoutCalorieEstimator.estimate(
            for: activity,
            weightKilograms: onboardingStore.latestWeightKilograms
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                thumbnail
                VStack(alignment: .leading, spacing: 6) {
                    CompletedWorkoutTitleView(title: activity.completedWorkoutDisplayTitle,
                                              context: activity.completedWorkoutDisplayContext)
                    GarminActivityAttribution(source: activity.source)
                    Text(activity.startedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if activity.activityEventID != nil {
                        Label("Shared activity", systemImage: "person.2.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(OutboundPalette.companion)
                    }
                    HStack(spacing: 10) {
                        Label(measurementPreferences.unitSystem.distanceString(meters: activity.distanceM), systemImage: "figure.run")
                        Label(
                            WorkoutCalorieEstimator.durationAndCalorieLine(
                                durationSeconds: activity.durationSecs,
                                kilocalories: calorieEstimate.kilocalories
                            ),
                            systemImage: "timer"
                        )
                        if let pace = activity.activityType.plausibleAveragePace(
                            durationSeconds: Double(activity.durationSecs),
                            distanceMeters: activity.distanceM
                        ) {
                            Label(pace.paceString(for: measurementPreferences.unitSystem), systemImage: "speedometer")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                    if let companionType = activity.companionType {
                        companionType.savedPill(dogs: activity.dogs)
                    }
                }

                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if let recognitionPreview {
                RecognitionPill(preview: recognitionPreview)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let photo = activity.photos.first, let url = activityStore.imageURL(for: photo) {
            LocalImageView(url: url, maxPixelSize: 120) {
                Color.orange.opacity(0.25)
            }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                if let recognitionPreview {
                    RecognitionOrb(preview: recognitionPreview, size: 22)
                        .offset(x: 6, y: -6)
                }
            }
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.orange.opacity(0.15))
                .frame(width: 60, height: 60)
                .overlay {
                    Image(systemName: "figure.run")
                        .foregroundStyle(.orange)
                }
                .overlay(alignment: .topTrailing) {
                    if let recognitionPreview {
                        RecognitionOrb(preview: recognitionPreview, size: 22)
                            .offset(x: 6, y: -6)
                    }
                }
        }
    }
}
