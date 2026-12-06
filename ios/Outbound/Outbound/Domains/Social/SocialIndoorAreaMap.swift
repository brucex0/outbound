import MapKit
import SwiftUI

/// Only server-coarsened bounds cross the Social boundary; never a workout location.
struct SocialIndoorAreaDTO: Codable, Sendable, Equatable {
    let south: Double
    let north: Double
    let west: Double
    let east: Double
}

struct SocialIndoorAreaMap: View {
    let area: SocialIndoorAreaDTO
    var captionTopInset: CGFloat = 0

    private var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (area.south + area.north) / 2, longitude: (area.west + area.east) / 2),
            span: MKCoordinateSpan(latitudeDelta: min(180, (area.north - area.south) * 2.5), longitudeDelta: min(360, (area.east - area.west) * 2.5))
        )
    }

    var body: some View {
        Map(initialPosition: .region(region), interactionModes: []) {
            MapPolygon(coordinates: [
                .init(latitude: area.south, longitude: area.west),
                .init(latitude: area.north, longitude: area.west),
                .init(latitude: area.north, longitude: area.east),
                .init(latitude: area.south, longitude: area.east),
            ])
            .foregroundStyle(OutboundPalette.companion.opacity(0.20))
            .stroke(OutboundPalette.companion.opacity(0.6), lineWidth: 2)
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControls { }
        .overlay(alignment: .topTrailing) {
            Text(String(localized: "social.indoor.approximate_area", defaultValue: "Approximate area", table: "SocialIndoor"))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .padding(12)
                .padding(.top, captionTopInset)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "social.indoor.approximate_area", defaultValue: "Approximate area", table: "SocialIndoor"))
    }
}

struct SocialIndoorRunLabel: View {
    var body: some View {
        Label(String(localized: "social.indoor.run", defaultValue: "Indoor run", table: "SocialIndoor"), systemImage: "figure.run.treadmill")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
    }
}
