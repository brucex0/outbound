import SwiftUI
import UIKit

nonisolated struct SocialEventSchedule {
    let upcoming: [ActivityEventDTO]
    let past: [ActivityEventDTO]

    init(state: TogetherResponseDTO, now: Date) {
        var past = state.pastEvents
        var seenIDs = Set(past.map(\.id))
        var upcoming: [ActivityEventDTO] = []
        for var event in state.upcomingRuns where seenIDs.insert(event.id).inserted {
            if let end = Self.scheduledEnd(of: event), end <= now {
                // Only project the end of the participation window. The server
                // still owns final outcomes, cancellation and recurrence.
                event.status = "reconciling"
                event.canParticipate = false
                event.currentUserCanCancel = false
                past.append(event)
            } else {
                upcoming.append(event)
            }
        }
        self.upcoming = upcoming
        self.past = past.count == state.pastEvents.count
            ? past : past.sorted { $0.startsAt > $1.startsAt }
    }

    static func scheduledEnd(of event: ActivityEventDTO) -> Date? {
        guard event.kind != "adhoc",
              event.status == nil || event.status == "scheduled" || event.status == "active"
        else { return nil }
        return event.endsAt
    }
}

struct SocialEventClock: ViewModifier {
    let events: [ActivityEventDTO]
    var isVisible = true
    @Binding var now: Date
    @Environment(\.scenePhase) private var scenePhase
    @State private var clockRevision = 0

    private struct Schedule: Equatable {
        let isActive: Bool
        let endDates: [Date]
        let clockRevision: Int
    }

    func body(content: Content) -> some View {
        let schedule = Schedule(isActive: isVisible && scenePhase == .active,
            endDates: events.compactMap(SocialEventSchedule.scheduledEnd).sorted(),
            clockRevision: clockRevision)
        content
            .task(id: schedule) {
                guard schedule.isActive else { return }
                now = Date()
                for end in schedule.endDates {
                    while end > now {
                        do {
                            try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                            try Task.checkCancellation()
                        } catch {
                            return
                        }
                        now = Date()
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                if schedule.isActive { clockRevision &+= 1 }
            }
    }
}
