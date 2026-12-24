import Charts
import SwiftUI

/// Runs the projection with the preview's lifetime and publishes only the matching geometry.
struct RouteElevationProfileReader<Content: View>: View {
    let geometry: RouteElevationProfile.Geometry?
    let isCurrent: () -> Bool
    @ViewBuilder let content: (RouteElevationProfile.Preview?) -> Content
    @State private var loaded: (geometry: RouteElevationProfile.Geometry, preview: RouteElevationProfile.Preview?)?

    var body: some View {
        content(loaded?.geometry == geometry ? loaded?.preview : nil)
            .task(id: geometry) {
                guard let geometry else { loaded = nil; return }
                let preview = await RouteElevationProfile.load(geometry)
                guard !Task.isCancelled, isCurrent() else { return }
                loaded = (geometry, preview)
            }
    }
}

struct RouteElevationProfileChart: View {
    enum Surface: String {
        case findPreview = "find_preview"
        case plannerCard = "planner_card"
    }

    static let compactBaseHeight: CGFloat = 72

    let profile: RouteElevationProfile
    let units: MeasurementUnitSystem
    let surface: Surface
    var reversed = false

    @Environment(\.outboundTheme) private var theme
    @Environment(\.analyticsManager) private var analytics
    @ScaledMetric(relativeTo: .caption) private var previewHeight: CGFloat = 150
    @ScaledMetric(relativeTo: .caption) private var cardHeight = RouteElevationProfileChart.compactBaseHeight
    @State private var trackedExposure = false

    private var title: String {
        String(localized: "route.elevation.profile", defaultValue: "Elevation profile")
    }

    private struct PlotPoint {
        let distance: Double
        let elevation: Double
        let series: Int
    }

    var body: some View {
        let low = units.elevationValue(meters: profile.elevationRangeM.lowerBound)
        let high = units.elevationValue(meters: profile.elevationRangeM.upperBound)
        let padding = max((high - low) * 0.15, units == .metric ? 8 : 25)
        let lowerBound = low - padding
        let upperBound = high + padding
        if lowerBound.isFinite, upperBound.isFinite, lowerBound < upperBound {
            VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                if surface == .findPreview {
                    Text(title)
                        .outboundTextStyle(.sectionHeading)
                        .accessibilityAddTraits(.isHeader)
                }
                chart(elevationScale: lowerBound...upperBound)
                    .frame(height: surface == .plannerCard ? cardHeight : previewHeight)
                    .accessibilityLabel(Text(title), isEnabled: surface == .plannerCard)
                    .accessibilityIdentifier("route.elevation_profile")
                    .onScrollVisibilityChange(threshold: 0.25) { visible in
                        guard visible, !trackedExposure else { return }
                        trackedExposure = true
                        Task {
                            await analytics?.track(.init(.featureExposed, properties: [
                                .feature: .string("route_elevation_profile"), .result: .string(surface.rawValue)
                            ]))
                        }
                    }
            }
        }
    }

    private func chart(elevationScale: ClosedRange<Double>) -> some View {
        let distance = units.distanceValue(meters: profile.distanceM)
        let points = profile.samples(in: reversed ? .reverse : .forward).map {
            PlotPoint(distance: units.distanceValue(meters: $0.distanceM),
                      elevation: units.elevationValue(meters: $0.elevationM), series: $0.series)
        }
        let breaks = profile.overlappingBreaksM.map { units.distanceValue(meters: reversed ? profile.distanceM - $0 : $0) }
        let x = PlottableProjection<PlotPoint, Double>.value(units.distanceLabel, \.distance)
        let y = PlottableProjection<PlotPoint, Double>.value(units.elevationLabel, \.elevation)
        let series = PlottableProjection<PlotPoint, Int>.value(title, \.series)

        return Chart {
            AreaPlot(points, x: x, yStart: .value(units.elevationLabel, elevationScale.lowerBound), yEnd: y, series: series)
                .foregroundStyle(theme.accentColor.opacity(0.14))
                .accessibilityHidden(true)
            LinePlot(points, x: x, y: y, series: series)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .butt, lineJoin: .round))
                .foregroundStyle(Color.primary)
            RulePlot(breaks, x: .value(units.distanceLabel, \.self))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .foregroundStyle(Color.secondary.opacity(0.55))
                .accessibilityHidden(true)
        }
        .chartXScale(domain: 0...distance)
        .chartYScale(domain: elevationScale)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: [0, distance]) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel(centered: false, anchor: value.index == 0 ? .topLeading : .topTrailing,
                               collisionResolution: .disabled) {
                    if let number = value.as(Double.self) {
                        Text(Measurement(value: number, unit: units == .metric ? UnitLength.kilometers : .miles),
                             format: .measurement(width: .abbreviated, usage: .asProvided,
                                                  numberFormatStyle: .number.precision(.fractionLength(0...2))))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: surface == .plannerCard ? 2 : 3)) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(Measurement(value: number, unit: units == .metric ? UnitLength.meters : .feet),
                             format: .measurement(width: .abbreviated, usage: .asProvided,
                                                  numberFormatStyle: .number.precision(.fractionLength(0))))
                    }
                }
            }
        }
    }

}
