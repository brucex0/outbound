import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import Security
import UIKit

enum AuthenticationResolutionState: Equatable {
    case resolving
    case signedOut
    case authenticated
}

enum AuthenticationSessionOrigin: Equatable {
    case restored
    case server
}

@MainActor
final class AuthStore: ObservableObject {
    #if DEBUG
    enum TestPersona: String, CaseIterable, Identifiable {
        case newRunner = "New Runner", activeRunner = "Active Runner", socialRunner = "Social Runner"
        var id: String { rawValue }
        var apiValue: String { switch self { case .newRunner: "new"; case .activeRunner: "active"; case .socialRunner: "social" } }
    }
    #endif

    @Published var isAuthenticated = false
    @Published var isBusy = false
    @Published private(set) var isSigningIn = false
    @Published var authError: String?
    @Published var user: AuthenticatedUser?
    @Published var localSessionLabel: String?
    @Published private(set) var resolutionState: AuthenticationResolutionState = .resolving
    @Published private(set) var sessionOrigin: AuthenticationSessionOrigin?
    @Published private(set) var currentTermsVersion = PlainstrideLegal.currentTermsVersion
    private var appleCoordinator: AppleAuthorizationCoordinator?
    private let analyticsManager: AnalyticsManager?

    static var currentUserId: String? { cachedUserID }
    #if DEBUG
    static func activateRepositoryFixture(_ userID: String?) {
        guard ProcessInfo.processInfo.arguments.contains("-OutboundDebugActivityRepository") else { return }
        cachedUserID = userID
    }
    #endif
    private static var cachedUserID: String? {
        didSet {
            if let oldValue, oldValue != cachedUserID {
                FeedbackDiagnosticHistory.shared.clearForAccountChange()
                ActivityLaunchPreferenceStore.purgeSelectedRoute(owner: "account:" + oldValue)
            }
            ActivityAccountBoundary.activate(cachedUserID)
        }
    }
    var currentLoginLabel: String? { user?.email ?? user?.displayName ?? localSessionLabel }
    var connectedProviderLabels: [String] { user == nil ? [] : [String(localized: "Apple")] }
    var isAppleSignInAvailable: Bool { Self.hasAppleSignInEntitlement() }
    var isUsingDebugPersonas: Bool { ProcessInfo.processInfo.arguments.contains("-OutboundEnableDebugPersonas") }
    var requiresTermsAcceptance: Bool {
        guard let user else { return false }
        return (user.termsAcceptedVersion ?? 0) < currentTermsVersion
    }
    var startupResolutionKey: String {
        let state = switch resolutionState {
        case .resolving: "resolving"
        case .signedOut: "signed_out"
        case .authenticated: "authenticated"
        }
        return "\(state):\(user?.id ?? localSessionLabel ?? "local"):\(user?.termsAcceptedVersion ?? 0):\(currentTermsVersion)"
    }

