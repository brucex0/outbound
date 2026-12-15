import SwiftUI

/// Optional activity companion context (`With dog`).
///
/// This is deliberately not an `ActivityType`: the canonical sport stays
/// running, walking, hiking, or cycling while this value records that the
/// person brought a dog. It never measures or describes the dog itself.
nonisolated enum ActivityCompanionType: String, Hashable, CaseIterable, Codable {
    case dog

    /// Localized label used on the setup control and shared marker surfaces.
    var displayName: String {
        switch self {
        case .dog: String(localized: "activity.companion.dog.title", defaultValue: "With dog")
        }
    }

    nonisolated static func validDogName(_ input: String?) -> String? {
        guard let name = input?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...40).contains(name.unicodeScalars.count),
              name.unicodeScalars.allSatisfy({ scalar in
                  switch scalar.properties.generalCategory {
                  case .control, .lineSeparator, .paragraphSeparator: return false
                  default:
                      switch scalar.value {
                      case 0x061C, 0x200E...0x200F, 0x202A...0x202E, 0x2066...0x2069: return false
                      default: return true
                      }
                  }
              }) else { return nil }
        return name
    }

    func displayName(dogs: [DogIdentity]) -> String {
        guard !dogs.isEmpty else { return displayName }
        let name = dogs.map(\.name).formatted(.list(type: .and))
        return String(localized: "activity.companion.dog.named", defaultValue: "With \(name)")
    }

    /// Sports that may carry the companion context.
    nonisolated static let eligibleActivityTypes: Set<ActivityType> = [
        .running, .walking, .hiking, .cycling,
    ]

    nonisolated static func isEligible(for activityType: ActivityType) -> Bool {
        eligibleActivityTypes.contains(activityType)
    }

    /// Unknown future values decode as `nil` so older app versions never fail
    /// on newer records; unsupported values are never sent back upstream.
    nonisolated init?(safeDecoding rawValue: String?) {
        guard let rawValue, let value = ActivityCompanionType(rawValue: rawValue) else { return nil }
        self = value
    }

    /// Default title for freestyle activities only. Planned and curated
    /// workouts keep their own titles; the canonical sport is never changed.
    func defaultFreestyleTitle(for activityType: ActivityType) -> String {
        switch activityType {
        case .running: String(localized: "recording.companion.title.run", defaultValue: "Dog run")
        case .walking: String(localized: "recording.companion.title.walk", defaultValue: "Dog walk")
        case .hiking: String(localized: "recording.companion.title.hike", defaultValue: "Dog hike")
        case .cycling: String(localized: "recording.companion.title.ride", defaultValue: "Dog ride")
        default: displayName
        }
    }
}

extension ActivityType {
    /// True when the `With dog` context is not offered for this sport.
    var ineligibleForCompanion: Bool {
        ActivityCompanionType.isEligible(for: self) == false
    }
}

extension ActivityCompanionType {
    /// Compact text treatment for countdown/live surfaces. Deliberately small
    /// so it never displaces primary metrics.
    var liveBadge: some View {
        Text(displayName)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(OutboundPalette.surface, in: Capsule())
            .fixedSize()
            .accessibilityElement(children: .combine)
    }

    /// Compact text pill for saved history, detail, and share-safe social cards.
    func savedPill(dogs: [DogIdentity]) -> some View {
        Text(displayName(dogs: dogs))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(OutboundPalette.surface, in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }
}
