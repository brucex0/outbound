import CoreLocation
import CoreImage
import MapKit
import OSLog
import SwiftUI
import UIKit

enum ActivityShareCardRenderer {
    private static let cardSize = CGSize(width: 1080, height: 1920)

    @MainActor
    static func renderCard(
        activity: SavedActivity,
        unitSystem: MeasurementUnitSystem,
        referralURL: URL,
        indoorArea: SocialIndoorAreaDTO? = nil
    ) async throws -> UIImage {
        let area = indoorArea ?? activity.indoor?.workoutLocation.flatMap { SocialIndoorAreaDTO.coarsened($0) }
        async let mapImageTask = shareMap(for: activity, indoorArea: area)
        async let avatarImageTask = loadCurrentUserAvatar()
        let (mapImage, avatarImage) = await (mapImageTask, avatarImageTask)
        let qrCodeImage = makeQRCode(for: referralURL)
        let appLogoImage = loadAppIcon()
        let card = ActivityShareCardView(
            activity: activity,
            unitSystem: unitSystem,
            mapImage: mapImage,
            avatarImage: avatarImage,
            qrCodeImage: qrCodeImage,
            appLogoImage: appLogoImage
        )
            .frame(width: cardSize.width, height: cardSize.height)

        let renderer = ImageRenderer(content: card)
        renderer.scale = 1
        guard let image = renderer.uiImage else {
            throw ActivityShareCardError.renderFailed
        }
        return image
    }

    @MainActor
    private static func shareMap(for activity: SavedActivity, indoorArea: SocialIndoorAreaDTO?) async -> UIImage? {
        if activity.indoor?.isIndoor == true && indoorArea == nil { return nil }
        if activity.indoor?.isIndoor != true && activity.routeCoordinateSegments.flatMap({ $0 }).count < 2 { return nil }
        do { return try await ActivityShareMapSnapshotRenderer.snapshot(for: activity, size: cardSize, indoorArea: indoorArea) }
        catch is CancellationError { return nil }
        catch {
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "Plainstride", category: "ActivityShare")
                .error("Share map unavailable code=\((error as NSError).code); using stats fallback")
            return nil
        }
    }

    private static func makeQRCode(for url: URL) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        // The centered avatar intentionally covers a small part of the code, so use
        // the highest correction level to preserve reliable scanning.
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage else { return nil }

        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(outputImage, from: outputImage.extent) else { return nil }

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

    private static func loadCurrentUserAvatar() async -> UIImage? {
        guard let profile = try? await APIClient.shared.fetchMyProfile(),
              let avatarURLString = profile.avatarUrl,
              let avatarURL = URL(string: avatarURLString) else { return nil }

        return await AvatarImageCache.shared.image(for: avatarURL.absoluteString)
    }

    private static func loadAppIcon() -> UIImage? {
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
    }
}

enum ActivityShareCardError: LocalizedError {
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .renderFailed:
            return "The activity share card could not be rendered."
        }
    }
}

