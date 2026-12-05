import Foundation

/// Similarity is a review hint only. Exact identities remain ActivityStore's responsibility.
enum HealthWorkoutDuplicateMatcher {
    struct Evidence {
        let activityType: ActivityType
        let startedAt: Date
        let endedAt: Date
        let durationSeconds: Int
        let distanceMeters: Double?
    }

    static func likelyMatch(_ lhs: Evidence, _ rhs: Evidence) -> Bool {
        guard lhs.activityType == rhs.activityType,
              abs(lhs.startedAt.timeIntervalSince(rhs.startedAt)) <= 120,
              lhs.durationSeconds > 0, rhs.durationSeconds > 0 else { return false }
        let lhsElapsed = lhs.endedAt.timeIntervalSince(lhs.startedAt)
        let rhsElapsed = rhs.endedAt.timeIntervalSince(rhs.startedAt)
        guard lhsElapsed > 0, rhsElapsed > 0 else { return false }
        let overlap = min(lhs.endedAt, rhs.endedAt).timeIntervalSince(max(lhs.startedAt, rhs.startedAt))
        guard overlap / max(lhsElapsed, rhsElapsed) >= 0.8 else { return false }
        let durationRatio = Double(min(lhs.durationSeconds, rhs.durationSeconds)) / Double(max(lhs.durationSeconds, rhs.durationSeconds))
        guard durationRatio >= 0.85 else { return false }
        if let a = lhs.distanceMeters, let b = rhs.distanceMeters, a.isFinite, b.isFinite, a > 0, b > 0 {
            return min(a, b) / max(a, b) >= 0.85
        }
        // Missing distance needs tighter timing/duration evidence, never a zero-distance match.
        return abs(lhs.startedAt.timeIntervalSince(rhs.startedAt)) <= 30 && durationRatio >= 0.95
    }
}

extension ImportedWorkout {
    var duplicateEvidence: HealthWorkoutDuplicateMatcher.Evidence {
        .init(activityType: activityType, startedAt: startedAt, endedAt: endedAt,
              durationSeconds: durationSeconds, distanceMeters: distanceMeters)
    }
}

extension SavedActivity {
    var duplicateEvidence: HealthWorkoutDuplicateMatcher.Evidence {
        .init(activityType: activityType, startedAt: startedAt, endedAt: endedAt,
              durationSeconds: durationSecs, distanceMeters: distanceM)
    }
}
