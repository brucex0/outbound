@preconcurrency import AVFoundation
import Combine
import Speech
import SwiftUI

struct SafetyContactsSettingsView: View {
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var safetyContactStore: SafetyContactStore
    @EnvironmentObject private var socialStore: TogetherStore

    private var connections: [SocialConnectionDTO] {
        socialStore.connections.filter { $0.status == "accepted" }.sorted(by: SocialConnectionDTO.previewOrder)
    }

    var body: some View {
        Form {
            Section {
                Toggle(
                    String(localized: "trusted_contacts.default_share", defaultValue: "Cheer me on by default"),
                    isOn: Binding(
                        get: { safetyContactStore.sharesWithTrustedContactsByDefault },
                        set: { enabled in
                            safetyContactStore.setSharesWithTrustedContactsByDefault(enabled)
                            trackPreference(type: "trusted_contacts_default_share", selection: enabled ? "on" : "off")
                        }
                    )
                )
                .disabled(safetyContactStore.trustedConnectionIDs.isEmpty)
            } footer: {
                Text("When enabled, your trusted contacts are invited automatically when you start an activity.")
            }

            Section("Trusted contacts") {
                if !socialStore.hasLoadedConnections {
                    ProgressView("Loading your people…")
                } else if connections.isEmpty {
                    ContentUnavailableView(
                        "No connections yet",
                        systemImage: "person.2",
                        description: Text("Connect with someone in Together, then return here to make them a trusted contact.")
                    )
                    NavigationLink("Open connections") { SocialConnectionsView() }
                } else {
                    ForEach(connections) { connection in
                        Toggle(isOn: Binding(
                            get: { safetyContactStore.isTrusted(connection.person.id) },
                            set: { trusted in
                                safetyContactStore.setTrusted(connection.person.id, isTrusted: trusted)
                                trackPreference(type: "trusted_contact", selection: trusted ? "added" : "removed")
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(connection.person.displayName)
                                Text("@\(connection.person.username)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.orange)
                    }
                }
            }
        }
        .navigationTitle("Trusted Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !socialStore.hasLoadedConnections { await socialStore.refreshConnections() }
        }
    }

    private func trackPreference(type: String, selection: String) {
        Task {
            await analyticsManager?.track(.init(.preferenceChanged, properties: [
                .changeType: .string(type),
                .selectionType: .string(selection),
            ]))
        }
    }
}

struct GearSettingsCard: View {
    @EnvironmentObject var activityStore: ActivityStore
    @EnvironmentObject var gearStore: GearStore
    @EnvironmentObject var measurementPreferences: MeasurementPreferences
    @State private var isAddShoePresented = false
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.snappy) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "shoeprints.fill")
                        .foregroundStyle(.orange)
                        .frame(width: 26)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Shoes")
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                        Text(selectedShoeSummary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shoes")
            .accessibilityValue(selectedShoeSummary)
            .accessibilityHint(isExpanded ? "Collapse shoe settings" : "Expand shoe settings")

            if isExpanded {
                Button {
                    isAddShoePresented = true
                } label: {
                    Label("Add Shoe", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
                .accessibilityLabel("Add shoe")

                if gearStore.shoes.isEmpty {
                    Text("Add your current pair and Plainstride will attach it to new runs by default.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 8) {
                        ForEach(mileageSummaries) { summary in
                            let shoe = summary.item
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    Image(systemName: "shoeprints.fill")
                                        .foregroundStyle(shoe.retiredAt == nil ? .orange : .secondary)
                                        .frame(width: 26)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(shoe.displayName)
                                            .font(.subheadline.weight(.semibold))
                                        Text(statisticsAvailable ? shoeStatusText(summary) : String(localized: "statistics.unavailable.title"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    if gearStore.defaultShoeID == shoe.id {
                                        Text("Default")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.orange)
                                    } else if shoe.retiredAt == nil {
                                        Button("Use") { gearStore.setDefault(shoe) }
                                            .font(.caption.weight(.semibold))
                                    }

                                    if shoe.retiredAt == nil {
                                        Button {
                                            gearStore.retire(shoe)
                                        } label: {
                                            Image(systemName: "archivebox")
                                        }
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("Retire shoe")
                                    }
                                }

                                if statisticsAvailable {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(mileageText(summary))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                    Spacer()
                                    Text("\(retirementPercent(summary))%")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                ProgressView(value: summary.usageFraction)
                                    .tint(shoe.retiredAt == nil ? .orange : .secondary)
                                    .accessibilityLabel("Shoe mileage")
                                    .accessibilityValue(mileageText(summary))
                                }
                            }
                            .padding(10)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
        .padding()
        .background(Color.orange.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .sheet(isPresented: $isAddShoePresented) {
            AddShoeView()
                .environmentObject(gearStore)
        }
    }

    private var statisticsAvailable: Bool { AuthStore.currentUserId == nil || activityStore.accountStatistics != nil }

    private var mileageSummaries: [GearMileageSummary] {
        if !statisticsAvailable {
            return gearStore.shoes.map { GearMileageSummary(item: $0, distanceMeters: 0, lastUsedAt: nil) }
        }
        return gearStore.mileageSummaries(from: activityStore.activities, statistics: activityStore.accountStatistics)
    }

    private var selectedShoeSummary: String {
        if let defaultShoe = gearStore.defaultShoe {
            return String(localized: "Selected: \(defaultShoe.displayName)")
        }
        return gearStore.shoes.isEmpty ? "No shoe selected" : "\(gearStore.activeShoes.count) active"
    }

    private func shoeStatusText(_ summary: GearMileageSummary) -> String {
        let shoe = summary.item
        if let retiredAt = shoe.retiredAt {
            let retiredDate = retiredAt.formatted(date: .abbreviated, time: .omitted)
            return "Retired \(retiredDate)"
        }
        if let lastUsedAt = summary.lastUsedAt {
            let lastUsedDate = lastUsedAt.formatted(date: .abbreviated, time: .omitted)
            return "Last used \(lastUsedDate)"
        }
        return "No saved runs yet"
    }

    private func mileageText(_ summary: GearMileageSummary) -> String {
        let tracked = measurementPreferences.unitSystem.distanceString(meters: summary.distanceMeters, fractionDigits: 1)
        let recommended = measurementPreferences.unitSystem.distanceString(meters: summary.item.distanceLimitM, fractionDigits: 0)
        return "\(tracked) / \(recommended)"
    }

    private func retirementPercent(_ summary: GearMileageSummary) -> Int {
        Int((summary.usageFraction * 100).rounded())
    }
}

struct AddShoeView: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var gearStore: GearStore
    @EnvironmentObject var measurementPreferences: MeasurementPreferences
    @State private var purpose: GearPurpose = .dailyTrainer
    @State private var shoeQuery = ""
    @State private var limitText = ""
    @State private var selectedCatalogEntry: GearShoeCatalogEntry?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Purpose", selection: $purpose) {
                    ForEach(GearPurpose.allCases) { purpose in
                        Text(purpose.title).tag(purpose)
                    }
                }
                .pickerStyle(.menu)

                TextField("Search brand or model", text: $shoeQuery)
                    .outboundInputFocus($focusedInput, equals: "shoeQuery")
                    .submitLabel(.next)
                    .inputSubmissionAnalytics(.shoes)
                    .onSubmit { focusedInput = "limitText" }
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()

                if let bestMatch {
                    Button {
                        applyCatalogEntry(bestMatch)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(bestMatch.displayName)
                                    .font(.subheadline.weight(.semibold))
                                Text(bestMatch.purpose.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Text("Use")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.orange)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Text("Retire around")
                    Spacer()
                    TextField("", text: $limitText)
                        .submitLabel(.done)
                        .onSubmit { focusedInput = nil }
                        .outboundInputFocus($focusedInput, equals: "limitText")
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 72)
                    Text(measurementPreferences.unitSystem.distanceUnit)
                        .foregroundStyle(.secondary)
                }

                Text(retirementHintText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Add Shoe")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                prepareDefaultsIfNeeded()
            }
            .onChange(of: purpose) { oldPurpose, newPurpose in
                if limitText == formattedLimitText(for: oldPurpose.suggestedDistanceLimitM) {
                    limitText = formattedLimitText(for: newPurpose.suggestedDistanceLimitM)
                }
                selectedCatalogEntry = nil
            }
            .onChange(of: shoeQuery) { _, newValue in
                if selectedCatalogEntry?.displayName != newValue {
                    selectedCatalogEntry = nil
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        gearStore.addShoe(
                            name: purpose.suggestedNickname,
                            brand: resolvedBrand,
                            model: resolvedModel,
                            purpose: purpose,
                            distanceLimitM: resolvedDistanceLimitM
                        )
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canAddShoe)
                }
            }
        }
    }

    private var bestMatch: GearShoeCatalogEntry? {
        guard selectedCatalogEntry == nil else { return nil }
        return GearShoeCatalog.bestMatch(for: shoeQuery, purpose: purpose)
    }

    private var resolvedCatalogEntry: GearShoeCatalogEntry? {
        selectedCatalogEntry ?? bestMatch
    }

    private var resolvedBrand: String {
        if let resolvedCatalogEntry { return resolvedCatalogEntry.brand }
        return ""
    }

    private var resolvedModel: String {
        if let resolvedCatalogEntry { return resolvedCatalogEntry.model }
        return shoeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resolvedDistanceLimitM: Double {
        if let entryLimit = resolvedCatalogEntry?.distanceLimitM {
            return entryLimit
        }
        let value = Double(limitText) ?? measurementPreferences.unitSystem.distanceValue(meters: purpose.suggestedDistanceLimitM)
        return measurementPreferences.unitSystem.distanceMeters(from: value)
    }

    private var canAddShoe: Bool {
        if resolvedCatalogEntry != nil { return true }
        return !shoeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func applyCatalogEntry(_ entry: GearShoeCatalogEntry) {
        focusedInput = nil
        selectedCatalogEntry = entry
        shoeQuery = entry.displayName
        if let distanceLimitM = entry.distanceLimitM {
            limitText = formattedLimitText(for: distanceLimitM)
        }
    }

    private func prepareDefaultsIfNeeded() {
        guard limitText.isEmpty else { return }
        limitText = formattedLimitText(for: purpose.suggestedDistanceLimitM)
    }

    private func formattedLimitText(for meters: Double) -> String {
        String(format: "%.0f", measurementPreferences.unitSystem.distanceValue(meters: meters))
    }

    private var retirementHintText: String {
        let range = purpose.suggestedDistanceRangeM
        let lower = formattedLimitText(for: range.lowerBound)
        let upper = formattedLimitText(for: range.upperBound)
        return "\(purpose.retirementHintPrefix) \(lower)-\(upper) \(measurementPreferences.unitSystem.distanceUnit)."
    }
}

struct AssistantView: View {
    @FocusState private var focusedInput: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @EnvironmentObject private var assistantStore: AssistantStore
    @EnvironmentObject private var guideCatalog: GuideCatalogStore
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var goalStore: GoalStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    @EnvironmentObject private var gearStore: GearStore
    @StateObject private var voiceCommandStore = AssistantVoiceCommandStore()
    @State private var isInterpreting = false
    @State private var pendingSendTask: Task<Void, Never>?
    @State private var pendingManualWorkoutDraft: ManualWorkoutDraft?
    @State private var showsManualWorkoutEntry = false

    let screenName: String
    let isRecordingActive: Bool
    let focusedActivity: SessionIntent?
    let onApplyFocusedActivity: ((SessionIntent) -> Void)?
    let analyticsDestination: String?

    init(
        screenName: String,
        isRecordingActive: Bool,
        focusedActivity: SessionIntent? = nil,
        onApplyFocusedActivity: ((SessionIntent) -> Void)? = nil,
        analyticsDestination: String? = nil
    ) {
        self.screenName = screenName
        self.isRecordingActive = isRecordingActive
        self.focusedActivity = focusedActivity
        self.onApplyFocusedActivity = onApplyFocusedActivity
        self.analyticsDestination = analyticsDestination
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        contextHeader
                        suggestionsSection
                        conversationSection
                    }
                    .padding()
                }
                .background(Color(.systemGroupedBackground))
                .navigationTitle("Assistant")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbarContent }
                .safeAreaInset(edge: .bottom) {
                    composer
                        .background(.thinMaterial)
                }
                .task {
                    assistantStore.ensureSeedMessage()
                }
                .onDisappear {
                    pendingSendTask?.cancel()
                    pendingSendTask = nil
                }
                .onChange(of: assistantStore.messages.count) { _, _ in
                    guard let lastID = assistantStore.messages.last?.id else { return }
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
                .outboundInputBoundary(isActive: !showsManualWorkoutEntry)
                .sheet(isPresented: $showsManualWorkoutEntry) {
                    ManualWorkoutEntryView(draft: pendingManualWorkoutDraft ?? ManualWorkoutDraft()) { activity in
                        assistantStore.recordManualWorkoutSaved(title: activity.title)
                        pendingManualWorkoutDraft = nil
                    }
                    .environmentObject(activityStore)
                    .environmentObject(gearStore)
                    .environmentObject(measurementPreferences)
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Reset") {
                pendingManualWorkoutDraft = nil
                assistantStore.reset(context: assistantContext)
            }
            .font(.subheadline.weight(.semibold))
            .disabled(isInterpreting || assistantStore.isResponding)
        }
    }

    private var contextHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(personaAccentColor)
                .frame(width: 30, height: 30)
                .background(personaAccentColor.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text("Ask for a plan, a quick explanation, or help getting unstuck.")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(surfaceContextLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
    }

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(compactSuggestions) { suggestion in
                Button {
                    guard pendingSendTask == nil else { return }
                    trackMeaningfulEngagement(entrySource: "suggestion")
                    if suggestion.id == "today-history" {
                        routeThroughApp(.activityHistory)
                        return
                    }
                    pendingSendTask = Task {
                        defer { pendingSendTask = nil }
                        assistantStore.draft = suggestion.prompt
                        if suggestion.id == "log-workout" {
                            // A selected button is a fixed-format action, not language inference.
                            pendingManualWorkoutDraft = ManualWorkoutDraft()
                            assistantStore.draft = ""
                            assistantStore.recordManualWorkoutTurn(userText: suggestion.prompt,
                                assistantText: ManualWorkoutDraft.MissingField.activityType.question)
                        } else {
                            await sendDraft(trackEngagement: false, capability: suggestion.capability)
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: suggestion.capability.symbolName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(personaAccentColor)
                        Text(suggestion.title)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isInterpreting || assistantStore.isResponding)
            }
        }
    }

    private var conversationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(assistantStore.messages) { message in
                AssistantBubble(
                    message: message,
                    accentColor: personaAccentColor
                )
                .id(message.id)
            }

            if let confirmation = assistantStore.pendingCompanionConfirmation {
                VStack(alignment: .leading, spacing: 10) {
                    Text(confirmation.title)
                        .font(.subheadline.weight(.semibold))
                    Text(confirmation.explanation)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button(confirmation.rejectLabel) {
                            Task { await assistantStore.decidePendingCompanionAction(accept: false) }
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                        Button(confirmation.acceptLabel) {
                            Task {
                                await assistantStore.decidePendingCompanionAction(
                                    accept: true,
                                    afterSuccessfulUpdate: {
                                        try await trainingPlanStore.refetchAfterWorkoutMutation()
                                    }
                                )
                            }
                        }
                        .buttonStyle(OutboundButtonStyle(.primary))
                    }
                }
                .padding(12)
                .background(personaAccentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }

            if let draft = pendingManualWorkoutDraft, draft.firstMissingField == nil {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Workout ready to review", systemImage: "figure.run.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(personaAccentColor)
                    Text(manualWorkoutSummary(draft))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Cancel", role: .cancel) { pendingManualWorkoutDraft = nil }
                            .buttonStyle(OutboundButtonStyle(.secondary))
                        Button("Review and Save") { showsManualWorkoutEntry = true }
                            .buttonStyle(OutboundButtonStyle(.primary))
                    }
                    .disabled(isInterpreting || assistantStore.isResponding)
                }
                .padding(12)
                .background(personaAccentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }

            if let draft = pendingManualWorkoutDraft, draft.firstMissingField != nil {
                Button("Enter workout details") {
                    trackMeaningfulEngagement(entrySource: "manual_entry")
                    showsManualWorkoutEntry = true
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
                .disabled(isInterpreting || assistantStore.isResponding)
            }

            if assistantStore.isResponding || isInterpreting {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Thinking...")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let statusLine = voiceStatusLine {
                HStack(spacing: 8) {
                    if voiceCommandStore.isRecording {
                        AssistantListeningWave(accentColor: personaAccentColor)
                    }

                    Text(statusLine)
                        .font(.caption.weight(voiceCommandStore.isRecording ? .semibold : .regular))
                        .foregroundStyle(voiceCommandStore.isRecording ? personaAccentColor : .secondary)
                }
                .padding(.horizontal, 4)
            }

            HStack(alignment: .bottom, spacing: 12) {
                TextField("Ask for help", text: $assistantStore.draft, axis: .vertical)
                    .outboundInputFocus($focusedInput, equals: "assistantStore_draft")
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)

                Button {
                    guard pendingSendTask == nil else { return }
                    pendingSendTask = Task {
                        defer { pendingSendTask = nil }
                        await sendDraft()
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 30))
                }
                .disabled(assistantStore.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || assistantStore.isResponding || isInterpreting)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var voiceStatusLine: String? {
        if voiceCommandStore.isRecording {
            return voiceCommandStore.liveTranscript.isEmpty ? String(localized: "Listening...") : String(localized: "Listening")
        }
        return voiceCommandStore.statusMessage
    }

    private var assistantContext: AssistantContext {
        let statistics = activityStore.accountStatistics
        let hasKnownSourceContext = statistics.map { $0.includesDirectGarminActivities == false }
            ?? (AuthStore.currentUserId == nil && !activityStore.activities.contains { $0.source.kind == .garmin })
        return AssistantContext(
            guideName: guideCatalog.selectedPersona.template.displayName,
            activityCount: hasKnownSourceContext ? (statistics?.lifetime.activityCount ?? activityStore.activities.count) : nil,
            weeklyDistanceKilometers: hasKnownSourceContext ? weeklyDistanceKilometers : nil,
            currentGoalSummary: hasKnownSourceContext ? goalStore.progress?.summaryLine : nil,
            currentScreen: screenName,
            isRecordingActive: isRecordingActive,
            timeZoneIdentifier: TimeZone.current.identifier,
            currentWorkoutID: focusedActivity?.id
        )
    }

    private func routeThroughApp(_ target: AssistantNavigationTarget) {
        appNavigationStore.open(target)
        dismiss()
    }

    private var compactSuggestions: [AssistantSuggestion] {
        if focusedActivity != nil {
            return [
                AssistantSuggestion(
                    id: "today-easier",
                    capability: .plan,
                    title: String(localized: "assistant.assistant.today.easier", defaultValue: "Make this workout easier"),
                    prompt: String(localized: "assistant.assistant.prompt.today.easier", defaultValue: "Make today’s workout easier")
                ),
                AssistantSuggestion(
                    id: "today-why",
                    capability: .discover,
                    title: String(localized: "assistant.assistant.today.why", defaultValue: "Why this workout?"),
                    prompt: String(localized: "assistant.assistant.prompt.today.why", defaultValue: "Why is this the right workout for me today?")
                ),
                AssistantSuggestion(
                    id: "today-history",
                    capability: .navigate,
                    title: String(localized: "assistant.assistant.today.history", defaultValue: "Open activity history"),
                    prompt: String(localized: "assistant.assistant.prompt.today.history", defaultValue: "Open my activity history")
                )
            ]
            .compactMap { $0 }
        }
        return [
            AssistantSuggestion(
                id: "log-workout",
                capability: .plan,
                title: String(localized: "assistant.assistant.suggestion.log.workout", defaultValue: "Log a workout"),
                prompt: String(localized: "assistant.assistant.prompt.log.workout", defaultValue: "Log a workout I already completed")
            ),
            assistantStore.suggestions.first { $0.capability == .plan },
            assistantStore.suggestions.first { $0.capability == .support },
            assistantStore.suggestions.first { $0.capability == .brainstorm }
        ]
        .compactMap { $0 }
    }

    private var surfaceContextLine: String {
        if let focusedActivity {
            return String(localized: "Focused on Today: \(focusedActivity.title) · \(focusedActivity.detail)")
        }
        return String(localized: "Helping with \(screenName)")
    }

    private func sendDraft(trackEngagement: Bool = true, capability: AssistantCapability? = nil) async {
        let prompt = assistantStore.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isInterpreting, !assistantStore.isResponding else { return }
        focusedInput = nil
        if trackEngagement { trackMeaningfulEngagement(entrySource: "message") }
        isInterpreting = true
        assistantStore.draft = ""
        defer { isInterpreting = false }
        let interpretationStarted = ContinuousClock.now
        let result = await assistantStore.interpretPrompt(prompt, context: assistantContext,
            manualDraft: pendingManualWorkoutDraft, unitSystem: measurementPreferences.unitSystem)
        let elapsed = interpretationStarted.duration(to: .now).components
        let milliseconds = Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1_000_000_000_000_000
        await analyticsManager?.track(ProductAnalyticsEvent(.assistantInterpretationCompleted, properties: [
            .sourceType: .string(result.source), .result: .string(result.result),
            .latencyBucket: .string(ProductAnalyticsBucket.latency(milliseconds: milliseconds))
        ]))
        guard !Task.isCancelled, result.result != "cancelled" else { return }
        if result.result == "invalid_input" {
            assistantStore.draft = prompt
            assistantStore.recordManualWorkoutTurn(userText: prompt, assistantText: String(localized:
                "assistant.interpretation.too_long", defaultValue: "Please shorten your message to 4,000 characters."))
            return
        }
        guard let interpretation = result.interpretation else {
            assistantStore.recordManualWorkoutTurn(userText: prompt, assistantText: String(localized:
                "assistant.interpretation.unavailable", defaultValue: "I couldn’t understand that request right now. Try again, or enter workout details directly."))
            if pendingManualWorkoutDraft != nil { showsManualWorkoutEntry = true }
            return
        }
        if interpretation.kind == "cancelManualWorkout", pendingManualWorkoutDraft != nil {
            pendingManualWorkoutDraft = nil
            assistantStore.recordManualWorkoutTurn(userText: prompt,
                assistantText: String(localized: "assistant.manual.cancelled", defaultValue: "Workout draft cancelled."))
            return
        }
        if interpretation.kind == "manualWorkout" {
            let original = pendingManualWorkoutDraft ?? ManualWorkoutDraft()
            guard case .success(let parsed) = interpretation.updateResult(original) else {
                pendingManualWorkoutDraft = original
                assistantStore.recordManualWorkoutTurn(userText: prompt,
                    assistantText: String(localized: "assistant.interpretation.clarify", defaultValue: "Please clarify the workout details, or enter them directly."))
                return
            }
            pendingManualWorkoutDraft = parsed
            let reply = interpretation.clarificationText ?? parsed.firstMissingField?.question
                ?? String(localized: "I have the workout details. Review them before I save anything.")
            assistantStore.recordManualWorkoutTurn(userText: prompt, assistantText: reply)
            if parsed.firstMissingField == nil && interpretation.clarificationText == nil { showsManualWorkoutEntry = true }
            return
        }
        if interpretation.kind == "prepareActivity" {
            guard !isRecordingActive, interpretation.clarificationText == nil,
                  case .success(let intent) = interpretation.preparationResult(unitSystem: measurementPreferences.unitSystem) else {
                assistantStore.recordManualWorkoutTurn(userText: prompt,
                    assistantText: interpretation.clarificationText ?? String(localized: "assistant.activity.clarify", defaultValue: "Please choose an activity and one distance or duration goal. Use the activity button to set it up directly."))
                return
            }
            assistantStore.recordPreparedActivityCommand(transcript: prompt, intent: intent, context: assistantContext)
            appNavigationStore.prepareActivity(intent: intent)
            dismiss()
            return
        }
        if let clarification = interpretation.clarificationText {
            assistantStore.recordManualWorkoutTurn(userText: prompt, assistantText: clarification)
            return
        }
        if let target = await assistantStore.sendInterpretedPrompt(prompt, interpretation: interpretation,
            capability: capability, context: assistantContext) {
            routeThroughApp(target)
        }
    }

    private func trackMeaningfulEngagement(entrySource: String) {
        guard let analyticsDestination else { return }
        let event = ProductAnalyticsEvent(.assistantMeaningfulEngagement, properties: [
            .destination: .string(analyticsDestination),
            .entrySource: .string(entrySource)
        ])
        Task { await analyticsManager?.track(event) }
    }

    private func manualWorkoutSummary(_ draft: ManualWorkoutDraft) -> String {
        let type = (draft.activityType ?? .running).manualEntryTitle
        let duration = draft.durationMinutes ?? 0
        if let distance = draft.distanceMeters, distance > 0 {
            return String(localized: "\(type) · \(duration) min · \(measurementPreferences.unitSystem.distanceString(meters: distance, fractionDigits: 2))")
        }
        return String(localized: "\(type) · \(duration) min")
    }

    private var contextLine: String {
        if let summary = goalStore.progress?.summaryLine, !summary.isEmpty {
            return summary
        }
        guard let count = activityStore.accountStatistics?.lifetime.activityCount ?? (AuthStore.currentUserId == nil ? activityStore.activities.count : nil) else {
            return String(localized: "statistics.unavailable.title", defaultValue: "Statistics unavailable")
        }
        return String(localized: "statistics.saved_count", defaultValue: "\(count) saved activities")
    }

    private var weeklyDistanceKilometers: Double {
        if let statistics = activityStore.accountStatistics { return statistics.currentWeek.distanceMeters / 1000 }
        guard AuthStore.currentUserId == nil else { return 0 }
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start ?? .distantPast
        return activityStore.activities.filter { $0.startedAt >= start }.reduce(0) { $0 + $1.distanceM } / 1000
    }

    private var personaAccentColor: Color {
        guideCatalog.selectedTheme.accentColor
    }
}

private struct AssistantBubble: View {
    @Environment(\.outboundTheme) private var theme
    let message: AssistantMessage
    let accentColor: Color

    var body: some View {
        HStack {
            if message.author == .assistant {
                bubble
                Spacer(minLength: 42)
            } else {
                Spacer(minLength: 42)
                bubble
            }
        }
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let capability = message.capability, message.author == .assistant {
                Label(capability.title, systemImage: capability.symbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
            }

            Text(message.text)
                .font(.subheadline)
                .foregroundStyle(message.author == .assistant ? Color.primary : theme.actionForegroundColor)
        }
        .padding(14)
        .background(message.author == .assistant ? Color(.secondarySystemBackground) : theme.actionColor)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct AssistantListeningWave: View {
    let accentColor: Color

    private let barCount = 5

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.16)) { context in
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .frame(width: 3, height: barHeight(for: index, date: context.date))
                }
            }
            .frame(width: 28, height: 18)
        }
        .accessibilityHidden(true)
    }

