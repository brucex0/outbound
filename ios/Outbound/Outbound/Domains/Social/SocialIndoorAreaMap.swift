import MapKit
import SwiftUI

/// Only server-coarsened bounds cross the Social boundary; never a workout location.
struct SocialIndoorAreaDTO: Codable, Sendable, Equatable {
    let south: Double
    let north: Double
    let west: Double
    let east: Double

    /// Same fixed privacy cells as the server snapshot; never publish the measured point.
    static func coarsened(_ location: IndoorWorkoutLocation) -> Self? {
        let latitude = location.latitude, longitude = location.longitude
        guard latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        let step = 180.0 / 9000
        let band = min(8999, Int(floor((latitude + 90) / step)))
        let south = -90 + Double(band) * step
        let north = band == 8999 ? 90 : south + step
        let edge = max(abs(south), abs(north))
        let columns = edge >= 89.98 ? 1 : max(1, Int(floor(360 * 111000 * cos(edge * .pi / 180) / 2200)))
        let width = 360.0 / Double(columns)
        let column = min(columns - 1, Int(floor((longitude + 180) / width)))
        return Self(south: south, north: north, west: column == 0 ? -180 : -180 + Double(column) * width,
                    east: column == columns - 1 ? 180 : -180 + Double(column + 1) * width)
    }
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
        .accessibilityIdentifier("socialIndoorAreaMap")
    }
}

struct SocialIndoorRunLabel: View {
    var isRunning = true

    var body: some View {
        Label(isRunning ? String(localized: "social.indoor.run", defaultValue: "Indoor run", table: "SocialIndoor") : String(localized: "social.indoor.workout", defaultValue: "Indoor workout", table: "SocialIndoor"), systemImage: isRunning ? "figure.run.treadmill" : "house")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
    }
}


/// Mapless indoor state shared by feed previews and saved/shared activity detail.
struct IndoorWorkoutPlaceholder: View {
    var isRunning = true

    var body: some View {
        ZStack {
            LinearGradient(colors: [OutboundPalette.companion.opacity(0.16), OutboundPalette.background],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: OutboundSpacing.compact) {
                Image(systemName: isRunning ? "figure.run.treadmill" : "house")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(isRunning ? String(localized: "social.indoor.run", defaultValue: "Indoor run", table: "SocialIndoor")
                     : String(localized: "social.indoor.workout", defaultValue: "Indoor workout", table: "SocialIndoor"))
                    .font(.headline)
                Text(String(localized: "social.indoor.location_unavailable", defaultValue: "Location unavailable", table: "SocialIndoor"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(OutboundSpacing.screen)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("indoorWorkoutPlaceholder")
    }
}
