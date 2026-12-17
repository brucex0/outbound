import PhotosUI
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
    @State private var alert: SettingsAlert?
    @State private var firstDogSummary: FirstDogSummary?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var savedPreview: SavedPreview?
    @State private var photoError: UUID?
    @FocusState private var isNameFocused: Bool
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

    private enum SettingsAlert: Hashable, Identifiable {
        case notifications, persistence
        case deleteDog(UUID)
        var id: Self { self }

        var message: String {
            switch self {
            case .notifications:
                String(localized: "dog_outing.reminder.permission", defaultValue: "Allow Plainstride notifications in Settings to turn on dog outing reminders.")
            case .persistence:
                String(localized: "dog_outing.settings.save_error", defaultValue: "Dog settings couldn’t be saved. Try again.")
            case .deleteDog:
                String(localized: "dog_outing.delete.title", defaultValue: "Delete dog?")
            }
        }
    }

    private var deleteDogLabel: String {
        String(localized: "dog_outing.delete.action", defaultValue: "Delete dog")
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: OutboundSpacing.compact) {
                    TextField(String(localized: "dog_outing.name", defaultValue: "Dog’s name"), text: $draft.name)
                        .textInputAutocapitalization(.words)
                        .focused($isNameFocused)
                        .disabled(isLoadingName)
                        .accessibilityIdentifier("activity.dog.name")
                    if isLoadingName {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(String(localized: "workout.reminder.debug.loading", defaultValue: "Loading…"))
                    }
                }
                photoFields
            } footer: {
                if draft.hasInvalidName {
                    Text(String(localized: "dog_outing.name.invalid", defaultValue: "Enter a name of up to 40 characters."))
                } else if draft.needsNameForPhoto {
                    Text(String(localized: "dog_outing.photo.name_required", defaultValue: "Enter your dog’s name to save the photo."))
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

            if let dogID = draft.dogID, !isLoadingName {
                Section {
                    Button(role: .destructive) {
                        confirmDeletion(of: dogID)
                    } label: {
                        HStack(spacing: OutboundSpacing.standard) {
                            Image(systemName: "trash")
                                .foregroundStyle(.red)
                                .accessibilityHidden(true)
                            Text(deleteDogLabel)
                                .foregroundStyle(Color.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .outboundTapTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("activity.dog.delete")
                }
            }
        }
        .disabled(isSaving || firstDogSummary != nil)
        .scrollDismissesKeyboard(.interactively)
        .outboundDismissKeyboardOnOutsideTap { isNameFocused = false }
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
                .disabled(isSaving || isLoadingName || selectedPhoto != nil || firstDogSummary != nil || !draft.isValid)
                .accessibilityIdentifier("activity.dog.settings.save")
            }
        }
        .alert(item: $alert) { alert in
            if case .deleteDog(let dogID) = alert {
                Alert(
                    title: Text(alert.message),
                    message: Text(String(localized: "dog_outing.delete.message",
                                         defaultValue: "This removes your dog’s profile and photo and stops the dog outing reminder. Past outings keep your dog’s name.")),
                    primaryButton: .destructive(Text(deleteDogLabel)) { Task { await save(deleting: dogID) } },
                    secondaryButton: .cancel(Text(String(localized: "common.cancel", defaultValue: "Cancel")))
                )
            } else {
                Alert(title: Text(alert.message))
            }
        }
        .fullScreenCover(item: $firstDogSummary, onDismiss: {
            if account == ActivityAccountBoundary.current { dismiss() }
        }) { summary in
            if account == ActivityAccountBoundary.current {
                FirstDogSummaryDialog(summary: summary)
            }
        }
        .interactiveDismissDisabled(isSaving || firstDogSummary != nil)
        .overlay(alignment: .bottom) {
            if photoError != nil {
                Label(String(localized: "dog_outing.photo.import_error", defaultValue: "Couldn’t open the photo. Try another one."),
                      systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(OutboundSpacing.standard)
                    .background(.regularMaterial, in: .rect(cornerRadius: OutboundRadius.control))
                    .padding(OutboundSpacing.standard)
                    .allowsHitTesting(false)
            }
        }
        .task(id: photoError) {
            guard photoError != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) }
            catch { return }
            photoError = nil
        }
        .task(id: selectedPhoto) { await importSelectedPhoto() }
        .task(id: savedPhoto) {
            guard let savedPhoto else {
                savedPreview = nil
                return
            }
            guard let data = await dogProfiles.photoData(for: savedPhoto.dogID, reference: savedPhoto.reference, account: account),
                  !Task.isCancelled, savedPhoto == self.savedPhoto else { return }
            savedPreview = .init(photo: savedPhoto, image: UIImage(data: data))
        }
        .onAppear {
            if entry != .settings, account == ActivityAccountBoundary.current {
                DogOutingSettings.resolveFirstUse(owner: account.owner)
            }
        }
        .onChange(of: dogProfiles.primaryDog) { _, dog in applyRefreshedDog(dog) }
        .onChange(of: ActivityAccountBoundary.current) { _, current in
            if account != current { firstDogSummary = nil }
        }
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

    private struct SavedPhoto: Hashable {
        let dogID: UUID
        let reference: DogPhotoReference
    }

    private struct SavedPreview {
        let photo: SavedPhoto
        let image: UIImage?
    }

    private var savedPhoto: SavedPhoto? {
        guard let id = draft.dogID, let reference = dogProfiles.photoReference(for: id, account: account) else { return nil }
        return .init(dogID: id, reference: reference)
    }

    private var photoFields: some View {
        let image: UIImage?
        let hasPhoto: Bool
        switch draft.photoEdit {
        case .keep:
            image = savedPreview?.photo == savedPhoto ? savedPreview?.image : nil
            hasPhoto = savedPhoto != nil
        case .replace:
            image = draft.selectedPreview
            hasPhoto = true
        case .remove:
            image = nil
            hasPhoto = false
        }
        return Group {
            PhotosPicker(selection: $selectedPhoto, matching: .images, preferredItemEncoding: .current) {
                HStack(spacing: OutboundSpacing.compact) {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 44)
                            .clipShape(.rect(cornerRadius: OutboundRadius.control))
                            .accessibilityHidden(true)
                    }
                    Text(hasPhoto
                         ? String(localized: "dog_outing.photo.change", defaultValue: "Change photo")
                         : String(localized: "dog_outing.photo.add", defaultValue: "Add photo"))
                        .foregroundStyle(Color.primary)
                    Spacer()
                    if selectedPhoto != nil {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(String(localized: "workout.reminder.debug.loading", defaultValue: "Loading…"))
                    }
                }
                .outboundTapTarget()
            }
            .buttonStyle(.plain)
            .disabled(isLoadingName || selectedPhoto != nil)
            .accessibilityIdentifier("activity.dog.photo.picker")
            if hasPhoto {
                Button(role: .destructive) {
                    draft.photoEdit = savedPhoto == nil ? .keep : .remove
                    draft.selectedPreview = nil
                } label: {
                    Text(String(localized: "dog_outing.photo.remove", defaultValue: "Remove photo"))
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .outboundTapTarget()
                }
                .buttonStyle(.plain)
                .disabled(selectedPhoto != nil)
                .accessibilityIdentifier("activity.dog.photo.remove")
            }
        }
    }

    private func importSelectedPhoto() async {
        guard let selection = selectedPhoto else { return }
        defer { if !Task.isCancelled, selectedPhoto == selection { selectedPhoto = nil } }
        do {
            guard let file = try await selection.loadTransferable(type: PickedPhotoFile.self) else {
                throw DogPhotoBytes.InvalidPhoto.decode
            }
            let jpeg = try await DogPhotoFiles.shared.importPickedFile(file.url)
            guard !Task.isCancelled, account == ActivityAccountBoundary.current, selectedPhoto == selection else { return }
            guard let preview = UIImage(data: jpeg) else { throw DogPhotoBytes.InvalidPhoto.decode }
            draft.photoEdit = .replace(jpeg)
            draft.selectedPreview = preview
            photoError = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, selectedPhoto == selection else { return }
            ActivityDiagnosticLog.error(.persistence, "operation=import_dog_photo error=\(ActivityDiagnosticLog.errorCategory(error))")
            photoError = UUID()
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
        guard account == ActivityAccountBoundary.current, !draft.hasNameEdit,
              draft.photoEdit.analyticsSelection == nil || draft.dogID == dog?.id else { return }
        draft.applySyncedDog(dog)
    }

    private func confirmDeletion(of dogID: UUID) {
        isNameFocused = false
        alert = .deleteDog(dogID)
    }

    private func save(deleting dogIDToDelete: UUID? = nil) async {
        let isDeleting = dogIDToDelete != nil
        guard !isSaving, firstDogSummary == nil, !isLoadingName,
              isDeleting || (selectedPhoto == nil && draft.isValid),
              account == ActivityAccountBoundary.current else { return }
        let dogID = dogIDToDelete ?? draft.dogID
        let name = isDeleting ? nil : ActivityCompanionType.validDogName(draft.name)
        if !isDeleting, let dogID, name == nil {
            confirmDeletion(of: dogID)
            return
        }
        isNameFocused = false
        isSaving = true
        defer { isSaving = false }
        let photoEdit: DogPhotoEdit = isDeleting ? .keep : draft.photoEdit
        let selectedPreview = draft.selectedPreview
        var reminder = isDeleting ? nil : draft.configuredReminder
        let original = DogOutingSettings.load(owner: account.owner)
        let oldName = original.dogs.first { $0.id == dogID }?.name
        let nameChanged = isDeleting || (draft.hasNameEdit && name != oldName)
        let sameSchedule = original.reminder.map { previous in
            reminder.map(previous.matchesSchedule) ?? false
        } ?? (reminder == nil)
        do {
            if !sameSchedule, reminder != nil,
               try await DogOutingReminderScheduler.shared.requestPermission() == false {
                guard account == ActivityAccountBoundary.current else { return }
                alert = .notifications
                await analytics?.track(.init(.featureExposed, properties: [
                    .feature: .string("dog_outing_reminder_permission"), .result: .string("denied")
                ]))
                return
            }
            guard account == ActivityAccountBoundary.current else { return }
            if sameSchedule && !nameChanged { reminder = original.reminder }
            else { reminder?.id = UUID() }
            let firstDog = try await dogProfiles.save(nameChange: nameChanged ? .set(name) : .keep,
                                                       photoEdit: photoEdit, dogID: dogID,
                                                       reminder: reminder, account: account)
            guard account == ActivityAccountBoundary.current else { return }
            if let firstDog {
                let photo: UIImage? = if case .replace = photoEdit { selectedPreview } else { nil }
                firstDogSummary = .init(dog: firstDog, photo: photo)
            }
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
            if let photoChange = photoEdit.analyticsSelection {
                await analytics?.track(.init(.preferenceChanged, properties: [
                    .changeType: .string("dog_outing_photo"), .selectionType: .string(photoChange)
                ]))
            }
            if firstDog != nil {
                await analytics?.track(.init(.featureExposed, properties: [
                    .feature: .string("dog_outing_first_dog_info"), .result: .string("shown")
                ]))
            } else if account == ActivityAccountBoundary.current {
                dismiss()
            }
        } catch is CancellationError {
            return
        } catch {
            guard account == ActivityAccountBoundary.current else { return }
            let operation = isDeleting ? "delete_dog_profile" : "save_dog_settings"
            ActivityDiagnosticLog.error(.persistence, "operation=\(operation) error=\(ActivityDiagnosticLog.errorCategory(error))")
            alert = .persistence
        }
    }
}