    private func barHeight(for index: Int, date: Date) -> CGFloat {
        let phase = date.timeIntervalSinceReferenceDate * 7.0 + Double(index) * 0.72
        let normalized = (sin(phase) + 1) / 2
        return 5 + CGFloat(normalized) * 13
    }
}

@MainActor
private final class AssistantVoiceCommandStore: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var liveTranscript = ""

    private let audioEngine = AVAudioEngine()
    private lazy var recognizer = SFSpeechRecognizer(locale: AppLanguage.speechLocale)
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechAnalyzerSession: AnyObject?
    private var bestTranscript = ""
    private var onPartialTranscript: ((String) -> Void)?
    private var onFinalTranscript: ((String) -> Void)?

    func toggleRecording(
        onPartialTranscript: @escaping (String) -> Void,
        onFinalTranscript: @escaping (String) -> Void
    ) {
        if isRecording {
            finishRecording(shouldEmitTranscript: true)
        } else {
            self.onPartialTranscript = onPartialTranscript
            self.onFinalTranscript = onFinalTranscript
            requestPermissionAndStart()
        }
    }

    func cancelRecording() {
        finishRecording(shouldEmitTranscript: false)
    }

    private func requestPermissionAndStart() {
        statusMessage = nil
        SFSpeechRecognizer.requestAuthorization { [weak self] speechStatus in
            Self.requestMicrophonePermission { microphoneAllowed in
                Task { @MainActor in
                    guard let self else { return }
                    guard speechStatus == .authorized, microphoneAllowed else {
                        self.statusMessage = "Speech or microphone permission is off."
                        self.clearTranscriptHandlers()
                        return
                    }
                    self.startRecording()
                }
            }
        }
    }

    private nonisolated static func requestMicrophonePermission(_ completion: @Sendable @escaping (Bool) -> Void) {
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission(completionHandler: completion)
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission(completion)
        }
    }

    private func startRecording() {
        if #available(iOS 26.0, *),
           SpeechTranscriber.isAvailable {
            beginListeningState()
            Task { @MainActor in
                if await self.startSpeechAnalyzerRecordingIfPossible() {
                    return
                }
                self.finishRecording(shouldEmitTranscript: false)
            }
            return
        }

        startLegacyRecording()
    }

    private func beginListeningState() {
        isRecording = true
        statusMessage = nil
        bestTranscript = ""
        liveTranscript = ""
        onPartialTranscript?("")
    }

    @available(iOS 26.0, *)
    private func startSpeechAnalyzerRecordingIfPossible() async -> Bool {
        let session = AssistantSpeechAnalyzerSession(
            hints: AssistantRecognitionVocabulary.recognitionHints,
            onPartialTranscript: { [weak self] transcript in
                guard let self else { return }
                self.bestTranscript = transcript
                self.liveTranscript = transcript
                self.onPartialTranscript?(transcript)
            },
            onFinalTranscript: { [weak self] transcript in
                guard let self else { return }
                self.bestTranscript = transcript
                self.liveTranscript = transcript
                self.finishRecording(shouldEmitTranscript: true)
            },
            onFailure: { [weak self] message in
                guard let self else { return }
                self.statusMessage = message
                self.finishRecording(shouldEmitTranscript: false)
            }
        )

        guard await session.start() else { return false }
        speechAnalyzerSession = session
        return true
    }

    private func startLegacyRecording() {
        guard recognizer?.isAvailable == true else {
            statusMessage = "Speech recognition is unavailable right now."
            clearTranscriptHandlers()
            return
        }

        recognitionTask?.cancel()
        recognitionTask = nil
        bestTranscript = ""
        liveTranscript = ""
        onPartialTranscript?("")

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .search
        request.contextualStrings = AssistantRecognitionVocabulary.recognitionHints
        recognitionRequest = request

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
                request?.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            statusMessage = "Could not start listening."
            clearTranscriptHandlers()
            return
        }

        isRecording = true
        statusMessage = nil
        recognitionTask = recognizer?.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.bestTranscript = result.bestTranscription.formattedString
                    self.liveTranscript = self.bestTranscript
                    self.onPartialTranscript?(self.bestTranscript)
                    if result.isFinal {
                        self.finishRecording(shouldEmitTranscript: true)
                    }
                } else if error != nil {
                    self.finishRecording(shouldEmitTranscript: false)
                    self.statusMessage = "I could not catch that."
                }
            }
        }
    }

    private func finishRecording(shouldEmitTranscript: Bool) {
        guard isRecording || recognitionRequest != nil || speechAnalyzerSession != nil else { return }

        if #available(iOS 26.0, *),
           let analyzerSession = speechAnalyzerSession as? AssistantSpeechAnalyzerSession {
            analyzerSession.stop()
            speechAnalyzerSession = nil
        }

        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isRecording = false

        let transcript = bestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalHandler = onFinalTranscript
        clearTranscriptHandlers()

        if shouldEmitTranscript, !transcript.isEmpty {
            statusMessage = nil
            finalHandler?(transcript)
        } else if shouldEmitTranscript {
            statusMessage = "I did not hear enough to use."
        }
    }

    private func clearTranscriptHandlers() {
        onPartialTranscript = nil
        onFinalTranscript = nil
    }
}

