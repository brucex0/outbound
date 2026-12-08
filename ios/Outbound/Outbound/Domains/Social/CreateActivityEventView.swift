import CoreLocation
import MapKit
import SwiftUI

struct CreateActivityEventView: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var socialStore: TogetherStore

    @StateObject private var locationSearch = ActivityEventLocationSearchModel()

    @EnvironmentObject private var routeStore: CommunityRouteStore
    @EnvironmentObject private var preferences: MeasurementPreferences
    @EnvironmentObject private var authStore: AuthStore
    @State private var selectedRoute: PreparedRoute?
    @State private var routeChanged = false
    @State private var routePresenter = StableSheetPresenter()
    @State private var routeDraft: CommunityRouteSelectionDraft?
    @State private var repeatsWeekly: Bool
    @State private var intervalWeeks: Int
    @State private var repeatWeekdays: Set<Int>
    @State private var hasRepeatEnd: Bool
    @State private var repeatEnd: Date
    @State private var editScope = "this"
    @State private var creationKey = UUID().uuidString
    @State private var submissionFeedback: String?
    private let seriesTimeZone: TimeZone
    @State private var title = ""
    @State private var activityType = ActivityType.running.rawValue
    @State private var startsAt = Date().addingTimeInterval(86_400)
    @State private var durationMinutes = 0
    @State private var locationName = ""
    @State private var selectedLocationCoordinate: CLLocationCoordinate2D?
    @State private var selectedLocationName: String?
    @State private var isResolvingLocation = false
    @State private var locationResolveToken = 0
    @State private var showsMapPicker = false
    @State private var note = ""
    @State private var joinVirtually = true
    @State private var created: ActivityEventDetailDTO?
    @State private var selectedConnectionIDs: Set<String> = []
    @State private var shareURL: URL?
    @State private var isSubmitting = false
    @FocusState private var isLocationFieldFocused: Bool
    let sourceGroupID: String?
    let editingActivity: ActivityEventDetailDTO?
    let onUpdated: ((ActivityEventDetailDTO) -> Void)?
    let onCompleted: () -> Void

    init(sourceGroupID: String? = nil, editingActivity: ActivityEventDetailDTO? = nil, onUpdated: ((ActivityEventDetailDTO) -> Void)? = nil, onCompleted: @escaping () -> Void = {}) {
        _selectedRoute = State(initialValue: editingActivity?.route)
        self.sourceGroupID = sourceGroupID
        self.editingActivity = editingActivity
        self.onCompleted = onCompleted
        self.onUpdated = onUpdated
        let recurrence = editingActivity?.recurrence
        let zone = recurrence.flatMap { TimeZone(identifier: $0.timeZone) } ?? .current
        seriesTimeZone = zone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let firstDate = editingActivity?.startsAt ?? Date().addingTimeInterval(86_400)
        let weekday = ((calendar.component(.weekday, from: firstDate) + 5) % 7) + 1
        _repeatsWeekly = State(initialValue: recurrence != nil)
        _intervalWeeks = State(initialValue: recurrence?.intervalWeeks ?? 1)
        _repeatWeekdays = State(initialValue: Set(recurrence?.weekdays ?? [weekday]))
        _hasRepeatEnd = State(initialValue: recurrence?.untilDate != nil)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        _repeatEnd = State(initialValue: recurrence?.untilDate.flatMap { formatter.date(from: $0) } ?? firstDate.addingTimeInterval(90 * 86_400))
        _title = State(initialValue: editingActivity?.title ?? "")
        _activityType = State(initialValue: editingActivity?.activityType ?? ActivityType.running.rawValue)
        _startsAt = State(initialValue: editingActivity?.startsAt ?? Date().addingTimeInterval(86_400))
        _durationMinutes = State(initialValue: editingActivity.flatMap { activity in
            activity.endsAt.map { max(15, Int($0.timeIntervalSince(activity.startsAt) / 60)) }
        } ?? 0)
        _locationName = State(initialValue: editingActivity?.locationName ?? "")
        _selectedLocationName = State(initialValue: editingActivity?.locationName)
        _selectedLocationCoordinate = State(initialValue: editingActivity?.meetupCoordinate)
        _note = State(initialValue: editingActivity?.paceNote ?? "")
        _joinVirtually = State(initialValue: editingActivity?.participationMode != "in_person")
        _selectedConnectionIDs = State(initialValue: [])
    }

    var body: some View {
        NavigationStack {
            Group {
                if let created {
                    inviteStep(created)
                } else {
                    planStep
                }
            }
            .navigationTitle(created == nil ? (editingActivity == nil ? planningTitle : "Edit activity") : String(localized: "Invite friends"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close", defaultValue: "Close")) { routeDraft?.cancel(); dismiss() }
                }
            }
        }
        .background { StableSheetPresentationHost(presenter: routePresenter).frame(width: 0, height: 0) }
        .overlay(alignment: .bottom) {
            if let submissionFeedback {
                Text(submissionFeedback).font(.subheadline).padding().background(.regularMaterial, in: Capsule()).padding()
            }
        }
        .task(id: submissionFeedback) {
            guard submissionFeedback != nil else { return }
            // Replacing feedback or leaving the composer normally cancels this task.
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            submissionFeedback = nil
        }
        .task {
            await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("activity_event_location_picker"),
            ]))
            if sourceGroupID == nil, socialStore.connections.isEmpty {
                await socialStore.refreshConnections()
            }
            if sourceGroupID == nil {
                await socialStore.loadRemainingConnections()
            }
        }
        .outboundInputBoundary(isActive: !showsMapPicker)
        .sheet(isPresented: $showsMapPicker) {
            ActivityEventMapPicker(
                initialCoordinate: selectedLocationCoordinate,
                initialName: selectedLocationName
            ) { place, source in
                apply(place, source: source)
            }
        }
    }

    private var planStep: some View {
        Form {
            Section {
                TextField(eventTitlePlaceholder, text: $title)
                    .outboundInputFocus($focusedInput, equals: "title")
                    .accessibilityIdentifier("group.activity.title")
                    .submitLabel(.next)
                    .inputSubmissionAnalytics(.activityEvent)
                    .onSubmit { focusedInput = nil; isLocationFieldFocused = true }
                    .textInputAutocapitalization(.sentences)
            } header: {
                Text(eventNameLabel)
            }

            Section(String(localized: "social.event.activity_type", defaultValue: "Activity")) {
                Picker(String(localized: "social.event.activity_type", defaultValue: "Activity"), selection: $activityType) {
                    ForEach(ActivityType.allCases, id: \.rawValue) { type in
                        Text(activityTypeTitle(type.rawValue)).tag(type.rawValue)
                    }
                }
            }

            Section(String(localized: "social.event.date_time", defaultValue: "Date and time")) {
                DatePicker(String(localized: "social.event.starts", defaultValue: "Starts"), selection: $startsAt, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .environment(\.timeZone, seriesTimeZone)
                    .accessibilityIdentifier("group.activity.starts_at")
                Picker(String(localized: "social.event.duration", defaultValue: "Duration (optional)"), selection: $durationMinutes) {
                    Text("Default · 1 hr").tag(0)
                    Text("30 min").tag(30)
                    Text("45 min").tag(45)
                    Text("1 hr").tag(60)
                    Text("1 hr 30 min").tag(90)
                    Text("2 hr").tag(120)
                    Text("3 hr").tag(180)
                    Text("4 hr").tag(240)
                }
            }

            if sourceGroupID != nil || editingActivity?.seriesId != nil {
                if editingActivity?.seriesId != nil {
                    Section {
                        Picker(String(localized: "Apply changes to", table: "GroupRecurrence"), selection: $editScope) {
                            Text(String(localized: "This activity", table: "GroupRecurrence")).tag("this")
                            Text(String(localized: "This and following activities", table: "GroupRecurrence")).tag("following")
                            Text(String(localized: "Entire series", table: "GroupRecurrence")).tag("series")
                        }
                        .accessibilityIdentifier("group.activity.edit_scope")
                    }
                }
                if editingActivity?.seriesId == nil || editScope != "this" {
                    GroupRecurrenceFields(repeats: $repeatsWeekly, intervalWeeks: $intervalWeeks, weekdays: $repeatWeekdays, hasEnd: $hasRepeatEnd, endDate: $repeatEnd, firstDate: startsAt, timeZone: seriesTimeZone)
                }
            }

            Section {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField(
                        String(
                            localized: "social.event.location.placeholder",
                            defaultValue: "Search for a place or address"
                        ),
                        text: $locationName
                    )
                    .outboundInputFocus($isLocationFieldFocused)
                    .accessibilityIdentifier("group.activity.location")
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .inputSubmissionAnalytics(.activityEvent)
                    .onSubmit { isLocationFieldFocused = false }

                    if isResolvingLocation {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(
                                String(
                                    localized: "social.event.location.search.resolving",
                                    defaultValue: "Selecting location"
                                )
                            )
                    }
                }

                if isLocationFieldFocused {
                    ForEach(locationSearch.completions, id: \.suggestionID) { completion in
                        Button {
                            Task { await select(completion) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "mappin.and.ellipse")
                                    .foregroundStyle(OutboundPalette.companion)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(completion.title)
                                        .foregroundStyle(.primary)
                                    if !completion.subtitle.isEmpty {
                                        Text(completion.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isResolvingLocation)
                    }
                }

                Button {
                    isLocationFieldFocused = false
                    locationSearch.clear()
                    showsMapPicker = true
                } label: {
                    Label(
                        String(
                            localized: "social.event.location.choose_on_map",
                            defaultValue: "Choose on map"
                        ),
                        systemImage: "map"
                    )
                }
            } header: {
                Text(String(localized: "social.event.meet_at", defaultValue: "Meet at"))
            }

            if isScheduledGroupRun {
                Section {
                    if let selectedRoute {
                        RoutePreviewMap(points: selectedRoute.directedPoints, showsEndpoints: true)
                            .frame(height: 180)
                            .accessibilityLabel(String(localized: "group.event.route.preview", defaultValue: "Event route preview", table: "GroupEventRoute"))
                        Text(selectedRoute.name).font(.headline)
                        Toggle(String(localized: "community.routes.reverse", defaultValue: "Follow in reverse"), isOn: Binding(
                            get: { selectedRoute.direction == .reverse },
                            set: { self.selectedRoute = selectedRoute.withDirection($0 ? .reverse : .forward); routeChanged = true }
                        ))
                        .accessibilityIdentifier("group.activity.route.reverse")
                        if let attribution = selectedRoute.attribution { Text(attribution).font(.caption).foregroundStyle(.secondary) }
                    }
                } header: {
                    HStack {
                        Text(String(localized: "record.setup.route", defaultValue: "Route"))
                        Spacer()
                        Button(action: openRoutePicker) {
                            Image(systemName: selectedRoute == nil ? "plus" : "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(OutboundIconButtonStyle())
                        .accessibilityLabel(selectedRoute == nil
                            ? String(localized: "group.event.route.choose", defaultValue: "Choose route", table: "GroupEventRoute")
                            : String(localized: "group.event.route.change", defaultValue: "Change route", table: "GroupEventRoute"))
                        .accessibilityIdentifier("group.activity.route.choose")
                        if selectedRoute != nil {
                            Button(role: .destructive) {
                                selectedRoute = nil; routeChanged = true
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(OutboundIconButtonStyle())
                            .tint(.red)
                            .accessibilityLabel(String(localized: "group.event.route.remove", defaultValue: "Remove route", table: "GroupEventRoute"))
                            .accessibilityIdentifier("group.activity.route.remove")
                        }
                    }
                    .textCase(nil)
                }
            }

            Section(noteLabel) {
                TextField(notePlaceholder, text: $note, axis: .vertical)
                    .lineLimit(2...4)
                    .outboundInputFocus($focusedInput, equals: "note")
                    .accessibilityIdentifier("group.activity.note")
            }

            Section {
                Toggle(isOn: $joinVirtually) {
                    Label("Join virtually", systemImage: "wifi")
                }
                Text("People can join without meeting at the listed location.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        Spacer()
                        if isSubmitting {
                            ProgressView()
                        } else if editingActivity != nil {
                            Text("Save changes").fontWeight(.semibold)
                        } else {
                            Text(sourceGroupID == nil
                                 ? String(localized: "social.event.create_and_invite", defaultValue: "Create and invite")
                                 : String(localized: "group.event.create", defaultValue: "Create activity"))
                                .fontWeight(.semibold)
                        }
                        Spacer()
                    }
                }
                .disabled(isSubmitting || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (repeatsWeekly && repeatWeekdays.isEmpty))
                .accessibilityIdentifier("group.activity.save")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .outboundDismissKeyboardOnOutsideTap {
            focusedInput = nil
            isLocationFieldFocused = false
        }
        .onChange(of: locationName) { _, query in
            guard isLocationFieldFocused else { return }
            selectedLocationCoordinate = nil
            selectedLocationName = nil
            locationSearch.update(query: query)
        }
        .onChange(of: isLocationFieldFocused) { _, isFocused in
            if isFocused {
                locationSearch.update(query: locationName)
            } else {
                locationSearch.clear()
            }
        }
    }

    private func inviteStep(_ activity: ActivityEventDetailDTO) -> some View {
        List {
            Section {
                ActivityEventSummaryContent(
                    title: activity.title,
                    startsAt: activity.startsAt,
                    locationName: activity.locationName,
                    note: activity.paceNote
                )
            }

            Section(inviteFriendsLabel) {
                ForEach(socialStore.connections.filter { $0.status == "accepted" }) { connection in
                    SocialProfileSelectionRow(person: connection.person, entrySource: "member_invite_picker") {
                        if selectedConnectionIDs.contains(connection.person.id) {
                            selectedConnectionIDs.remove(connection.person.id)
                        } else {
                            selectedConnectionIDs.insert(connection.person.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(connection.person.displayName).foregroundStyle(.primary)
                                Text("@\(connection.person.username)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: selectedConnectionIDs.contains(connection.person.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selectedConnectionIDs.contains(connection.person.id) ? OutboundPalette.companion : .secondary)
                        }
                    }
                }
            }

            Section {
                if let shareURL {
                    ShareLink(item: String(localized: "Join \(activity.title) on Plainstride: \(shareURL.absoluteString)")) {
                        Label(String(localized: "social.event.share_link", defaultValue: "Share link"), systemImage: "square.and.arrow.up")
                    }
                } else {
                    Button {
                        Task { shareURL = await socialStore.invitationURL(forActivityEvent: activity.id) }
                    } label: {
                        Label(String(localized: "social.event.create_share_link", defaultValue: "Create share link"), systemImage: "link")
                    }
                }

                Button {
                    Task {
                        isSubmitting = true
                        if await socialStore.inviteConnections(Array(selectedConnectionIDs), toActivityEvent: activity.id) {
                            onCompleted()
                            dismiss()
                        }
                        isSubmitting = false
                    }
                } label: {
                    HStack {
                        Spacer()
                        if isSubmitting { ProgressView() } else { Text(String(localized: "social.event.send_invitations", defaultValue: "Send invitations")).fontWeight(.semibold) }
                        Spacer()
                    }
                }
                .disabled(isSubmitting || selectedConnectionIDs.isEmpty)
            }
        }
    }

    private func submit() async {
        focusedInput = nil
        isLocationFieldFocused = false
        if let editingActivity {
            await update(editingActivity)
        } else {
            await create()
        }
    }

    private func update(_ activity: ActivityEventDetailDTO) async {
        isSubmitting = true
        defer { isSubmitting = false }
        let request = UpdateActivityEventRequestDTO(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            activityType: activityType,
            startsAt: startsAt,
            locationName: locationName.locationNameForSubmission,
            latitude: selectedLocationCoordinate?.latitude,
            longitude: selectedLocationCoordinate?.longitude,
            note: note.nilIfBlank,
            durationMinutes: durationMinutes == 0 ? ActivityEventTiming.defaultDurationMinutes : durationMinutes,
            participationMode: joinVirtually ? "hybrid" : "in_person",
            recurrence: editScope == "this" ? nil : recurrenceRequest,
            scope: editScope,
            stopRepeating: activity.seriesId != nil && editScope != "this" && !repeatsWeekly,
            route: routeMutation
        )
        if let updated = await socialStore.updateActivityEvent(id: activity.id, request: request) {
            onUpdated?(updated)
            if activity.seriesId != nil { await analyticsManager?.track(.init(.activityEventSeriesChanged, properties: [.selectionType: .string(editScope), .result: .string("success")])) }
            await trackRouteSave()
            onCompleted()
            dismiss()
        } else {
            submissionFeedback = String(localized: "Activity could not be saved. Try again.", table: "GroupRecurrence")
            if activity.seriesId != nil { await analyticsManager?.track(.init(.activityEventSeriesChanged, properties: [.selectionType: .string(editScope), .result: .string("failure")])) }
        }
    }

    private func create() async {
        isSubmitting = true
        defer { isSubmitting = false }
        created = await socialStore.createActivityEvent(CreateActivityEventRequestDTO(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            activityType: activityType,
            startsAt: startsAt,
            locationName: locationName.locationNameForSubmission,
            latitude: selectedLocationCoordinate?.latitude,
            longitude: selectedLocationCoordinate?.longitude,
            note: note.nilIfBlank,
            durationMinutes: durationMinutes == 0 ? ActivityEventTiming.defaultDurationMinutes : durationMinutes,
            groupId: sourceGroupID,
            participationMode: joinVirtually ? "hybrid" : "in_person",
            recurrence: recurrenceRequest,
            idempotencyKey: creationKey,
            route: isScheduledGroupRun ? selectedRoute.map { .attach($0) } : nil
        ))
        if created == nil { submissionFeedback = String(localized: "Activity could not be saved. Try again.", table: "GroupRecurrence") }
        if created != nil { await trackRouteSave() }
        if created != nil, sourceGroupID != nil {
            if repeatsWeekly { await analyticsManager?.track(.init(.activityEventRecurrenceConfigured, properties: [.selectionType: .string("weekly"), .sourceType: .string("group_activity")])) }
            onCompleted()
            dismiss()
        }
    }

    private var isScheduledGroupRun: Bool {
        (sourceGroupID != nil || editingActivity?.group != nil) && activityType == ActivityType.running.rawValue
    }

    private var routeMutation: ActivityEventRouteMutation? {
        // Editing unrelated fields must not replace or clear another client's route.
        guard isScheduledGroupRun else { return editingActivity?.route != nil ? .remove : nil }
        guard routeChanged else { return nil }
        return selectedRoute.map { .attach($0) } ?? .remove
    }

    private func openRoutePicker() {
        guard isScheduledGroupRun else { return }
        focusedInput = nil; isLocationFieldFocused = false
        let start = selectedLocationCoordinate.map {
            LoopPlanningPlace(id: UUID(), name: locationName.locationNameForSubmission ?? String(localized: "social.event.meet_at", defaultValue: "Meet at"), coordinate: .init(latitude: $0.latitude, longitude: $0.longitude))
        }
        let draft = CommunityRouteSelectionDraft(initialSelection: selectedRoute, presenter: routePresenter, usesLaunchPreferences: false, defaultStart: start)
        routeDraft = draft
        draft.openRouteSelection(activity: .running, distanceM: selectedRoute?.plannerTargetDistanceM, preferences: preferences, store: routeStore, authStore: authStore, analytics: analyticsManager,
            onCancel: { routeDraft = nil }, onSelect: { route in
                selectedRoute = route; routeChanged = true; routeDraft = nil
            })
    }

    private func trackRouteSave() async {
        guard routeChanged || (editingActivity == nil && selectedRoute != nil) else { return }
        await analyticsManager?.track(.init(selectedRoute == nil ? .routeRemoved : .routeSelected, properties: [
            .sourceType: .string("scheduled_group_run"), .selectionType: .string(selectedRoute?.direction.rawValue ?? "removed")
        ]))
    }

    private var recurrenceRequest: ActivityEventRecurrenceDTO? {
        guard repeatsWeekly, sourceGroupID != nil || editingActivity?.seriesId != nil else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = seriesTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return .init(timeZone: seriesTimeZone.identifier, intervalWeeks: intervalWeeks, weekdays: repeatWeekdays.sorted(), untilDate: hasRepeatEnd ? formatter.string(from: repeatEnd) : nil)
    }

    private var planningTitle: String {
        sourceGroupID == nil
            ? String(localized: "social.create.plan", defaultValue: "Plan an activity")
            : String(localized: "group.event.plan", defaultValue: "Plan an activity")
    }

    private func activityTypeTitle(_ rawValue: String) -> String {
        switch rawValue {
        case ActivityType.cycling.rawValue: return String(localized: "social.activity.cycling", defaultValue: "Cycling")
        case ActivityType.hiking.rawValue: return String(localized: "social.activity.hiking", defaultValue: "Hiking")
        case ActivityType.walking.rawValue: return String(localized: "social.activity.walking", defaultValue: "Walking")
        case ActivityType.swimming.rawValue: return String(localized: "social.activity.swimming", defaultValue: "Swimming")
        case ActivityType.strengthTraining.rawValue: return String(localized: "social.activity.strength", defaultValue: "Strength")
        case ActivityType.mobility.rawValue: return String(localized: "social.activity.mobility", defaultValue: "Mobility")
        default: return String(localized: "social.activity.running", defaultValue: "Running")
        }
    }

    private var eventNameLabel: String {
        sourceGroupID == nil
            ? String(localized: "social.event.run_name", defaultValue: "Run name")
            : String(localized: "group.event.name", defaultValue: "Activity name")
    }

    private var eventTitlePlaceholder: String {
        sourceGroupID == nil
            ? String(localized: "social.event.title.placeholder", defaultValue: "Saturday easy run")
            : String(localized: "group.event.title.placeholder", defaultValue: "Saturday morning workout")
    }

    private var noteLabel: String {
        sourceGroupID == nil
            ? String(localized: "social.event.pace_note", defaultValue: "Pace / note")
            : String(localized: "group.event.note", defaultValue: "Plan / note")
    }

    private var notePlaceholder: String {
        sourceGroupID == nil
            ? String(localized: "social.event.note.placeholder", defaultValue: "Easy, conversational pace")
            : String(localized: "group.event.note.placeholder", defaultValue: "Walk, ride, gym session—anything that feels good")
    }

    private var inviteFriendsLabel: String {
        String(localized: "social.event.invite_friends", defaultValue: "Invite running friends")
    }

    private func select(_ completion: MKLocalSearchCompletion) async {
        isResolvingLocation = true
        let resolveToken = locationResolveToken
        let place = await locationSearch.resolve(completion)
        guard resolveToken == locationResolveToken else { return }
        isResolvingLocation = false
        apply(place, source: "autocomplete")
    }

    private func apply(_ place: ActivityEventPlace, source: String) {
        isLocationFieldFocused = false
        locationSearch.clear()
        locationResolveToken += 1
        let boundedName = String(place.displayName.prefix(120))
        locationName = boundedName
        selectedLocationName = boundedName
        selectedLocationCoordinate = place.coordinate

        Task {
            await analyticsManager?.track(.init(.activityEventLocationSelected, properties: [
                .sourceType: .string(source),
            ]))
        }
    }
}

struct ActivityEventSummaryContent: View {
    var showsAttendanceIcon: Bool = true
    let title: String
    let startsAt: Date
    let locationName: String?
    let note: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Text(startsAt.formatted(.dateTime.weekday(.abbreviated))).font(.caption2).textCase(.uppercase)
                Text(startsAt.formatted(.dateTime.day())).font(.title2).fontWeight(.semibold)
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text([startsAt.formatted(date: .omitted, time: .shortened), locationName].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary)
                if let note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
                if showsAttendanceIcon {
                    Image(systemName: "person.2.wave.2")
                        .accessibilityLabel(String(localized: "social.event.flexible_location", defaultValue: "Flexible attendance"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(OutboundPalette.companion)
                }
            }
        }
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var locationNameForSubmission: String? {
        nilIfBlank.map { String($0.prefix(120)) }
    }
}
