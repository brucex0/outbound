import SwiftUI

/// Persistent attribution beside Garmin-derived primary data, including edited runs.
struct GarminActivityAttribution: View {
    let source: ActivitySourceMetadata
    var lineLimit: Int? = nil
    var body: some View {
        if let attribution = source.garminDataAttribution {
            Text(attribution)
                .outboundTextStyle(.caption)
                .lineLimit(lineLimit)
                .accessibilityLabel(attribution)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("garmin.data_attribution")
        }
    }
}

struct GarminStatisticsAttribution: View {
    let includesGarminActivities: Bool
    var body: some View {
        if includesGarminActivities {
            Text(String(localized: "garmin.statistics.attribution", defaultValue: "Account statistics include Garmin activity data."))
                .outboundTextStyle(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