@available(iOS 26.0, *)
@MainActor
private final class AssistantSpeechAnalyzerSession {
    private let audioEngine = AVAudioEngine()
    private let hints: [String]
    private let onPartialTranscript: (String) -> Void
    private let onFinalTranscript: (String) -> Void
    private let onFailure: (String) -> Void

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analysisTask: Task<Void, Never>?
    private var resultsTask: Task<Void, Never>?
    private var reservedLocale: Locale?
    private var bestTranscript = ""

    init(
        hints: [String],
        onPartialTranscript: @escaping (String) -> Void,
        onFinalTranscript: @escaping (String) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        self.hints = hints
        self.onPartialTranscript = onPartialTranscript
        self.onFinalTranscript = onFinalTranscript
        self.onFailure = onFailure
    }

    func start() async -> Bool {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: AppLanguage.speechLocale) else {
            return false
        }

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            return false
        }

        let inputNode = audioEngine.inputNode
        let audioFormat = inputNode.outputFormat(forBus: 0)
        guard audioFormat.sampleRate > 0, audioFormat.channelCount > 0 else {
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }

        let transcriber = SpeechTranscriber(
            locale: locale,
            preset: .progressiveTranscription
        )
        do {
            try await prepareAssets(for: transcriber, locale: locale)
        } catch {
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }

        let context = AnalysisContext()
        context.contextualStrings[.general] = hints

        guard let analyzerFormat = await compatibleAnalyzerFormat(
            for: transcriber,
            sourceFormat: audioFormat
        ) else {
            releaseReservedLocale()
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }
        guard let audioConverter = AVAudioConverter(from: audioFormat, to: analyzerFormat) else {
            releaseReservedLocale()
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }

        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .whileInUse)
        )

        do {
            try await analyzer.setContext(context)
            try await analyzer.prepareToAnalyze(in: analyzerFormat)
        } catch {
            releaseReservedLocale()
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }

        var streamContinuation: AsyncStream<AnalyzerInput>.Continuation?
        let inputStream = AsyncStream<AnalyzerInput> { continuation in
            inputContinuation = continuation
            streamContinuation = continuation
        }
        guard let streamContinuation else {
            releaseReservedLocale()
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: audioFormat) { buffer, _ in
            guard let convertedBuffer = Self.convert(buffer, with: audioConverter, to: analyzerFormat) else {
                return
            }
            streamContinuation.yield(AnalyzerInput(buffer: convertedBuffer))
        }

        do {
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            inputContinuation?.finish()
            inputContinuation = nil
            releaseReservedLocale()
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }

        self.analyzer = analyzer
        self.transcriber = transcriber

        resultsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                for try await result in transcriber.results {
                    let transcript = String(result.text.characters)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !transcript.isEmpty else { continue }
                    self.bestTranscript = transcript
                    self.onPartialTranscript(transcript)
                }
            } catch {
                self.onFailure("Speech analysis stopped.")
            }
        }

        analysisTask = Task { [weak analyzer] in
            do {
                try await analyzer?.start(inputSequence: inputStream)
            } catch {
                await MainActor.run {
                    self.onFailure("Speech analysis stopped.")
                }
            }
        }

        return true
    }

    private func prepareAssets(for transcriber: SpeechTranscriber, locale: Locale) async throws {
        try await AssetInventory.reserve(locale: locale)
        reservedLocale = locale

        let modules: [any SpeechModule] = [transcriber]
        let status = await AssetInventory.status(forModules: modules)
        guard status != .unsupported else {
            throw SpeechAnalyzerSessionError.unsupportedAssets
        }
        if status < .installed {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
                try await request.downloadAndInstall()
            }
        }
    }

    private func compatibleAnalyzerFormat(
        for transcriber: SpeechTranscriber,
        sourceFormat: AVAudioFormat
    ) async -> AVAudioFormat? {
        let compatibleFormats = await transcriber.availableCompatibleAudioFormats
        if let format = compatibleFormats.first(where: { Self.isAnalyzerInputFormat($0) }) {
            return format
        }

        guard let compatibleFormat = compatibleFormats.first else { return nil }
        return AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: compatibleFormat.sampleRate,
            channels: min(sourceFormat.channelCount, compatibleFormat.channelCount),
            interleaved: false
        )
    }

    nonisolated private static func isAnalyzerInputFormat(_ format: AVAudioFormat) -> Bool {
        format.commonFormat == .pcmFormatInt16 && !format.isInterleaved
    }

    nonisolated private static func convert(
        _ buffer: AVAudioPCMBuffer,
        with converter: AVAudioConverter,
        to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        guard let convertedBuffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 1
        ) else {
            return nil
        }

        var didProvideInput = false
        var conversionError: NSError?
        let status = converter.convert(to: convertedBuffer, error: &conversionError) { _, outStatus in
            if didProvideInput {
                outStatus.pointee = .noDataNow
                return nil
            }

            didProvideInput = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard conversionError == nil, status != .error, convertedBuffer.frameLength > 0 else {
            return nil
        }

        return convertedBuffer
    }

    func stop() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        inputContinuation?.finish()
        inputContinuation = nil
        analysisTask?.cancel()
        analysisTask = nil
        resultsTask?.cancel()
        resultsTask = nil
        releaseReservedLocale()
        Task { [analyzer] in
            await analyzer?.cancelAndFinishNow()
        }
    }

    private func releaseReservedLocale() {
        guard let reservedLocale else { return }
        self.reservedLocale = nil
        Task {
            await AssetInventory.release(reservedLocale: reservedLocale)
        }
    }
}

