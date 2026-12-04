import Foundation

/// Presentation-neutral recording identity accepted by the explicit completion command.
nonisolated struct WorkoutLinkCandidate: Identifiable, Equatable {
    let id: String
    let title: String
    let startedAt: Date
    let durationSecs: Int
    let distanceM: Double
}

nonisolated struct WorkoutLinkCandidateQuery {
    let scheduledDate: Date?
    let modality: String?
    let calendar: Calendar

    func includes(type: ActivityType, startedAt: Date, now: Date) -> Bool {
        guard let scheduledDate, startedAt <= now,
              startedAt > now.addingTimeInterval(-30 * 86400),
              calendar.isDate(startedAt, inSameDayAs: scheduledDate) else { return false }
        return Self.matches(type, modality: modality)
    }

    static func matches(_ type: ActivityType, modality: String?) -> Bool {
        switch modality {
        case "run": return type == .running
        case "walk": return type == .walking || type == .hiking
        case "bike": return type == .cycling
        default: return type.rawValue == modality
        }
    }
}
