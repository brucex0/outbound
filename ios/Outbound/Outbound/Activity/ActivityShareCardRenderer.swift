import CoreLocation
import CoreImage
import MapKit
import OSLog
import SwiftUI
import UIKit

enum ActivityShareCardRenderer {
    static let cardSize = CGSize(width: 1080, height: 1920)
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Plainstride", category: "ActivityShare")
    private static let qrContext = CIContext(options: [.useSoftwareRenderer: false])
    static let invitationQRCode = makeQRCode(for: PlainstrideLinks.appInvitation)

    static func renderImage(_ card: ActivityShareCardView) throws -> UIImage {
        let renderer = ImageRenderer(content: card.frame(width: cardSize.width, height: cardSize.height))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.uiImage else { throw ActivityShareCardError.renderFailed }
        return image
    }

    static func prepareLocalPhoto(for activity: SavedActivity) async -> (image: UIImage?, remaining: [URL]) {
        let cache = ActivityPhotoCache.shared
        let urls = activity.photos.map { cache.renderedURL(for: $0) }
        for (index, url) in urls.enumerated() {
            guard !Task.isCancelled else { return (nil, []) }
            if let image = cache.cachedImage(for: url, maxPixelSize: cardSize.height) { return (image, []) }
            // An uncached remote candidate keeps its place in the saved order.
            // Offer the route/stats while the remaining candidates load.
            guard url.isFileURL else { return (nil, Array(urls.dropFirst(index))) }
            if let image = await cache.image(for: url, maxPixelSize: cardSize.height) { return (image, []) }
        }
        if !urls.isEmpty && !Task.isCancelled {
            logger.error("No local activity photo available for share card")
        }
        return (nil, [])
    }

    static func loadPhoto(from urls: [URL]) async -> UIImage? {
        for url in urls {
            guard !Task.isCancelled else { return nil }
            if let image = await ActivityPhotoCache.shared.image(for: url, maxPixelSize: cardSize.height) {
                return image
            }
        }
        if !Task.isCancelled {
            logger.error("No remaining activity photo available for share card")
        }
        return nil
    }

    static func loadReferralURL() async -> URL? {
        do {
            return try await APIClient.shared.createReferralLink().url
        } catch {
            logFailure("Load share referral", error: error)
            return nil
        }
    }

    static func loadIndoorArea(_ area: SocialIndoorAreaDTO) async -> UIImage? {
        do {
            return try await ActivityShareMapSnapshotRenderer.snapshot(area: area, size: cardSize)
        } catch {
            logFailure("Load approximate indoor area", error: error)
            return nil
        }
    }

    static func logFailure(_ operation: String, error: Error) {
        guard !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        let failure = error as NSError
        logger.error("\(operation, privacy: .public) failed domain=\(failure.domain, privacy: .public) code=\(failure.code)")
    }

    static func makeQRCode(for url: URL) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        // The centered avatar intentionally covers a small part of the code, so use
        // the highest correction level to preserve reliable scanning.
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage else { return nil }

        guard let cgImage = qrContext.createCGImage(outputImage, from: outputImage.extent) else { return nil }

        let quietZoneModules: CGFloat = 1
        let codeSize = outputImage.extent.size
        let imageSize = CGSize(
            width: codeSize.width + quietZoneModules * 2,
            height: codeSize.height + quietZoneModules * 2
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: imageSize, format: format).image { rendererContext in
            rendererContext.cgContext.setFillColor(UIColor.white.cgColor)
            rendererContext.cgContext.fill(CGRect(origin: .zero, size: imageSize))
            UIImage(cgImage: cgImage).draw(
                in: CGRect(origin: CGPoint(x: quietZoneModules, y: quietZoneModules), size: codeSize)
            )
        }
    }

    static func loadCurrentUserAvatar() async -> UIImage? {
        do {
            let profile = try await APIClient.shared.fetchMyProfile()
            guard !Task.isCancelled, let avatarURL = profile.avatarUrl else { return nil }
            return await AvatarImageCache.shared.image(for: avatarURL)
        } catch {
            logFailure("Load share profile", error: error)
            return nil
        }
    }

    static let appLogoImage: UIImage? = {
        // App-icon asset catalogs are emitted as standalone bundle PNGs and are not
        // reliably available through UIImage(named: "AppIcon") at runtime.
        let candidates = ["AppIcon60x60@3x", "AppIcon60x60@2x", "AppIcon60x60"]
        for name in candidates {
            if let path = Bundle.main.path(forResource: name, ofType: "png"),
               let image = UIImage(contentsOfFile: path) {
                return image
            }
        }
        return nil
    }()
}