    init(analyticsManager: AnalyticsManager? = nil) {
        self.analyticsManager = analyticsManager
        if ProcessInfo.processInfo.arguments.contains("-OutboundDisableAuthentication") || ProcessInfo.processInfo.arguments.contains("-OutboundDisableFirebase") {
            #if DEBUG && targetEnvironment(simulator)
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-OutboundUITestSeedData"),
               let flag = ["-OutboundUITestPlannerCacheAccount", "-OutboundUITestDirectWorkoutAccount"].first(where: arguments.contains),
               let index = arguments.firstIndex(of: flag) {
                let requested = arguments.dropFirst(index + 1).first
                let fallback = flag == "-OutboundUITestPlannerCacheAccount" ? "loop-cache-ui-fixture" : "fixture-edit-ui"
                let fixtureID = requested.flatMap { $0.isEmpty || $0.hasPrefix("-") ? nil : $0 } ?? fallback
                // Use one coherent synthetic identity for repository ownership,
                // onboarding and account-scoped services such as reminders.
                Self.cachedUserID = fixtureID
                user = AuthenticatedUser(id: fixtureID, username: "ui_fixture", displayName: "UI test session",
                    avatarUrl: nil, email: nil, onboardingCompleted: true, onboardingStatus: .completed,
                    termsAcceptedVersion: PlainstrideLegal.currentTermsVersion)
            }
            #endif
            isAuthenticated = true
            localSessionLabel = "UI test session"
            resolutionState = .authenticated
            sessionOrigin = .server
            return
        }
        Task { [weak self] in
            guard let session = await SessionCoordinator.shared.storedSession(), session.isRefreshUsable else {
                self?.resolutionState = .signedOut
                return
            }
            self?.apply(session, origin: .restored)
        }
        NotificationCenter.default.addObserver(forName: .outboundAuthenticationExpired, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.clearPresentation() }
        }
        NotificationCenter.default.addObserver(forName: .outboundAuthenticationSessionRecovered, object: nil, queue: .main) { [weak self] notification in
            guard let recovery = notification.object as? AuthenticationSessionRecovery else { return }
            Task {
                await self?.analyticsManager?.track(.init(
                    .authenticationSessionRecovered,
                    properties: [.result: .string(recovery.rawValue)]
                ))
            }
        }
    }

    func signInWithApple() async {
        await performAuthentication(isSignIn: true) {
            let credential = try await self.makeAppleCredential()
            let session = try await APIClient.shared.createAppleSession(credential.sessionRequest)
            try await SessionCoordinator.shared.replace(session)
            AppleProfileCache.remove(for: credential.userIdentifier)
            self.apply(session, origin: .server)
        }
    }

    #if DEBUG
    func signIn(as persona: TestPersona) async {
        guard isUsingDebugPersonas else { authError = String(localized: "Debug personas are unavailable in this build."); return }
        await performAuthentication(isSignIn: true) {
            let session = try await APIClient.shared.createDebugPersonaSession(.init(persona: persona.apiValue, deviceLabel: UIDevice.current.name))
            try await SessionCoordinator.shared.replace(session); self.apply(session, origin: .server)
        }
    }
    #endif

    func signOut() {
        let previousUserID = user?.id
        clearPresentation()
        let signedOutContext = ActivityAccountBoundary.current
        Task {
            let snapshot = await SessionCoordinator.shared.boundarySnapshot()
            guard snapshot.userID == previousUserID, signedOutContext == ActivityAccountBoundary.current else { return }
            let session = await SessionCoordinator.shared.storedSession()
            guard signedOutContext == ActivityAccountBoundary.current else { return }
            try? await APIClient.shared.logout(refreshToken: session?.refreshToken)
            guard signedOutContext == ActivityAccountBoundary.current else { return }
            await SessionCoordinator.shared.clear(expected: snapshot)
        }
    }

    func acceptCurrentTerms() async -> Bool {
        guard user != nil else { return false }
        isBusy = true
        authError = nil
        defer { isBusy = false }
        do {
            let acceptance = try await APIClient.shared.acceptTerms(version: currentTermsVersion)
            try await SessionCoordinator.shared.markTermsAccepted(version: acceptance.termsVersion)
            if let user {
                self.user = user.withTermsAccepted(version: acceptance.termsVersion)
            }
            return true
        } catch {
            authError = error.localizedDescription
            return false
        }
    }

    func deleteAccount() async {
        let context = ActivityAccountBoundary.current
        await ActivityAccountBoundary.$operation.withValue(context) {
            await performAuthentication {
                try ActivityAccountBoundary.validate(context)
                let session = await SessionCoordinator.shared.boundarySnapshot()
                let credential = try await self.makeAppleCredential()
                try ActivityAccountBoundary.validate(context)
                try await APIClient.shared.deleteMyAccount(.init(identityToken: credential.identityToken, authorizationCode: credential.authorizationCode, rawNonce: credential.rawNonce))
                try ActivityAccountBoundary.validate(context)
                try NutritionLogStore.deleteAccountData(context)
                do { try await PrivateMeasurementFiles.deleteAccountData(context) }
                catch { PrivateMeasurementDiagnostics.failure("delete_account_measurements", error) }
                try await ActivityPersistence.shared.deleteAll()
                try ActivityAccountBoundary.validate(context)
                guard await SessionCoordinator.shared.clear(expected: session) else { throw CancellationError() }
                // Preserve other accounts' retained planning/statistics caches.
                for key in UserDefaults.standard.dictionaryRepresentation().keys {
                    if ["personalization_profile_queue_v1", "personalization_readiness_queue_v1", "personalization_feedback_queue_v1"].contains(key) { continue }
                    if key.contains("account:") && !key.hasSuffix(context.owner) { continue }
                    if key.hasPrefix("statistics.monday-v1."), key != "statistics.monday-v1.\(session.userID ?? "")" { continue }
                    UserDefaults.standard.removeObject(forKey: key)
                }
                self.clearPresentation()
            }
        }
    }

    func handleOpenURL(_ url: URL) -> Bool { false }

    func applyProfileIdentity(username: String, displayName: String) {
        guard let user else { return }
        self.user = AuthenticatedUser(
            id: user.id,
            username: username,
            displayName: displayName,
            avatarUrl: user.avatarUrl,
            email: user.email,
            onboardingCompleted: user.onboardingCompleted,
            onboardingStatus: user.onboardingStatus,
            termsAcceptedVersion: user.termsAcceptedVersion
        )
    }

    func markOnboardingResolved(_ status: OnboardingStatus) {
        if let user { self.user = user.withOnboardingStatus(status) }
        Task { try? await SessionCoordinator.shared.markOnboardingResolved(status) }
    }

    func resolveOnboardingAsSkipped() async -> Bool {
        do {
            let response = try await APIClient.shared.skipOnboarding()
            markOnboardingResolved(response.onboardingStatus)
            return true
        } catch {
            authError = error.localizedDescription
            return false
        }
    }

    func reconcileOnboardingStatus() async -> OnboardingStatus? {
        do {
            let session = try await SessionCoordinator.shared.refreshStoredSession()
            apply(session, origin: .server)
            return session.user.resolvedOnboardingStatus
        } catch {
            return nil
        }
    }

    private func performAuthentication(isSignIn: Bool = false, _ operation: () async throws -> Void) async {
        isBusy = true
        isSigningIn = isSignIn
        authError = nil
        defer {
            isSigningIn = false
            isBusy = false
        }
        do { try await operation() }
        catch let error as ASAuthorizationError where error.code == .canceled { }
        catch { authError = error.localizedDescription }
    }
    private func apply(_ session: AuthSession, origin: AuthenticationSessionOrigin) {
        user = session.user
        currentTermsVersion = max(
            session.currentTermsVersion ?? 0,
            PlainstrideLegal.currentTermsVersion
        )
        Self.cachedUserID = session.user.id
        isAuthenticated = true
        localSessionLabel = nil
        sessionOrigin = origin
        resolutionState = .authenticated
    }

    private func clearPresentation() {
        let previousAccount = ActivityAccountBoundary.current
        user = nil
        Self.cachedUserID = nil
        Task {
            do { try await DiskLoopPlanningCache.shared.purge(previousAccount) }
            catch { ActivityDiagnosticLog.error(.sync, "route_cache_purge_failed category=\(ActivityDiagnosticLog.errorCategory(error))") }
        }
        isAuthenticated = false
        localSessionLabel = nil
        sessionOrigin = nil
        currentTermsVersion = PlainstrideLegal.currentTermsVersion
        resolutionState = .signedOut
    }
    private func makeAppleCredential() async throws -> AppleCredentialResult {
        let coordinator = AppleAuthorizationCoordinator(); appleCoordinator = coordinator
        defer { appleCoordinator = nil }; return try await coordinator.credential()
    }
    private static func hasAppleSignInEntitlement() -> Bool {
        #if APPLE_SIGN_IN_ENABLED
        true
        #else
        false
        #endif
    }
}

