import Foundation

enum UserAvatarPersistence {
    private static let keyPrefix = "cached_user_avatar_url_v1_"

    static func url(for userID: String?) -> String? {
        guard let userID else { return nil }
        let value = UserDefaults.standard.string(forKey: keyPrefix + userID)
        return value?.isEmpty == false ? value : nil
    }

    static func resolvedURL(for userID: String?, fallback: String?) -> String? {
        guard let userID else { return nil }
        guard UserDefaults.standard.object(forKey: keyPrefix + userID) != nil else { return fallback }
        return url(for: userID)
    }

    static func save(_ url: String?, for userID: String?) {
        guard let userID else { return }
        UserDefaults.standard.set(url ?? "", forKey: keyPrefix + userID)
    }
}