private enum ActivityShareCardError: Error {
    case renderFailed
}

struct ActivityShareCardView: View {
    let activity: SavedActivity
    let unitSystem: MeasurementUnitSystem
    var photo: UIImage? = nil
    var route: ActivityShareRoute? = nil
    var mapImage: UIImage? = nil
    let avatarImage: UIImage?
    let qrCodeImage: UIImage?
    let appLogoImage: UIImage?

    private var dateText: String {
        activity.startedAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year())
    }

    private var paceText: String {
        activity.avgPace?.paceString(for: unitSystem) ?? "--"
    }

    private var paceValueText: String {
        paceText.split(separator: " ", maxSplits: 1).first.map(String.init) ?? paceText
    }

    private var paceUnitText: String? {
        paceText == "--" ? nil : unitSystem.paceUnitSuffix
    }

    var body: some View {
        ZStack {
            if let backdrop = photo ?? mapImage {
                Image(uiImage: backdrop)
                    .resizable()
                    .scaledToFill()
                    .frame(width: ActivityShareCardRenderer.cardSize.width, height: ActivityShareCardRenderer.cardSize.height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.76, green: 0.82, blue: 0.84),
                        Color(red: 0.42, green: 0.48, blue: 0.50)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.00), location: 0.18),
                    .init(color: .black.opacity(0.30), location: 0.48),
                    .init(color: .black.opacity(0.76), location: 0.78),
                    .init(color: .black.opacity(0.90), location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            if let route {
                VStack {
                    RouteSchematic(route: route)
                        .frame(width: 790, height: 770)
                        .padding(.top, 118)
                    Spacer()
                }
            }

            if mapImage != nil {
                VStack {
                    HStack {
                        Spacer()
                        Text(String(localized: "social.indoor.approximate_area", defaultValue: "Approximate area", table: "SocialIndoor"))
                            .font(.system(size: 24, weight: .semibold))
                            .padding(20)
                            .background(.regularMaterial, in: Capsule())
                    }
                    Spacer()
                }
                .padding(64)
            }
            shareOverlay
        }
    }

    private var shareOverlay: some View {
        VStack {
            Spacer()

            VStack(alignment: .leading, spacing: 34) {
                Image(systemName: SportType(activityType: activity.activityType).systemImage)
                    .font(.system(size: 78, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)

                VStack(alignment: .leading, spacing: 12) {
                    Text(activity.title)
                        .font(.system(size: 62, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)

                    if let attribution = activity.source.garminDataAttribution {
                        Text(attribution)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let companionType = activity.companionType {
                        Text(companionType.displayName(dogs: activity.dogs))
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                    }

                    if activity.indoor?.isIndoor == true {
                        Text(activity.activityType == .running ? String(localized: "social.indoor.run", defaultValue: "Indoor run", table: "SocialIndoor") : String(localized: "social.indoor.workout", defaultValue: "Indoor workout", table: "SocialIndoor"))
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                    }

                    Text(dateText.uppercased())
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.76))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .bottom, spacing: 52) {
                    statsStack
                        .frame(width: 500, alignment: .leading)

                    Spacer()

                    VStack(alignment: .center, spacing: 20) {
                        if let qrCodeImage {
                            Text("Run With Me")
                                .font(.system(size: 32, weight: .heavy))
                                .tracking(1.6)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.9)
                                .frame(width: 264, height: 52, alignment: .center)

                            ZStack {
                                Image(uiImage: qrCodeImage)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 264, height: 264)

                                if let avatarImage {
                                    Circle()
                                        .fill(.white)
                                        .frame(width: 106, height: 106)

                                    Image(uiImage: avatarImage)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 96, height: 96)
                                        .clipShape(Circle())
                                        .overlay {
                                            Circle()
                                                .stroke(.white, lineWidth: 3)
                                        }
                                }
                            }
                                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        }

                        HStack(spacing: 16) {
                            if let appLogoImage {
                                Image(uiImage: appLogoImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 76, height: 76)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }

                            Text("Plainstride")
                                .font(.system(size: 34, weight: .medium))
                                .tracking(1.1)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
            }
            .padding(.horizontal, 104)
            .padding(.bottom, 128)
        }
    }

    private var statsStack: some View {
        LazyVGrid(
            columns: [
                GridItem(.fixed(232), spacing: 36, alignment: .leading),
                GridItem(.fixed(232), spacing: 0, alignment: .leading)
            ],
            alignment: .leading,
            spacing: 28
        ) {
            ShareStat(
                label: String(localized: "Distance"),
                value: unitSystem.distanceValueString(meters: activity.distanceM),
                unit: unitSystem.distanceUnit
            )
            ShareStat(label: String(localized: "Time"), value: activity.durationSecs.formatted())
            ShareStat(
                label: String(localized: "Pace"),
                value: paceValueText,
                unit: paceUnitText
            )
            if let elevation = activity.elevationGainM {
                ShareStat(
                    label: String(localized: "summary.stats.elev_gain", defaultValue: "Elev Gain"),
                    value: unitSystem.elevationValueString(meters: elevation),
                    unit: unitSystem.elevationUnit
                )
            }
        }
    }
}