private struct FirstDogSummary: Identifiable {
    let dog: DogIdentity
    let photo: UIImage?
    var id: UUID { dog.id }
}

private struct FirstDogSummaryDialog: View {
    @Environment(\.dismiss) private var dismiss
    @AccessibilityFocusState private var isNameFocused: Bool
    let summary: FirstDogSummary

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            ViewThatFits(in: .vertical) {
                VStack(spacing: OutboundSpacing.section) {
                    details
                    dismissButton
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: OutboundSpacing.section) {
                    ScrollView { details }
                        .scrollBounceBehavior(.basedOnSize)
                    dismissButton
                }
            }
            .padding(OutboundSpacing.screen)
            .frame(maxWidth: 360)
            .background(OutboundPalette.surface, in: .rect(cornerRadius: OutboundRadius.card))
            .padding(OutboundSpacing.screen)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("activity.dog.first_summary")
            .accessibilityAction(.escape) { dismiss() }
        }
        .presentationBackground(.clear)
        .interactiveDismissDisabled()
    }

    private var details: some View {
        VStack(spacing: OutboundSpacing.standard) {
            Text(verbatim: summary.dog.name)
                .outboundTextStyle(.title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isNameFocused)
                .onAppear { isNameFocused = true }

            if let photo = summary.photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 88, height: 88)
                    .clipShape(.rect(cornerRadius: OutboundRadius.control))
                    .accessibilityLabel(String(localized: "dog_outing.first_dog.photo", defaultValue: "Dog profile photo"))
                    .accessibilityIdentifier("activity.dog.first_summary.photo")
            }

            Text(String(localized: "dog_outing.first_dog.settings_hint",
                        defaultValue: "Update your dog’s profile in Me → Settings → Dog settings."))
                .outboundTextStyle(.supporting)
        }
        .foregroundStyle(OutboundPalette.primaryText)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var dismissButton: some View {
        OutboundPrimaryButton(title: String(localized: "common.ok", defaultValue: "OK"), expands: false) {
            dismiss()
        }
    }
}

private struct DogOutingSettingsDraft {
    var name: String
    private var originalName: String
    private(set) var dogID: UUID?
    var photoEdit = DogPhotoEdit.keep
    var selectedPreview: UIImage?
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
        !hasInvalidName && !needsNameForPhoto && (!hasReminder || reminder.isValid)
    }

    var hasNameEdit: Bool { name != originalName }

    var needsNameForPhoto: Bool {
        guard case .replace = photoEdit else { return false }
        return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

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
