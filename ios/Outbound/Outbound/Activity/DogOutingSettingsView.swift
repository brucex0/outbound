import SwiftUI

struct DogOutingSettingsView: View {
    enum Entry {
        case settings, activityOptions, standaloneLaunch
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    @ObservedObject private var dogProfiles = DogProfileStore.shared
    @State private var draft: DogOutingSettingsDraft
    @State private var isLoadingName: Bool
    @State private var isSaving = false
    @State private var error: SaveError?
    private let account: ActivityAccountContext
    private let activityStore: ActivityStore
    private let calendar = PlanningCalendarContext.accountCalendar()
    private let suggestion: DogOutingReminder?
    private let entry: Entry

    init(activityStore: ActivityStore, entry: Entry = .settings) {
        let account = ActivityAccountBoundary.current
        self.account = account
        self.activityStore = activityStore
        self.entry = entry
        let loaded = DogOutingSettings.load(owner: account.owner)
        _draft = State(initialValue: DogOutingSettingsDraft(settings: loaded))
        _isLoadingName = State(initialValue: AuthStore.currentUserId != nil && loaded.primaryDog == nil)
        suggestion = loaded.reminder == nil && activityStore.activityAccountContext == account
            ? DogOutings.suggestion(in: activityStore.activities) : nil
    }

    private enum SaveError: String, Identifiable {
        case notifications, persistence
        var id: Self { self }

        var message: String {
            switch self {
            case .notifications:
                String(localized: "dog_outing.reminder.permission", defaultValue: "Allow Plainstride notifications in Settings to turn on dog outing reminders.")
            case .persistence:
                String(localized: "dog_outing.settings.save_error", defaultValue: "Dog settings couldn’t be saved. Try again.")
            }
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: OutboundSpacing.compact) {
                    TextField(String(localized: "dog_outing.name", defaultValue: "Dog’s name"), text: $draft.name)
                        .textInputAutocapitalization(.words)
                        .disabled(isLoadingName)
                        .accessibilityIdentifier("activity.dog.name")
                    if isLoadingName {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(String(localized: "workout.reminder.debug.loading", defaultValue: "Loading…"))
                    }
                }
            } footer: {
                if draft.hasInvalidName {
                    Text(String(localized: "dog_outing.name.invalid", defaultValue: "Enter a name of up to 40 characters."))
                } else {
                    Text(String(localized: "dog_outing.name.share_note", defaultValue: "Your dog’s name can appear on activities you share."))
                }
            }

            if AuthStore.currentUserId != nil {
                Section {
                    Toggle(String(localized: "dog_outing.reminder.title", defaultValue: "Dog outing reminder"), isOn: $draft.hasReminder)
                        .accessibilityIdentifier("activity.dog.reminder")
                    if draft.hasReminder {
                        reminderFields
                    } else if let suggestion {
                        Button {
                            draft.setReminder(suggestion)
                        } label: {
                            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                                Text(String(localized: "dog_outing.reminder.use_suggestion", defaultValue: "Use suggested time"))
                                Text(suggestionLabel(suggestion))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("activity.dog.reminder.suggestion")
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(String(localized: "dog_outing.settings", defaultValue: "Dog settings"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if entry == .standaloneLaunch {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() }
                        .disabled(isSaving)
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "common.save", defaultValue: "Save")) {
                    Task { await save() }
                }
                .disabled(isSaving || !draft.isValid)
                .accessibilityIdentifier("activity.dog.settings.save")
            }
        }
        .alert(item: $error) { error in Alert(title: Text(error.message)) }
        .interactiveDismissDisabled(isSaving)
        .onAppear {
            if entry != .settings, account == ActivityAccountBoundary.current {
                DogOutingSettings.resolveFirstUse(owner: account.owner)
            }
        }
        .onChange(of: dogProfiles.primaryDog) { _, dog in applyRefreshedDog(dog) }
        .task {
            await analytics?.track(.init(.featureExposed, properties: [
                .feature: .string("dog_outing_settings"),
                .result: .string(entry == .settings ? "settings" : "companion_first_use")
            ]))
            await dogProfiles.refresh()
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return }
            applyRefreshedDog(dogProfiles.primaryDog)
            isLoadingName = false
        }
    }

