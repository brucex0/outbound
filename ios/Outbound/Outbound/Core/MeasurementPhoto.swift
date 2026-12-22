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
    static func accountKey(_ owner: String) -> String {
        SHA256.hash(data: Data(owner.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func rootDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("PrivateMeasurements-v1", isDirectory: true)
    }

    static func directory(owner: String) throws -> URL {
        try rootDirectory().appendingPathComponent(accountKey(owner), isDirectory: true)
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


actor PrivateMeasurementAccountCleanup {
    static let shared = PrivateMeasurementAccountCleanup()
    nonisolated static let preferenceKey = "private_measurement_account_cleanup_v1"

    func deleteAccountData(_ account: ActivityAccountContext) {
        var pending = UserDefaults.standard.stringArray(forKey: Self.preferenceKey) ?? []
        let key = PrivateMeasurementFiles.accountKey(account.owner)
        if !pending.contains(key) { pending.append(key) }
        UserDefaults.standard.set(pending, forKey: Self.preferenceKey)
        retry()
    }

    func retry() {
        let pending = UserDefaults.standard.stringArray(forKey: Self.preferenceKey) ?? []
        guard !pending.isEmpty else { return }
        let remaining = pending.filter { key in
            guard key.count == 64, key.allSatisfy({ "0123456789abcdef".contains($0) }) else { return false }
            do {
                let directory = try PrivateMeasurementFiles.rootDirectory().appendingPathComponent(key, isDirectory: true)
                try FileManager.default.removeItem(at: directory)
                return false
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                return false
            } catch {
                PrivateMeasurementDiagnostics.failure("delete_account_measurements", error)
                return true
            }
        }
        UserDefaults.standard.set(remaining, forKey: Self.preferenceKey)
    }
}
