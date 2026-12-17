import Combine
import Foundation
import UserNotifications

struct DogOutingSettings: Codable {
    var dogs: [DogIdentity] = []
    var pendingProfileChanges: [PendingDogProfileChange] = []
    var profileRevision = UUID()
    var reminder: DogOutingReminder?
    var photos: [UUID: DogPhotoReference]?
    var hasCreatedDog: Bool?
    var hasShownReplacementSetup: Bool?

    var hasDogHistory: Bool {
        hasCreatedDog == true || !dogs.isEmpty || !pendingProfileChanges.isEmpty
    }

    mutating func setPhoto(_ reference: DogPhotoReference?, for dogID: UUID) {
        var updated = photos ?? [:]
        updated[dogID] = reference
        photos = updated.isEmpty ? nil : updated
    }

    var primaryDog: DogIdentity? { dogs.first }

    var needsReplacementSetup: Bool {
        primaryDog == nil && hasDogHistory && hasShownReplacementSetup != true
    }

    static func load(owner: String = ActivityAccountBoundary.current.owner) -> Self {
        guard let data = UserDefaults.standard.data(forKey: key(owner)) else { return .init() }
        do {
            return try JSONDecoder().decode(Self.self, from: data)
        } catch {
            ActivityDiagnosticLog.error(.persistence, "operation=load_dog_settings error=\(ActivityDiagnosticLog.errorCategory(error))")
            return .init()
        }
    }

    func persist(owner: String) throws {
        let data = try JSONEncoder().encode(self)
        UserDefaults.standard.set(data, forKey: Self.key(owner))
    }

    /// Replacement is available even when With dog is already selected.
    static func shouldPresentCompanionSetup(account: ActivityAccountContext, companionIsSelected: Bool) -> Bool {
        guard account == ActivityAccountBoundary.current else { return false }
        let owner = account.owner
        let settings = load(owner: owner)
        if settings.primaryDog == nil, settings.hasDogHistory {
            return settings.needsReplacementSetup
        }
        guard !companionIsSelected else { return false }
        guard !UserDefaults.standard.bool(forKey: firstUseKey(owner)) else { return false }
        if settings.primaryDog != nil || settings.reminder != nil {
            resolveFirstUse(owner: owner)
            return false
        }
        return true
    }

    static func recordCompanionSetupAppearance(account: ActivityAccountContext) {
        guard account == ActivityAccountBoundary.current else { return }
        let owner = account.owner
        resolveFirstUse(owner: owner)
        var settings = load(owner: owner)
        guard settings.needsReplacementSetup else { return }
        settings.hasShownReplacementSetup = true
        do {
            try settings.persist(owner: owner)
        } catch {
            ActivityDiagnosticLog.error(.persistence, "operation=record_replacement_dog_setup error=\(ActivityDiagnosticLog.errorCategory(error))")
        }
    }

    private static func resolveFirstUse(owner: String) {
        UserDefaults.standard.set(true, forKey: firstUseKey(owner))
    }

    private static func firstUseKey(_ owner: String) -> String { "dog_outing.first_use_resolved.v1.\(owner)" }
    private static func key(_ owner: String) -> String { "dog_outing.settings.v1.\(owner)" }
}

enum DogOutingSport: String, CaseIterable, Codable, Hashable {
    case walk, run

    var sport: SportType { self == .walk ? .walk : .run }
    var activityType: ActivityType { self == .walk ? .walking : .running }
}

struct DogOutingReminder: Codable, Equatable {
    var id = UUID()
    var sport: DogOutingSport = .walk
    var weekdays: Set<Int> = [2]
    var hour = 18
    var minute = 0

    var isValid: Bool {
        !weekdays.isEmpty && weekdays.allSatisfy { (1...7).contains($0) }
            && (0...23).contains(hour) && (0...59).contains(minute)
    }

    func matchesSchedule(_ other: Self) -> Bool {
        sport == other.sport && weekdays == other.weekdays && hour == other.hour && minute == other.minute
    }
}

enum DogOutings {
    struct ReminderHistoryEntry: Equatable {
        let id: UUID
        let startedAt: Date
        let activityType: ActivityType

        init(activity: SavedActivity) {
            id = activity.id
            startedAt = activity.startedAt
            activityType = activity.activityType
        }
    }

    static func isRecordedOuting(_ activity: SavedActivity) -> Bool {
        activity.companionType == .dog && activity.source.kind == .outbound
            && DogOutingSport.allCases.contains { $0.activityType == activity.activityType }
    }

