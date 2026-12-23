import Combine
import Foundation
import ImageIO
import UIKit

nonisolated enum IndoorEquipmentType: String, Codable, Sendable {
    case treadmill, stationaryBike = "stationary_bike"
    init?(activityType: ActivityType) {
        switch activityType {
        case .running, .walking, .hiking: self = .treadmill
        case .cycling: self = .stationaryBike
        default: return nil
        }
    }
}
nonisolated struct EquipmentScanResponse: Codable, Sendable {
    struct Metric: Codable, Sendable {
        let value: Double?
        let unit: String?
        let state: String
        let rawText: String?
        var isAvailable: Bool { value.map { $0.isFinite && $0 >= 0 } == true && state != "missing" }
    }
    struct Metrics: Codable, Sendable { let distance: Metric; let duration: Metric; let calories: Metric }
    let contractVersion: String
    let requestId: String
    let type: IndoorEquipmentType
    let metrics: Metrics
    let warnings: [String]
}

/// Isolated image/retry state: closing, retaking and new photos invalidate every late completion.
@MainActor final class EquipmentScanModel: ObservableObject {
    private var image: UIImage?
    @Published private(set) var result: EquipmentScanResponse?
    @Published private(set) var preparedPhoto: MeasurementPhoto?
    enum Stage { case idle, preparingPhoto, checkingConnection, readingScreen, readingOnDevice, reviewResults, reviewOnDeviceResults
        var label: String {
            switch self {
            case .idle: return ""
            case .preparingPhoto: return String(localized: "indoor.scan.preparing", defaultValue: "Preparing photo…")
            case .checkingConnection: return String(localized: "indoor.scan.checking", defaultValue: "Checking connection…")
            case .readingOnDevice: return String(localized: "indoor.scan.local_reading", defaultValue: "Reading on this iPhone…")
            case .reviewOnDeviceResults: return String(localized: "indoor.scan.local_results", defaultValue: "Review on-device results")
            case .readingScreen: return String(localized: "indoor.scan.loading", defaultValue: "Reading screen…")
            case .reviewResults: return String(localized: "indoor.scan.results", defaultValue: "Review results")
            }
        }
    }
    @Published private(set) var stage: Stage = .idle
    @Published private(set) var isLoading = false
    @Published private(set) var needsManualEntry = false
    @Published private(set) var resultSource: EquipmentScanSource?
    @Published private(set) var networkQuality: NetworkQuality = .unknown
    @Published var toast: String?
    private var generation = UUID()
    private var activeAccount: ActivityAccountContext?
    private var task: Task<Void, Never>?
    func invalidateImageSelection() {
        cancel(); result = nil; preparedPhoto = nil
    }
    func clear() { invalidateImageSelection(); image = nil; resultSource = nil; toast = nil }
    func select(_ image: UIImage) {
        invalidateImageSelection(); self.image = image; result = nil
    }
    func cancel() { generation = UUID(); activeAccount = nil; needsManualEntry = false; task?.cancel(); task = nil; isLoading = false; stage = .idle }
    func scan(
        type: IndoorEquipmentType,
        connectivity: ConnectivityStore,
        acceptsResult: @escaping (EquipmentScanResponse) -> Bool = { $0.hasReadableMetrics }
    ) {
        guard let image, !isLoading else { return }
        cancel(); resultSource = nil; networkQuality = .unknown; let account = ActivityAccountBoundary.current; activeAccount = account; let ticket = generation; result = nil; isLoading = true; stage = .preparingPhoto
        task = Task {
            do {
                let jpeg = try await EquipmentImageProcessor.prepare(image)
                try Task.checkCancellation()
                guard generation == ticket else { return }
                guard account == ActivityAccountBoundary.current else { cancel(); return }
                networkQuality = connectivity.networkQuality
                stage = .checkingConnection
                let outcome: EquipmentScanOutcome
                #if DEBUG
                if DebugIndoorTotalsFixture.enabled {
                    stage = .readingOnDevice
                    outcome = try await DebugIndoorTotalsFixture.outcome(type: type)
                    guard acceptsResult(outcome.response) else { throw EquipmentScanFailure.invalidOutput }
                } else {
                    outcome = try await runScan(jpeg: jpeg, type: type, connectivity: connectivity, account: account,
                                                ticket: ticket, acceptsResult: acceptsResult)
                }
                #else
                outcome = try await runScan(jpeg: jpeg, type: type, connectivity: connectivity, account: account,
                                            ticket: ticket, acceptsResult: acceptsResult)
                #endif
                let response = outcome.response
                guard !Task.isCancelled, generation == ticket else { return }
                guard account == ActivityAccountBoundary.current else { cancel(); return }
                resultSource = outcome.source; networkQuality = outcome.quality
                stage = outcome.source == .onDevice ? .reviewOnDeviceResults : .reviewResults
                preparedPhoto = MeasurementPhoto(jpeg: jpeg)
                result = response
                isLoading = false
            } catch {
                guard !Task.isCancelled, generation == ticket else { return }
                guard account == ActivityAccountBoundary.current else { cancel(); return }
                isLoading = false; stage = .idle
                ActivityDiagnosticLog.error(.lifecycle, "equipment_scan_failed category=\(EquipmentScanFailure.category(error))")
                needsManualEntry = true
                toast = String(localized: "indoor.scan.manual_fallback", defaultValue: "Couldn’t read equipment totals. Enter them manually to continue.")
            }
        }
    }

