import Foundation
import CryptoKit

nonisolated struct PublicPlanCatalogResponse: Codable, Equatable, Sendable {
    let contractVersion: Int
    let catalogVersion: String
    let tuningPolicy: String
    let locale: String
    let generatedAt: String
    let recommendations: [TrainingPlanRecommendation]

    func validate(locale: String) throws {
        guard contractVersion == 1, self.locale == locale, !catalogVersion.isEmpty, !tuningPolicy.isEmpty,
              Set(recommendations.map { $0.template.id }).count == recommendations.count,
              recommendations.allSatisfy({ !$0.id.isEmpty && !$0.template.id.isEmpty && $0.selectionSource == "public_catalog" && $0.catalogVersion == catalogVersion && $0.sessionsPerWeek > 0 && $0.durationWeeks > 0 }) else {
            throw PublicPlanCatalogError.invalidResponse
        }
    }
}

nonisolated enum PublicPlanCatalogError: Error { case invalidResponse }

/// Disk and full-catalog serialization stay off the UI executor. No bundled fallback.
actor PublicPlanCatalogCache {
    static let shared = PublicPlanCatalogCache()

    private func file(owner: String, locale: String) throws -> URL {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("public-plan-catalog-v1", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = SHA256.hash(data: Data((owner + ":" + locale).utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(key).appendingPathExtension("json")
    }

    func load(owner: String, locale: String) async -> PublicPlanCatalogResponse? {
        do {
            let url = try file(owner: owner, locale: locale)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let response = try JSONDecoder().decode(PublicPlanCatalogResponse.self, from: Data(contentsOf: url))
            try response.validate(locale: locale)
            return response
        } catch {
            await MainActor.run { ActivityDiagnosticLog.error(.persistence, "Public plan catalog cache load failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
            return nil
        }
    }

    func save(_ response: PublicPlanCatalogResponse, owner: String, locale: String) async {
        do {
            try JSONEncoder().encode(response).write(to: file(owner: owner, locale: locale), options: .atomic)
        } catch {
            await MainActor.run { ActivityDiagnosticLog.error(.persistence, "Public plan catalog cache save failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
        }
    }
}