    private var reminderFields: some View {
        Group {
            Picker(String(localized: "dog_outing.reminder.activity", defaultValue: "Activity"), selection: $draft.reminder.sport) {
                ForEach(DogOutingSport.allCases, id: \.self) { sport in
                    Text(sport.sport.displayName).tag(sport)
                }
            }
            .accessibilityIdentifier("activity.dog.reminder.sport")
            DatePicker(String(localized: "dog_outing.reminder.time", defaultValue: "Time"),
                       selection: $draft.time, displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("activity.dog.reminder.time")
            DisclosureGroup {
                ForEach(0..<7) { offset in
                    let weekday = ((calendar.firstWeekday - 1 + offset) % 7) + 1
                    Toggle(calendar.standaloneWeekdaySymbols[weekday - 1], isOn: Binding {
                        draft.reminder.weekdays.contains(weekday)
                    } set: { isSelected in
                        if isSelected { draft.reminder.weekdays.insert(weekday) }
                        else { draft.reminder.weekdays.remove(weekday) }
                    })
                    .accessibilityIdentifier("activity.dog.reminder.weekday.\(weekday)")
                }
            } label: {
                let weekdays = (0..<7).map { ((calendar.firstWeekday - 1 + $0) % 7) + 1 }
                let selected = weekdays.filter { draft.reminder.weekdays.contains($0) }
                    .map { calendar.shortStandaloneWeekdaySymbols[$0 - 1] }
                LabeledContent(
                    String(localized: "dog_outing.reminder.days", defaultValue: "Days"),
                    value: selected.isEmpty
                        ? String(localized: "dog_outing.reminder.choose_day", defaultValue: "Choose a day")
                        : selected.formatted(.list(type: .and))
                )
            }
        }
    }

    private func suggestionLabel(_ reminder: DogOutingReminder) -> String {
        let weekday = reminder.weekdays.min() ?? calendar.firstWeekday
        let day = calendar.standaloneWeekdaySymbols[weekday - 1]
        let time = calendar.date(bySettingHour: reminder.hour, minute: reminder.minute, second: 0, of: Date()) ?? Date()
        return String(localized: "dog_outing.reminder.suggestion",
                      defaultValue: "\(reminder.sport.sport.displayName) · \(day) at \(time.formatted(date: .omitted, time: .shortened))")
    }

    private func applyRefreshedDog(_ dog: DogIdentity?) {
        guard account == ActivityAccountBoundary.current, !draft.hasNameEdit else { return }
        draft.applySyncedDog(dog)
    }

    private func save() async {
        guard !isSaving, draft.isValid, account == ActivityAccountBoundary.current else { return }
        isSaving = true
        defer { isSaving = false }
        let name = ActivityCompanionType.validDogName(draft.name)
        var reminder = draft.configuredReminder
        let original = DogOutingSettings.load(owner: account.owner)
        let oldName = original.dogs.first { $0.id == draft.dogID }?.name
        let nameChanged = draft.hasNameEdit && name != oldName
        let sameSchedule = original.reminder.map { previous in
            reminder.map(previous.matchesSchedule) ?? false
        } ?? (reminder == nil)
        do {
            if !sameSchedule, reminder != nil,
               try await DogOutingReminderScheduler.shared.requestPermission() == false {
                guard account == ActivityAccountBoundary.current else { return }
                error = .notifications
                await analytics?.track(.init(.featureExposed, properties: [
                    .feature: .string("dog_outing_reminder_permission"), .result: .string("denied")
                ]))
                return
            }
            guard account == ActivityAccountBoundary.current else { return }
            if sameSchedule && !nameChanged { reminder = original.reminder }
            else { reminder?.id = UUID() }
            try dogProfiles.save(nameChange: nameChanged ? .set(id: draft.dogID, name: name) : .keep,
                                            reminder: reminder, account: account)
            DogOutingReminderScheduler.shared.reschedule(activities: activityStore.activities,
                                                        allowScheduling: activityStore.activityAccountContext == account)
            Task {
                await DogProfileStore.shared.refresh(force: true)
                guard account == ActivityAccountBoundary.current else { return }
                DogOutingReminderScheduler.shared.reschedule(activities: activityStore.activities,
                                                            allowScheduling: activityStore.activityAccountContext == account)
            }
            if !sameSchedule {
                let change = reminder == nil ? "disabled" : (original.reminder == nil ? "enabled" : "edited")
                await analytics?.track(.init(.preferenceChanged, properties: [
                    .changeType: .string("dog_outing_reminder"), .selectionType: .string(change)
                ]))
            }
            if nameChanged {
                await analytics?.track(.init(.preferenceChanged, properties: [
                    .changeType: .string("dog_outing_name"), .selectionType: .string(name == nil ? "cleared" : "saved")
                ]))
            }
            dismiss()
        } catch {
            guard account == ActivityAccountBoundary.current else { return }
            ActivityDiagnosticLog.error(.persistence, "operation=save_dog_settings error=\(ActivityDiagnosticLog.errorCategory(error))")
            self.error = .persistence
        }
    }
}

private struct DogOutingSettingsDraft {
    var name: String
    private var originalName: String
    private(set) var dogID: UUID?
    var hasReminder: Bool
    var reminder: DogOutingReminder
    var time: Date

    init(settings: DogOutingSettings) {
        let name = settings.primaryDog?.name ?? ""
        self.name = name
        originalName = name
        dogID = settings.primaryDog?.id
        hasReminder = settings.reminder != nil
        reminder = settings.reminder ?? .init()
        time = Self.time(for: reminder)
    }

    var isValid: Bool {
        !hasInvalidName && (!hasReminder || reminder.isValid)
    }

    var hasNameEdit: Bool { name != originalName }

    mutating func applySyncedDog(_ dog: DogIdentity?) {
        name = dog?.name ?? ""
        originalName = name
        dogID = dog?.id
    }

    var hasInvalidName: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ActivityCompanionType.validDogName(name) == nil
    }

    mutating func setReminder(_ value: DogOutingReminder) {
        reminder = value
        time = Self.time(for: value)
        hasReminder = true
    }

    var configuredReminder: DogOutingReminder? {
        var reminder = reminder
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        reminder.hour = components.hour ?? reminder.hour
        reminder.minute = components.minute ?? reminder.minute
        return hasReminder ? reminder : nil
    }

    private static func time(for reminder: DogOutingReminder) -> Date {
        Calendar.current.date(bySettingHour: reminder.hour, minute: reminder.minute, second: 0, of: Date()) ?? Date()
    }
}