private enum AppleAuthorizationError: LocalizedError {
    case missingIdentityToken, invalidIdentityToken, missingNonce, missingAuthorizationCode, randomNonceGenerationFailed
    var errorDescription: String? { String(localized: "Apple sign-in could not be completed. Please try again.") }
}

private struct AppleCredentialResult {
    let identityToken: String; let authorizationCode: String; let rawNonce: String
    let userIdentifier: String; let givenName: String?; let familyName: String?
    var sessionRequest: AppleSessionRequest { .init(identityToken: identityToken, authorizationCode: authorizationCode, rawNonce: rawNonce,
        givenName: givenName, familyName: familyName, deviceLabel: UIDevice.current.name) }
}

private final class AppleAuthorizationCoordinator: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<AppleCredentialResult, Error>?; private var nonce: String?
    func credential() async throws -> AppleCredentialResult { try await withCheckedThrowingContinuation { continuation in
        self.continuation = continuation
        do { let nonce = try Self.randomNonce(); self.nonce = nonce; let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = [.fullName, .email]; request.nonce = Self.sha256(nonce)
            let controller = ASAuthorizationController(authorizationRequests: [request]); controller.delegate = self
            controller.presentationContextProvider = self; controller.performRequests()
        } catch { resume(error) }
    }}
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let value = authorization.credential as? ASAuthorizationAppleIDCredential,
              let nonce, let tokenData = value.identityToken, let token = String(data: tokenData, encoding: .utf8),
              let codeData = value.authorizationCode, let code = String(data: codeData, encoding: .utf8) else { resume(AppleAuthorizationError.invalidIdentityToken); return }
        let receivedProfile = AppleProfileCache.Profile(givenName: value.fullName?.givenName, familyName: value.fullName?.familyName)
        if receivedProfile.hasName { try? AppleProfileCache.save(receivedProfile, for: value.user) }
        let profile = receivedProfile.hasName ? receivedProfile : (AppleProfileCache.load(for: value.user) ?? receivedProfile)
        continuation?.resume(returning: .init(identityToken: token, authorizationCode: code, rawNonce: nonce,
            userIdentifier: value.user, givenName: profile.givenName, familyName: profile.familyName)); continuation = nil; self.nonce = nil
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) { resume(error) }
    private func resume(_ error: Error) { continuation?.resume(throwing: error); continuation = nil; nonce = nil }
    private static func sha256(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() }
    private static func randomNonce(length: Int = 32) throws -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._"); var result = ""
        while result.count < length { var byte: UInt8 = 0; guard SecRandomCopyBytes(kSecRandomDefault, 1, &byte) == errSecSuccess else { throw AppleAuthorizationError.randomNonceGenerationFailed }; if byte < chars.count { result.append(chars[Int(byte)]) } }
        return result
    }
}

private enum AppleProfileCache {
    struct Profile: Codable {
        let givenName: String?; let familyName: String?
        var hasName: Bool { givenName?.isEmpty == false || familyName?.isEmpty == false }
    }

    private static let service = "run.plainstride.apple-profile"
    private static func query(for userIdentifier: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: userIdentifier]
    }
    static func load(for userIdentifier: String) -> Profile? {
        var query = query(for: userIdentifier)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Profile.self, from: data)
    }
    static func save(_ profile: Profile, for userIdentifier: String) throws {
        let data = try JSONEncoder().encode(profile)
        let base = query(for: userIdentifier)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = base; attributes.forEach { item[$0.key] = $0.value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return }
        }
    }
    static func remove(for userIdentifier: String) { SecItemDelete(query(for: userIdentifier) as CFDictionary) }
}