private struct ShareStat: View {
    let label: String
    let value: String
    var unit: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value)
                    .font(.system(size: 56, weight: .bold))

                if let unit, !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                }
            }
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.70)
                .allowsTightening(true)
            Text(label)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white.opacity(0.80))
                .lineLimit(1)
                .minimumScaleFactor(0.80)
        }
        .frame(width: 232, alignment: .leading)
    }
}

private struct RouteSchematic: View {
    let route: ActivityShareRoute

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / route.bounds.width, size.height / route.bounds.height)
            let origin = CGPoint(
                x: (size.width - route.bounds.width * scale) / 2,
                y: (size.height - route.bounds.height * scale) / 2
            )
            var path = Path()
            for segment in route.segments {
                path.addLines(segment.map { point in
                    CGPoint(x: origin.x + (point.x - route.bounds.minX) * scale,
                            y: origin.y + (point.y - route.bounds.minY) * scale)
                })
            }
            context.stroke(path, with: .color(.black.opacity(0.28)),
                           style: StrokeStyle(lineWidth: 31, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(.white),
                           style: StrokeStyle(lineWidth: 20, lineCap: .round, lineJoin: .round))
        }
    }
}

private enum ActivityShareMapSnapshotRenderer {
    static func snapshot(area: SocialIndoorAreaDTO, size: CGSize) async throws -> UIImage {
        let options = MKMapSnapshotter.Options()
        options.size = size
        options.scale = 1
        options.pointOfInterestFilter = .excludingAll
        options.region = MKCoordinateRegion(
            center: .init(latitude: (area.south + area.north) / 2, longitude: (area.west + area.east) / 2),
            span: .init(latitudeDelta: min(180, (area.north - area.south) * 2.5),
                        longitudeDelta: min(360, (area.east - area.west) * 2.5)))
        // Area only: no exact point, route, endpoints or geotagged photo annotations.
        let snapshot = try await MKMapSnapshotter(options: options).start()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: snapshot.image.size, format: format).image { _ in
            snapshot.image.draw(at: .zero)
            let corners = [CLLocationCoordinate2D(latitude: area.south, longitude: area.west),
                .init(latitude: area.north, longitude: area.west),
                .init(latitude: area.north, longitude: area.east),
                .init(latitude: area.south, longitude: area.east)]
            let path = UIBezierPath()
            path.move(to: snapshot.point(for: corners[0]))
            for corner in corners.dropFirst() { path.addLine(to: snapshot.point(for: corner)) }
            path.close()
            let tint = UIColor(OutboundPalette.companion)
            tint.withAlphaComponent(0.20).setFill()
            path.fill()
            tint.withAlphaComponent(0.6).setStroke()
            path.lineWidth = 3
            path.stroke()
        }
    }
}
