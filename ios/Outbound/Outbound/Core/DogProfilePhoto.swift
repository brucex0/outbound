import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum DogPhotoReference: Codable, Equatable, Hashable, Sendable {
    case staged(UUID)
    case remote(String)
}

nonisolated enum DogPhotoBytes {
    static let maxSize = 256 * 1024
    static let maxDimension = 512

    enum InvalidPhoto: Error { case decode, encode }

    /// Render oriented pixels into a new JPEG with no source metadata.
    static func prepareJPEG(file: URL) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension
              ] as CFDictionary) else { throw InvalidPhoto.decode }
        for quality in [0.85, 0.65, 0.45] {
            let jpeg = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw InvalidPhoto.encode
            }
            CGImageDestinationAddImage(destination, thumbnail, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), jpeg.length <= maxSize { return jpeg as Data }
        }
        throw InvalidPhoto.encode
    }
}

/// An account-scoped outbox survives relaunch and cache eviction. Confirmed photos are disposable.
actor DogPhotoFiles {
    static let shared = DogPhotoFiles()

    func importPickedFile(_ url: URL) throws -> Data {
        defer {
            do { try FileManager.default.removeItem(at: url) }
            catch {
                Task { @MainActor in
                    ActivityDiagnosticLog.error(.persistence, "operation=remove_dog_photo_import error=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
        }
        try Task.checkCancellation()
        return try DogPhotoBytes.prepareJPEG(file: url)
    }

    func read(_ reference: DogPhotoReference, dogID: UUID, owner: String) throws -> Data? {
        let file = url(for: reference, dogID: dogID, owner: owner)
        do {
            return try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func write(_ jpeg: Data, as reference: DogPhotoReference, dogID: UUID, owner: String) throws {
        guard !jpeg.isEmpty, jpeg.count <= DogPhotoBytes.maxSize else { throw DogPhotoBytes.InvalidPhoto.encode }
        let file = url(for: reference, dogID: dogID, owner: owner)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpeg.write(to: file, options: .atomic)
    }

    func remove(_ reference: DogPhotoReference, dogID: UUID, owner: String) {
        do {
            try FileManager.default.removeItem(at: url(for: reference, dogID: dogID, owner: owner))
        } catch CocoaError.fileNoSuchFile {
            // A confirmed cache entry may already have been evicted by the OS.
        } catch {
            Task { @MainActor in
                ActivityDiagnosticLog.error(.persistence, "operation=remove_dog_photo error=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }

    private func url(for reference: DogPhotoReference, dogID: UUID, owner: String) -> URL {
        let directory: URL
        let filename: String
        switch reference {
        case .staged(let id):
            directory = .applicationSupportDirectory
            filename = id.uuidString
        case .remote(let revision):
            directory = .cachesDirectory
            filename = dogID.uuidString + "-" + digest(revision)
        }
        return directory.appending(path: "DogPhotos", directoryHint: .isDirectory)
            .appending(path: digest(owner), directoryHint: .isDirectory)
            .appending(path: filename + ".jpg", directoryHint: .notDirectory)
    }

    private func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated struct DogProfileIndexDTO: Decodable, Sendable {
    let dogs: [DogProfileDTO]
    let hasCreatedDog: Bool?
}

nonisolated struct DogProfileDTO: Decodable, Sendable {
    let identity: DogIdentity
    let photoRevision: String?

    init(from decoder: Decoder) throws {
        identity = try DogIdentity(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        photoRevision = try fields.decodeIfPresent(String.self, forKey: .photoRevision)
    }

    private enum CodingKeys: String, CodingKey { case photoRevision }
}

nonisolated enum DogPhotoEdit: Sendable {
    case keep, replace(Data), remove

    var analyticsSelection: String? {
        switch self {
        case .keep: nil
        case .replace: "saved"
        case .remove: "removed"
        }
    }
}