    private func runScan(jpeg: Data, type: IndoorEquipmentType, connectivity: ConnectivityStore,
                         account: ActivityAccountContext, ticket: UUID,
                         acceptsResult: @escaping (EquipmentScanResponse) -> Bool) async throws -> EquipmentScanOutcome {
        try await DisplayScanCoordinator<EquipmentScanResponse>().run(connectivity: connectivity, local: { _ in
            let result = try await OnDeviceEquipmentScanner.shared.scan(jpeg: jpeg, type: type)
            guard acceptsResult(result) else { throw EquipmentScanFailure.invalidOutput }
            return result
        }, cloud: {
            let result = try await APIClient.shared.scanEquipment(jpeg: jpeg, type: type)
            return acceptsResult(result) ? result : nil
        }, onStage: { stage in
            guard self.generation == ticket, account == ActivityAccountBoundary.current else { return }
            self.stage = stage
        })
    }

}

nonisolated enum EquipmentImageProcessor {
    static func prepare(_ image: UIImage, square: Bool = false, forMeasurement: Bool = false) async throws -> Data {
        let preparation = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try forMeasurement ? measurementJPEG(image, square: square) : jpeg(image, square: square)
        }
        return try await withTaskCancellationHandler {
            try await preparation.value
        } onCancel: { preparation.cancel() }
    }

    static func load(_ data: Data) throws -> UIImage {
        guard data.count <= 40 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
        return UIImage(cgImage: image)
    }
    static func jpeg(_ image: UIImage, square: Bool) throws -> Data {
        try jpeg(image, square: square, qualities: [0.88])
    }

    static func measurementJPEG(_ image: UIImage, square: Bool = false) throws -> Data {
        try jpeg(image, square: square, qualities: [0.88, 0.70, 0.48])
    }

    private static func jpeg(_ image: UIImage, square: Bool, qualities: [CGFloat]) throws -> Data {
        let size = image.size
        guard size.width > 0, size.height > 0 else { throw URLError(.cannotDecodeContentData) }
        let side = min(size.width, size.height)
        let source = square ? CGSize(width: side, height: side) : size
        let scale = min(1, 2048 / max(source.width, source.height))
        let output = CGSize(width: source.width * scale, height: source.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        // UIImage.draw applies EXIF orientation and mirroring before cropping; metadata is stripped.
        let normalized = UIGraphicsImageRenderer(size: output, format: format).image { _ in
            image.draw(in: CGRect(x: square ? -(size.width - side) * scale / 2 : 0,
                                  y: square ? -(size.height - side) * scale / 2 : 0,
                                  width: size.width * scale, height: size.height * scale))
        }
        for quality in qualities {
            if let data = normalized.jpegData(compressionQuality: quality), data.count <= 4 * 1024 * 1024 {
                return data
            }
        }
        throw URLError(.dataLengthExceedsMaximum)
    }
}