struct ActivityShareCardView: View {
    let activity: SavedActivity
    let unitSystem: MeasurementUnitSystem
    let mapImage: UIImage?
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
            if let mapImage {
                Image(uiImage: mapImage)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    .init(color: .black.opacity(0.12), location: 0.48),
                    .init(color: .black.opacity(0.66), location: 0.78),
                    .init(color: .black.opacity(0.82), location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            if activity.indoor?.isIndoor == true, mapImage != nil {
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

private enum ActivityShareMapSnapshotRenderer {
    @MainActor
    static func snapshot(for activity: SavedActivity, size: CGSize, indoorArea: SocialIndoorAreaDTO?) async throws -> UIImage {
        if activity.indoor?.isIndoor == true {
            guard let area = indoorArea else { throw ActivityShareCardError.renderFailed }
            let options = MKMapSnapshotter.Options()
            options.size = size
            options.scale = 2
            options.pointOfInterestFilter = .excludingAll
            options.region = MKCoordinateRegion(
                center: .init(latitude: (area.south + area.north) / 2, longitude: (area.west + area.east) / 2),
                span: .init(latitudeDelta: min(180, (area.north - area.south) * 2.5), longitudeDelta: min(360, (area.east - area.west) * 2.5)))
            // Area only: no exact point, route, endpoints or geotagged photo annotations.
            let snapshot = try await MKMapSnapshotter(options: options).start()
            return UIGraphicsImageRenderer(size: snapshot.image.size).image { _ in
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
        let coordinateSegments = activity.routeCoordinateSegments
        let coordinates = coordinateSegments.flatMap { $0 }
        guard coordinates.count > 1 else { throw ActivityShareCardError.renderFailed }

        let options = MKMapSnapshotter.Options()
        options.size = size
        // Render above the final card resolution and downsample through SwiftUI.
        // This preserves small roads and labels while keeping the exported card at 1080p.
        options.scale = 2
        options.mapType = .standard
        options.pointOfInterestFilter = .includingAll
        options.showsBuildings = true
        options.mapRect = mapRect(for: coordinates, size: size)

        let snapshot = try await MKMapSnapshotter(options: options).start()
        var photos: [(point: CGPoint, image: UIImage)] = []
        for photo in activity.photos {
            guard let location = photo.coordinate else { continue }
            let coordinate = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
            guard CLLocationCoordinate2DIsValid(coordinate) else { continue }
            let point = snapshot.point(for: coordinate)
            // Keep off-map photos from obscuring the card edges.
            guard CGRect(origin: .zero, size: size).insetBy(dx: 60, dy: 120).contains(point) else { continue }
            let url = ActivityPhotoCache.shared.renderedURL(for: photo, thumbnailPixelHeight: 288)
            guard let image = await ActivityPhotoCache.shared.image(for: url, maxPixelSize: 288) else {
                Logger(subsystem: Bundle.main.bundleIdentifier ?? "Plainstride", category: "ActivityShare")
                    .error("Share route photo thumbnail unavailable; skipping annotation")
                continue
            }
            photos.append((point, image))
        }
        return drawRoute(coordinateSegments, photos: photos, on: snapshot)
    }

    private static func mapRect(for coordinates: [CLLocationCoordinate2D], size: CGSize) -> MKMapRect {
        var rect = MKMapRect.null
        for coordinate in coordinates {
            let point = MKMapPoint(coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }

        if rect.width < 300 {
            rect = rect.insetBy(dx: -300, dy: 0)
        }
        if rect.height < 300 {
            rect = rect.insetBy(dx: 0, dy: -300)
        }

        let targetAspect = size.width / size.height
        let currentAspect = rect.width / rect.height
        if currentAspect > targetAspect {
            let targetHeight = rect.width / targetAspect
            rect = rect.insetBy(dx: 0, dy: -(targetHeight - rect.height) / 2)
        } else {
            let targetWidth = rect.height * targetAspect
            rect = rect.insetBy(dx: -(targetWidth - rect.width) / 2, dy: 0)
        }

        return rect.insetBy(dx: -rect.width * 0.18, dy: -rect.height * 0.22)
    }

    private static func drawRoute(
        _ segments: [[CLLocationCoordinate2D]],
        photos: [(point: CGPoint, image: UIImage)],
        on snapshot: MKMapSnapshotter.Snapshot
    ) -> UIImage {
        let coordinates = segments.flatMap { $0 }
        let renderer = UIGraphicsImageRenderer(size: snapshot.image.size)
        return renderer.image { context in
            snapshot.image.draw(at: .zero)

            let path = UIBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for segment in segments where !segment.isEmpty {
                path.move(to: snapshot.point(for: segment[0]))
                for coordinate in segment.dropFirst() {
                    path.addLine(to: snapshot.point(for: coordinate))
                }
            }

            UIColor.black.withAlphaComponent(0.28).setStroke()
            path.lineWidth = 15
            path.stroke()

            UIColor.systemOrange.setStroke()
            path.lineWidth = 10
            path.stroke()

            drawEndpoint(at: snapshot.point(for: coordinates[0]), fill: .systemGreen, in: context.cgContext)
            drawEndpoint(at: snapshot.point(for: coordinates[coordinates.count - 1]), fill: .systemPink, in: context.cgContext)
            for photo in photos {
                drawPhoto(photo.image, at: photo.point, in: context.cgContext)
            }
        }
    }

    private static func drawPhoto(_ image: UIImage, at point: CGPoint, in context: CGContext) {
        // Keep the larger border inside the card near map edges.
        let bounds = context.boundingBoxOfClipPath
        let frame = CGRect(
            x: min(max(point.x - 72, 6), bounds.width - 150),
            y: min(max(point.y - 144, 6), bounds.height - 150),
            width: 144, height: 144
        )
        let border = UIBezierPath(ovalIn: frame)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 4), blur: 10, color: UIColor.black.withAlphaComponent(0.35).cgColor)
        UIColor.white.setFill()
        border.fill()
        context.restoreGState()

        context.saveGState()
        UIBezierPath(ovalIn: frame.insetBy(dx: 4, dy: 4)).addClip()
        // UIImage.draw preserves orientation/mirroring; aspect-fill matches the detail map pins.
        let scale = max(frame.width / image.size.width, frame.height / image.size.height)
        let imageSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(
            x: frame.midX - imageSize.width / 2,
            y: frame.midY - imageSize.height / 2,
            width: imageSize.width,
            height: imageSize.height
        ))
        context.restoreGState()
    }

    private static func drawEndpoint(at point: CGPoint, fill: UIColor, in context: CGContext) {
        let outer = CGRect(x: point.x - 14, y: point.y - 14, width: 28, height: 28)
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: outer)

        let inner = outer.insetBy(dx: 5, dy: 5)
        context.setFillColor(fill.cgColor)
        context.fillEllipse(in: inner)
    }
}
