import CryptoKit
import Foundation
import UIKit

nonisolated enum MeasurementPhotoPurpose: String, Encodable, Sendable {
    case scaleReading = "scale_reading"
    case equipmentDisplay = "equipment_display"
}

nonisolated struct MeasurementPhoto: Codable, Sendable {
    let clientID: UUID
    let jpeg: Data

    init(clientID: UUID = UUID(), jpeg: Data) {
        self.clientID = clientID
        self.jpeg = jpeg
    }
}

nonisolated enum PrivateMeasurementDiagnostics {
    static func didCancel(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    static func failure(_ operation: String, _ error: Error) {
        guard !didCancel(error) else { return }
        let category: String
        if case let APIError.http(status, _, _) = error {
            category = "status=\(status)"
        } else if let error = error as? URLError {
            category = "network_code=\(error.code.rawValue)"
        } else if let error = error as? CocoaError {
            category = "file_code=\(error.code.rawValue)"
        } else {
            category = "type=\(String(describing: type(of: error)))"
        }
        Task { @MainActor in
            ActivityDiagnosticLog.error(.persistence, "private_measurement_failed operation=\(operation) \(category)")
        }
    }
}

/// A private app-support directory, never exported or included in device backups.
nonisolated enum PrivateMeasurementFiles {
    static func directory(owner: String) throws -> URL {
        let digest = SHA256.hash(data: Data(owner.utf8)).map { String(format: "%02x", $0) }.joined()
        return try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                           appropriateFor: nil, create: true)
            .appendingPathComponent("PrivateMeasurements-v1", isDirectory: true)
            .appendingPathComponent(digest, isDirectory: true)
    }

    static func deleteAccountData(_ account: ActivityAccountContext) async throws {
        try await Task.detached(priority: .utility) {
            try ActivityAccountBoundary.validate(account)
            do {
                try FileManager.default.removeItem(at: directory(owner: account.owner))
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // This account has no local measurement data.
            }
        }.value
    }

    static func write<Value: Encodable>(_ value: Value, to url: URL) throws {
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
    }
}