private enum SpeechAnalyzerSessionError: Error {
    case unsupportedAssets
}

struct AppleHealthSettingsView: View {
    var body: some View {
        ScrollView {
            AppleHealthSettingsCard()
                .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AppleHealthSettingsCard: View {
    @EnvironmentObject var healthAuthorizationStore: HealthAuthorizationStore
    @EnvironmentObject var healthImportStore: HealthImportStore
    @EnvironmentObject var measurementPreferences: MeasurementPreferences

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.analyticsManager) private var analytics
    @State private var checkedUnknownAccess = false

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.section) {
            Text(String(localized: "health.settings.summary", defaultValue: "Import workouts and save activities to Apple Health."))
                .outboundTextStyle(.body)
            if healthAuthorizationStore.snapshot.workoutShareState == .authorized {
                Text(String(localized: "health.settings.saving_on", defaultValue: "Saving workouts: On")).outboundTextStyle(.supporting)
            } else if healthAuthorizationStore.snapshot.workoutShareState == .denied {
                Text(String(localized: "health.settings.saving_off", defaultValue: "Saving workouts: Off")).outboundTextStyle(.supporting)
            }
            if healthAuthorizationStore.isRefreshing || healthAuthorizationStore.isRequestingAccess {
                ProgressView()
            }
            if !healthAuthorizationStore.snapshot.isHealthDataAvailable {
                Text(String(localized: "health.settings.unavailable", defaultValue: "Apple Health isn’t available on this device."))
                    .foregroundStyle(.secondary)
            } else if healthAuthorizationStore.snapshot.requestState == .notRequested {
                Button {
                    Task {
                        await track("authorization_requested")
                        await healthAuthorizationStore.requestAuthorization()
                        await healthImportStore.refreshRecentWorkouts()
                    }
                } label: {
                    Text(String(localized: "Connect Apple Health")).outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.primary))
                .accessibilityIdentifier("health.connect")
                .disabled(healthAuthorizationStore.isRequestingAccess)
            } else {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    Text(String(localized: "health.settings.manage", defaultValue: "Change access in Health"))
                        .outboundTextStyle(.sectionHeading)
                    Text(String(localized: "health.settings.steps", defaultValue: "Open Health → Summary → your profile picture → Apps under Privacy → Plainstride."))
                        .outboundTextStyle(.supporting)
                    Text(String(localized: "health.settings.privacy", defaultValue: "Apple keeps read permissions private."))
                        .outboundTextStyle(.caption).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("health.access.instructions")
                if healthAuthorizationStore.snapshot.requestState == .unknown {
                    Button {
                        Task {
                            await track("access_checked")
                            await refresh()
                            checkedUnknownAccess = healthAuthorizationStore.snapshot.requestState == .unknown
                        }
                    } label: {
                        Text(String(localized: "health.settings.check", defaultValue: "Check access again")).outboundTapTarget()
                    }
                    .buttonStyle(OutboundButtonStyle(.primary))
                    .disabled(healthAuthorizationStore.isRefreshing || healthAuthorizationStore.isRequestingAccess)
                    if checkedUnknownAccess {
                        Text(String(localized: "health.settings.check_unknown", defaultValue: "Access couldn’t be checked. Use the steps above to review it in Health."))
                            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    }
                }
            }
            if let message = healthAuthorizationStore.lastErrorMessage {
                Text(message).outboundTextStyle(.supporting).foregroundStyle(.secondary)
            }
            recentHealthWorkouts
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    private func refresh() async {
        await healthAuthorizationStore.refresh()
        if healthAuthorizationStore.snapshot.requestState == .reviewed {
            await healthImportStore.refreshRecentWorkouts()
        }
    }

    private func track(_ result: String) async {
        await analytics?.track(.init(.featureExposed, properties: [.feature: .string("health_access_settings"), .result: .string(result)]))
    }

    @ViewBuilder
    private var recentHealthWorkouts: some View {
        if healthImportStore.isLoading {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading recent workouts...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let lastErrorMessage = healthImportStore.lastErrorMessage {
            Text(lastErrorMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if !healthImportStore.recentWorkouts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent Health Workouts")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(healthImportStore.recentWorkouts) { workout in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(workout.activityName)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(workout.startedAt.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(workout.summaryLine(unitSystem: measurementPreferences.unitSystem))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(workout.sourceName)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}