    static func weeklyCount(in activities: [SavedActivity], including activity: SavedActivity, now: Date = Date(),
                            calendar: Calendar = PlanningCalendarContext.accountCalendar()) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        let companionIDs = Set(activity.dogs.map(\.id))
        var localIDs: Set<UUID> = []
        var sessionIDs: Set<UUID> = []
        var serverIDs: Set<String> = []
        var count = 0
        for row in activities + [activity] where isRecordedOuting(row) {
            guard row.startedAt >= week.start, row.startedAt < week.end, row.endedAt <= now,
                  companionIDs.isSubset(of: Set(row.dogs.map(\.id))) else { continue }
            let newLocalID = localIDs.insert(row.id).inserted
            let newSessionID = row.recordingSession.map { sessionIDs.insert($0.sessionUUID).inserted } ?? true
            let newServerID = (row.sync?.serverActivityId).map { serverIDs.insert($0).inserted } ?? true
            if newLocalID && newSessionID && newServerID { count += 1 }
        }
        return count
    }

    static func hasMatchingOuting(_ sport: DogOutingSport, on date: Date, in activities: [SavedActivity],
                                  calendar: Calendar) -> Bool {
        activities.contains {
            isRecordedOuting($0) && $0.activityType == sport.activityType && calendar.isDate($0.startedAt, inSameDayAs: date)
        }
    }

    static func upcomingReminderDates(for reminder: DogOutingReminder, activities: [SavedActivity],
                                      now: Date, calendar: Calendar) -> [Date] {
        let today = calendar.startOfDay(for: now)
        // Leave room for the independent workout reminders in iOS's pending notification limit.
        return (0..<28).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  reminder.weekdays.contains(calendar.component(.weekday, from: day)),
                  let time = calendar.date(bySettingHour: reminder.hour, minute: reminder.minute, second: 0, of: day),
                  calendar.isDate(time, inSameDayAs: day), time > now,
                  !hasMatchingOuting(reminder.sport, on: day, in: activities, calendar: calendar) else { return nil }
            return time
        }
    }

    static func suggestion(in activities: [SavedActivity], now: Date = Date(),
                           calendar: Calendar = PlanningCalendarContext.accountCalendar()) -> DogOutingReminder? {
        struct Slot: Hashable {
            let sport: DogOutingSport
            let weekday: Int
            let hour: Int
        }
        guard let cutoff = calendar.date(byAdding: .day, value: -56, to: now) else { return nil }
        var datesBySlot: [Slot: Set<Date>] = [:]
        for row in activities where isRecordedOuting(row) && row.startedAt >= cutoff && row.endedAt <= now {
            guard let sport = DogOutingSport.allCases.first(where: { $0.activityType == row.activityType }) else { continue }
            let date = row.startedAt
            let slot = Slot(sport: sport, weekday: calendar.component(.weekday, from: date), hour: calendar.component(.hour, from: date))
            datesBySlot[slot, default: []].insert(calendar.startOfDay(for: date))
        }
        let supported = datesBySlot.filter { $0.value.count >= 3 }.sorted {
            if $0.value.count != $1.value.count { return $0.value.count > $1.value.count }
            return ($0.key.weekday, $0.key.hour, $0.key.sport.rawValue) < ($1.key.weekday, $1.key.hour, $1.key.sport.rawValue)
        }
        guard let slot = supported.first?.key else { return nil }
        return DogOutingReminder(sport: slot.sport, weekdays: [slot.weekday], hour: slot.hour)
    }
}

@MainActor
final class DogOutingReminderScheduler: ObservableObject {
    struct Opening: Identifiable {
        let id: UUID
        let date: Date
    }

    static let shared = DogOutingReminderScheduler()
    static let notificationType = "local_dog_outing_reminder"
    private static let prefix = "plainstride.dog_outing."

    @Published private(set) var opening: Opening?
    private let center = UNUserNotificationCenter.current()
    private var refreshTask: Task<Void, Never>?

    func requestPermission() async throws -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return try await center.requestAuthorization(options: [.alert, .sound])
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    func receive(userInfo: [AnyHashable: Any]) {
        guard let rawID = userInfo["reminderID"] as? String, let id = UUID(uuidString: rawID),
              let timestamp = userInfo["fireDate"] as? TimeInterval else { return }
        opening = Opening(id: id, date: Date(timeIntervalSince1970: timestamp))
    }

    func consumeOpening(activities: [SavedActivity], now: Date = Date()) -> DogOutingSport? {
        guard let opening else { return nil }
        self.opening = nil
        let calendar = Calendar.current
        guard AuthStore.currentUserId != nil, let reminder = DogOutingSettings.load().reminder,
              reminder.id == opening.id, calendar.isDate(opening.date, inSameDayAs: now),
              !DogOutings.hasMatchingOuting(reminder.sport, on: opening.date, in: activities, calendar: calendar) else { return nil }
        return reminder.sport
    }

    @discardableResult
    func reschedule(activities: [SavedActivity], allowScheduling: Bool) -> Task<Void, Never> {
        let context = ActivityAccountBoundary.current
        let previous = refreshTask
        previous?.cancel()
        let task = Task {
            await previous?.value
            guard !Task.isCancelled, context == ActivityAccountBoundary.current else { return }
            await reconcile(activities: activities, context: context, allowScheduling: allowScheduling)
        }
        refreshTask = task
        return task
    }

    private func reconcile(activities: [SavedActivity], context: ActivityAccountContext, allowScheduling: Bool) async {
        let settings = await center.notificationSettings()
        let existing = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        guard !Task.isCancelled, context == ActivityAccountBoundary.current else { return }
        let configuration = DogOutingSettings.load(owner: context.owner)
        let activePrefix = AuthStore.currentUserId == nil
            ? nil : configuration.reminder.map { Self.requestPrefix(for: $0.id) }
        func belongsToCurrentReminder(_ identifier: String) -> Bool {
            activePrefix.map(identifier.hasPrefix) ?? false
        }
        let obsoleteDelivered = delivered.map(\.request.identifier).filter { identifier in
            identifier.hasPrefix(Self.prefix) && !belongsToCurrentReminder(identifier)
        }
        if !obsoleteDelivered.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: obsoleteDelivered)
        }
        let authorized = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        let desired: [UNNotificationRequest]
        if allowScheduling, authorized, AuthStore.currentUserId != nil, let reminder = configuration.reminder, reminder.isValid {
            desired = requests(for: reminder, dogName: configuration.primaryDog?.name, activities: activities)
        } else {
            desired = []
        }
        let existingIDs = Set(existing.map(\.identifier).filter { $0.hasPrefix(Self.prefix) })
        // Preserve the current reminder while its activity history is loading.
        let retainedIDs = allowScheduling ? Set(desired.map(\.identifier)) : existingIDs.filter(belongsToCurrentReminder)
        let obsoletePending = existingIDs.subtracting(retainedIDs)
        if !obsoletePending.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: Array(obsoletePending))
        }
        for request in desired where !existingIDs.contains(request.identifier) {
            guard !Task.isCancelled, context == ActivityAccountBoundary.current else { return }
            do {
                try await center.add(request)
            } catch {
                ActivityDiagnosticLog.error(.sync, "operation=schedule_dog_outing error=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }

    private static func requestPrefix(for reminderID: UUID) -> String { prefix + reminderID.uuidString + "." }

    private func requests(for reminder: DogOutingReminder, dogName: String?, activities: [SavedActivity],
                          now: Date = Date(), calendar: Calendar = .current) -> [UNNotificationRequest] {
        DogOutings.upcomingReminderDates(for: reminder, activities: activities, now: now, calendar: calendar).map { time in
            let content = UNMutableNotificationContent()
            content.title = String(localized: "dog_outing.reminder.title", defaultValue: "Dog outing reminder")
            if let dogName {
                content.body = reminder.sport == .walk
                    ? String(localized: "dog_outing.reminder.named_walk", defaultValue: "Ready for a walk with \(dogName)?")
                    : String(localized: "dog_outing.reminder.named_run", defaultValue: "Ready for a run with \(dogName)?")
            } else {
                content.body = reminder.sport == .walk
                    ? String(localized: "dog_outing.reminder.walk", defaultValue: "Ready for a dog walk?")
                    : String(localized: "dog_outing.reminder.run", defaultValue: "Ready for a dog run?")
            }
            content.sound = .default
            content.userInfo = ["type": Self.notificationType, "reminderID": reminder.id.uuidString,
                                "fireDate": time.timeIntervalSince1970]
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time), repeats: false
            )
            let identifier = Self.requestPrefix(for: reminder.id) + String(Int(time.timeIntervalSince1970))
            return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        }
    }
}
