import Combine
import Foundation
import OSLog

@MainActor
final class MusicStore: ObservableObject {
    private static let logger = Logger(subsystem: "plainstride.outbound", category: "MusicStore")

    @Published private(set) var snapshot: MusicConnectionSnapshot
    @Published private(set) var quickPicks: [MusicQuickPick] = []
    @Published private(set) var playback: MusicPlaybackSnapshot
    @Published private(set) var searchResultsByCategory: [MusicSearchCategory: [MusicSearchResult]] = [:]
    @Published private(set) var selectedCustomItems: [MusicSearchResult] = []
    @Published private(set) var isMusicDisabled: Bool
    @Published private(set) var searchingCategories: Set<MusicSearchCategory> = []
    @Published var repeatsQueue: Bool {
        didSet { defaults.set(repeatsQueue, forKey: repeatsQueueKey) }
    }
    @Published var shufflesQueue: Bool {
        didSet { defaults.set(shufflesQueue, forKey: shufflesQueueKey) }
    }
    @Published var selectedQuickPickID: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLoadingQuickPicks = false
    @Published private(set) var isStartingPlayback = false
    @Published private(set) var lastErrorMessage: String?

    private enum FailedOperation: Hashable { case connection, quickPicks, search(MusicSearchCategory), playback }
    @Published private var failedOperations: Set<FailedOperation> = []
    @Published private var hasCheckedConnection = false
    @Published private var hasConfirmedPlaybackAccess = false

    var needsAttention: Bool {
        guard !isMusicDisabled else { return false }
        if playback.isPlaying { return failedOperations.contains(.playback) }
        if !failedOperations.isEmpty { return true }
        let hasSelection = selectedQuickPickID != nil || !selectedCustomItems.isEmpty
        return hasSelection && hasCheckedConnection && !hasConfirmedPlaybackAccess && (
            snapshot.connectionState == .denied || snapshot.connectionState == .unavailable ||
            (isConnected && !snapshot.canPlayCatalogContent)
        )
    }

    var shouldShowPlaybackControls: Bool {
        playback.hasActiveQueue || (needsAttention && (selectedQuickPickID != nil || !selectedCustomItems.isEmpty))
    }

    var playbackForControls: MusicPlaybackSnapshot? {
        guard shouldShowPlaybackControls else { return nil }
        guard !playback.hasActiveQueue else { return playback }
        let pick = selectedQuickPick ?? activeWorkoutQuickPick
        let item = selectedCustomItems.first
        return MusicPlaybackSnapshot(
            title: item?.title ?? pick?.title ?? String(localized: "record.setup.music", defaultValue: "Music"),
            subtitle: item?.subtitle ?? pick?.subtitle ?? "",
            isPlaying: playback.isPlaying,
            hasActiveQueue: false
        )
    }

    private func recordSuccessfulPlayback() {
        hasConfirmedPlaybackAccess = true
        failedOperations.remove(.playback)
        failedOperations.remove(.connection)
        failedOperations = failedOperations.filter { operation in
            if case .search = operation { return false }
            return true
        }
    }

    private let service: any MusicService
    private let defaults: UserDefaults
    private let selectedQuickPickKey = "music_selected_quick_pick_v1"
    private let selectedCustomItemsKey = "music_selected_custom_items_v1"
    private let musicDisabledKey = "music_disabled_v1"
    private let repeatsQueueKey = "music_repeats_queue_v1"
    private let shufflesQueueKey = "music_shuffles_queue_v1"
    private let workoutPlaybackOwnedKey = "music_workout_playback_owned_v1"
    private let workoutPlaybackShouldResumeKey = "music_workout_playback_should_resume_v1"
    private let workoutQuickPickKey = "music_workout_quick_pick_v1"
    private var workoutPlaybackGeneration = 0
    private var pendingWorkoutPlayback = false
    private var startedPlaybackForWorkout = false
    private var shouldResumeWorkoutPlayback = false
    private var activeWorkoutQuickPick: MusicQuickPick?
    private var didAttemptRecoveredWorkoutPlayback = false
    private var didChooseMusicForCurrentSetup = false

    init(
        service: (any MusicService)? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.service = service ?? MusicServiceFactory.makeDefault()
        self.defaults = defaults
        repeatsQueue = defaults.object(forKey: repeatsQueueKey) as? Bool ?? true
        shufflesQueue = defaults.object(forKey: shufflesQueueKey) as? Bool ?? false
        snapshot = self.service.currentSnapshot
        playback = self.service.currentPlayback
        isMusicDisabled = defaults.bool(forKey: musicDisabledKey)
        selectedQuickPickID = isMusicDisabled ? nil : defaults.string(forKey: selectedQuickPickKey)
        selectedCustomItems = Self.decode(
            [MusicSearchResult].self,
            from: defaults.data(forKey: selectedCustomItemsKey)
        ) ?? []
        startedPlaybackForWorkout = defaults.bool(forKey: workoutPlaybackOwnedKey)
        shouldResumeWorkoutPlayback = defaults.bool(forKey: workoutPlaybackShouldResumeKey)
        activeWorkoutQuickPick = Self.decode(
            MusicQuickPick.self,
            from: defaults.data(forKey: workoutQuickPickKey)
        )
        self.service.setPlaybackUpdateHandler { [weak self] playback in
            self?.receivePlaybackUpdate(playback)
        }
    }

    var isConnected: Bool {
        snapshot.connectionState == .connected
    }

    var canConnect: Bool {
        snapshot.connectionState == .notConnected || snapshot.connectionState == .denied
    }

    var canShowQuickPicks: Bool {
        isConnected
    }

    var needsPlaybackSetup: Bool {
        isConnected && !snapshot.canPlayCatalogContent
    }

    var selectedQuickPick: MusicQuickPick? {
        quickPicks.first(where: { $0.id == selectedQuickPickID })
    }

    var isSearching: Bool { !searchingCategories.isEmpty }

    func searchResults(for category: MusicSearchCategory) -> [MusicSearchResult] {
        searchResultsByCategory[category] ?? []
    }

    func isSearching(_ category: MusicSearchCategory) -> Bool {
        searchingCategories.contains(category)
    }

    var hasDeveloperTokenError: Bool {
        guard let lastErrorMessage else { return false }
        let normalized = lastErrorMessage.lowercased()
        return normalized.contains("musickit developer token") || normalized.contains("setup is incomplete")
    }

    var musicSummaryLine: String {
        if playback.isPlaying {
            return "\(playback.title) • \(playback.subtitle)"
        }
        if hasDeveloperTokenError {
            return "Music is unavailable in this build right now."
        }
        if let selectedQuickPick {
            return "Queued: \(selectedQuickPick.title)"
        }
        if isConnected {
            if needsPlaybackSetup {
                return "Pick a mix now. Playback may still fail until Apple Music playback access is fully available."
            }
            return "Pick a mix for this run."
        }
        return snapshot.statusDetail
    }

    var troubleshootingLine: String? {
        guard !hasDeveloperTokenError else { return nil }
        guard needsPlaybackSetup else { return nil }
        return String(localized: "music.error.account")
    }

    var musicKitSetupBannerText: String? {
        nil
    }

    var primaryActionTitle: String {
        if isRefreshing || isLoadingQuickPicks || isStartingPlayback {
            return "Working..."
        }
        if canShowQuickPicks {
            return quickPicks.isEmpty ? "Load workout mixes" : "Refresh mixes"
        }
        return "Connect Apple Music"
    }

    var isPrimaryActionEnabled: Bool {
        !(isRefreshing || isLoadingQuickPicks || isStartingPlayback || snapshot.connectionState == .connecting)
    }

    func refresh() async {
        Self.logger.info("Refresh music store state.")
        isRefreshing = true
        defer { isRefreshing = false }

        snapshot = await service.refreshSnapshot()
        hasCheckedConnection = true
        hasConfirmedPlaybackAccess = snapshot.canPlayCatalogContent
        if snapshot.canPlayCatalogContent { failedOperations.remove(.connection) }
        playback = await service.refreshPlayback()
        if isConnected {
            await loadQuickPicks()
        } else {
            quickPicks = []
        }
    }

    func connectAppleMusic() async {
        Self.logger.info("Connect Apple Music requested from UI.")
        lastErrorMessage = nil
        snapshot = snapshot.with(connectionState: .connecting)
        do {
            snapshot = try await service.connect()
            hasCheckedConnection = true
            hasConfirmedPlaybackAccess = snapshot.canPlayCatalogContent
            if isConnected { failedOperations.remove(.connection) }
            else { failedOperations.insert(.connection) }
            playback = await service.refreshPlayback()
            if isConnected {
                await loadQuickPicks()
            }
        } catch {
            Self.logger.error("Connect Apple Music failed. \(self.describe(error), privacy: .public)")
            snapshot = await service.refreshSnapshot()
            hasCheckedConnection = true
            hasConfirmedPlaybackAccess = snapshot.canPlayCatalogContent
            failedOperations.insert(.connection)
            lastErrorMessage = error.localizedDescription
        }
    }

    func loadQuickPicks() async {
        guard isConnected else { return }
        Self.logger.info("Load Apple Music quick picks.")
        isLoadingQuickPicks = true
        defer { isLoadingQuickPicks = false }

        do {
            quickPicks = try await service.loadQuickPicks()
            failedOperations.remove(.quickPicks)
            if selectedQuickPick == nil, selectedCustomItems.isEmpty, !isMusicDisabled {
                selectedQuickPickID = quickPicks.first?.id
            }
            persistSelectedQuickPick()
        } catch {
            Self.logger.error("Load Apple Music quick picks failed. \(self.describe(error), privacy: .public)")
            failedOperations.insert(.quickPicks)
            lastErrorMessage = error.localizedDescription
            quickPicks = []
        }
    }

    func selectQuickPick(_ quickPick: MusicQuickPick) {
        Self.logger.info("Selected music quick pick. quickPickID=\(quickPick.id, privacy: .public)")
        selectedQuickPickID = quickPick.id
        selectedCustomItems = []
        isMusicDisabled = false
        didChooseMusicForCurrentSetup = true
        persistMusicDisabled()
        persistSelectedQuickPick()
        persistSelectedCustomItems()
    }

    func disableMusic() {
        workoutPlaybackGeneration += 1
        Self.logger.info("Music disabled from workout setup.")
        selectedQuickPickID = nil
        selectedCustomItems = []
        isMusicDisabled = true
        failedOperations.removeAll()
        lastErrorMessage = nil
        didChooseMusicForCurrentSetup = true
        pendingWorkoutPlayback = false
        clearWorkoutPlaybackRecoveryState()
        if isStartingPlayback {
            // Invalidate a queue still being prepared before it can start.
            Task { @MainActor [service] in _ = await service.stop() }
        }
        persistMusicDisabled()
        persistSelectedQuickPick()
        persistSelectedCustomItems()
    }

    var persistedPreferences: MusicPreferencesSnapshot {
        MusicPreferencesSnapshot(
            selectedQuickPickId: selectedQuickPickID,
            selectedCustomItems: selectedCustomItems,
            isDisabled: isMusicDisabled,
            repeatsQueue: repeatsQueue,
            shufflesQueue: shufflesQueue
        )
    }

    func applySyncedPreferences(_ preferences: MusicPreferencesSnapshot) {
        selectedQuickPickID = preferences.isDisabled ? nil : preferences.selectedQuickPickId
        selectedCustomItems = preferences.isDisabled ? [] : preferences.selectedCustomItems
        isMusicDisabled = preferences.isDisabled
        repeatsQueue = preferences.repeatsQueue
        shufflesQueue = preferences.shufflesQueue
        persistMusicDisabled()
        persistSelectedQuickPick()
        persistSelectedCustomItems()
    }

    func applyWorkoutSuggestion(title: String, detail: String, sport: SportType) {
        guard !didChooseMusicForCurrentSetup, !isMusicDisabled, !quickPicks.isEmpty else { return }
        let text = "\(title) \(detail)".lowercased()
        let preferredID: String
        if text.contains("easy") || text.contains("recovery") || text.contains("walk") {
            preferredID = "outbound-recovery"
        } else if text.contains("tempo") || text.contains("threshold") || text.contains("interval") || text.contains("speed") {
            preferredID = "outbound-electronic"
        } else {
            preferredID = sport == .bike ? "outbound-electronic" : "outbound-upbeat"
        }
        if let suggestion = quickPicks.first(where: { $0.id == preferredID }) {
            selectedQuickPickID = suggestion.id
            persistSelectedQuickPick()
        }
    }

    func searchCatalog(_ term: String, category: MusicSearchCategory) async {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { searchResultsByCategory[category] = []; return }
        searchingCategories.insert(category)
        defer { searchingCategories.remove(category) }
        do {
            searchResultsByCategory[category] = try await service.search(term: trimmed, category: category)
            failedOperations.remove(.search(category))
        } catch {
            Self.logger.error("Search Apple Music failed. \(self.describe(error), privacy: .public)")
            failedOperations.insert(.search(category))
            lastErrorMessage = error.localizedDescription
            searchResultsByCategory[category] = []
        }
    }

    func preloadCatalog(_ term: String) async {
        async let songs: Void = searchCatalog(term, category: .songs)
        async let albums: Void = searchCatalog(term, category: .albums)
        async let playlists: Void = searchCatalog(term, category: .playlists)
        _ = await (songs, albums, playlists)
    }

    func toggleCustomSelection(_ item: MusicSearchResult) {
        if item.category != .songs {
            selectedCustomItems = selectedCustomItems == [item] ? [] : [item]
        } else if let index = selectedCustomItems.firstIndex(of: item) {
            selectedCustomItems.remove(at: index)
        } else {
            if selectedCustomItems.first?.category != .songs { selectedCustomItems = [] }
            selectedCustomItems.append(item)
        }
        if !selectedCustomItems.isEmpty {
            selectedQuickPickID = nil
            isMusicDisabled = false
            didChooseMusicForCurrentSetup = true
            persistMusicDisabled()
            persistSelectedQuickPick()
        }
        persistSelectedCustomItems()
    }

    func beginWorkoutPlaybackIfNeeded() async {
        guard isConnected, !isMusicDisabled, !isStartingPlayback else { return }
        guard selectedQuickPick != nil || !selectedCustomItems.isEmpty else { return }
        activeWorkoutQuickPick = selectedQuickPick
        pendingWorkoutPlayback = true
        isStartingPlayback = true
        defer { isStartingPlayback = false }
        lastErrorMessage = nil

        do {
            if selectedCustomItems.isEmpty, let selectedQuickPick {
                Self.logger.info("Begin workout playback. quickPickID=\(selectedQuickPick.id, privacy: .public)")
                playback = try await service.play(
                    quickPick: selectedQuickPick,
                    repeatAll: repeatsQueue,
                    shuffle: shufflesQueue
                )
            } else {
                playback = try await service.play(selection: selectedCustomItems, repeatAll: repeatsQueue, shuffle: shufflesQueue)
            }
            if playback.isPlaying { recordSuccessfulPlayback() }
            pendingWorkoutPlayback = !playback.hasActiveQueue
            startedPlaybackForWorkout = playback.hasActiveQueue
            shouldResumeWorkoutPlayback = playback.isPlaying
            persistWorkoutPlaybackRecoveryState()
        } catch is CancellationError {
            // Leaving this flow is normal; preserve the selection for an explicit retry.
            return
        } catch {
            failedOperations.insert(.playback)
            Self.logger.error("Begin workout playback failed. \(self.describe(error), privacy: .public)")
            lastErrorMessage = error.localizedDescription
            playback = await service.refreshPlayback()
            startedPlaybackForWorkout = false
            shouldResumeWorkoutPlayback = false
            persistWorkoutPlaybackRecoveryState()
        }
    }

    func resumeRecoveredWorkoutPlaybackIfNeeded() async -> WorkoutMusicRecoveryOutcome? {
        guard startedPlaybackForWorkout,
              shouldResumeWorkoutPlayback,
              !didAttemptRecoveredWorkoutPlayback
        else { return nil }

        let generation = workoutPlaybackGeneration
        didAttemptRecoveredWorkoutPlayback = true
        isStartingPlayback = true
        defer { isStartingPlayback = false }
        lastErrorMessage = nil
        Self.logger.info("Recover workout music after interrupted activity resumed.")

        let refreshedSnapshot = await service.refreshSnapshot()
        guard generation == workoutPlaybackGeneration else { return nil }
        snapshot = refreshedSnapshot
        hasCheckedConnection = true
        hasConfirmedPlaybackAccess = snapshot.canPlayCatalogContent
        guard isConnected else {
            lastErrorMessage = snapshot.statusDetail
            pendingWorkoutPlayback = true
            return .failed
        }

        let refreshedPlayback = await service.refreshPlayback()
        guard generation == workoutPlaybackGeneration else { return nil }
        playback = refreshedPlayback
        if playback.isPlaying {
            recordSuccessfulPlayback()
            pendingWorkoutPlayback = false
            return .alreadyPlaying
        }

        do {
            let outcome: WorkoutMusicRecoveryOutcome
            let recoveredPlayback: MusicPlaybackSnapshot
            if playback.hasActiveQueue {
                recoveredPlayback = try await service.resume()
                outcome = .resumedExistingQueue
            } else {
                if quickPicks.isEmpty {
                    await loadQuickPicks()
                    guard generation == workoutPlaybackGeneration else { return nil }
                }
                let quickPick = selectedQuickPick ?? activeWorkoutQuickPick
                if selectedCustomItems.isEmpty, let quickPick {
                    recoveredPlayback = try await service.play(
                        quickPick: quickPick,
                        repeatAll: repeatsQueue,
                        shuffle: shufflesQueue
                    )
                } else if !selectedCustomItems.isEmpty {
                    recoveredPlayback = try await service.play(
                        selection: selectedCustomItems,
                        repeatAll: repeatsQueue,
                        shuffle: shufflesQueue
                    )
                } else {
                    lastErrorMessage = snapshot.statusDetail
                    pendingWorkoutPlayback = true
                    return .failed
                }
                outcome = .rebuiltSelection
            }

            guard generation == workoutPlaybackGeneration else { return nil }
            playback = recoveredPlayback
            guard playback.isPlaying else {
                pendingWorkoutPlayback = true
                return .failed
            }
            recordSuccessfulPlayback()
            pendingWorkoutPlayback = false
            startedPlaybackForWorkout = true
            shouldResumeWorkoutPlayback = true
            persistWorkoutPlaybackRecoveryState()
            return outcome
        } catch is CancellationError {
            return nil
        } catch {
            guard generation == workoutPlaybackGeneration else { return nil }
            failedOperations.insert(.playback)
            Self.logger.error("Recover workout playback failed. \(self.describe(error), privacy: .public)")
            lastErrorMessage = error.localizedDescription
            let refreshedPlayback = await service.refreshPlayback()
            guard generation == workoutPlaybackGeneration else { return nil }
            playback = refreshedPlayback
            pendingWorkoutPlayback = true
            return .failed
        }
    }

    func togglePlayback() async {
        guard !isStartingPlayback else { return }
        if !playback.isPlaying, pendingWorkoutPlayback || !playback.hasActiveQueue,
           selectedQuickPick != nil || !selectedCustomItems.isEmpty {
            await beginWorkoutPlaybackIfNeeded()
            return
        }
        isStartingPlayback = true
        defer { isStartingPlayback = false }
        Self.logger.info("Toggle music playback. currentlyPlaying=\(self.playback.isPlaying)")
        lastErrorMessage = nil
        do {
            if playback.isPlaying {
                playback = await service.pause()
            } else {
                playback = try await service.resume()
            }
            if playback.isPlaying { recordSuccessfulPlayback() }
            if startedPlaybackForWorkout {
                shouldResumeWorkoutPlayback = playback.isPlaying
                persistWorkoutPlaybackRecoveryState()
            }
        } catch is CancellationError {
            return
        } catch {
            failedOperations.insert(.playback)
            Self.logger.error("Toggle music playback failed. \(self.describe(error), privacy: .public)")
            lastErrorMessage = error.localizedDescription
            playback = await service.refreshPlayback()
        }
    }

    private func receivePlaybackUpdate(_ updatedPlayback: MusicPlaybackSnapshot) {
        playback = updatedPlayback
        if updatedPlayback.isPlaying { recordSuccessfulPlayback() }
        if startedPlaybackForWorkout {
            shouldResumeWorkoutPlayback = updatedPlayback.isPlaying
            persistWorkoutPlaybackRecoveryState()
        }
    }

    func skipToNext() async {
        guard !isStartingPlayback else { return }
        isStartingPlayback = true
        defer { isStartingPlayback = false }
        Self.logger.info("Skip to next music track.")
        lastErrorMessage = nil
        do {
            playback = try await service.skipToNext()
            if playback.isPlaying { recordSuccessfulPlayback() }
            if startedPlaybackForWorkout {
                shouldResumeWorkoutPlayback = playback.isPlaying
                persistWorkoutPlaybackRecoveryState()
            }
        } catch is CancellationError {
            return
        } catch {
            failedOperations.insert(.playback)
            Self.logger.error("Skip music track failed. \(self.describe(error), privacy: .public)")
            lastErrorMessage = error.localizedDescription
            playback = await service.refreshPlayback()
        }
    }

    func handleGuideSpeechEvent(_ event: GuideSpeechEvent) async {
        Self.logger.info("Handle guide speech event. event=\(String(describing: event), privacy: .public)")
        playback = await service.handleGuideSpeechEvent(event)
    }

    func retryPendingWorkoutPlaybackIfNeeded() async {
        guard pendingWorkoutPlayback, !isStartingPlayback else { return }
        Self.logger.info("Retry pending workout playback.")
        await beginWorkoutPlaybackIfNeeded()
    }

    func endWorkoutPlaybackIfNeeded() async {
        workoutPlaybackGeneration += 1
        pendingWorkoutPlayback = false
        if isStartingPlayback {
            clearWorkoutPlaybackRecoveryState()
            playback = await service.stop()
            return
        }
        guard startedPlaybackForWorkout else {
            clearWorkoutPlaybackRecoveryState()
            return
        }
        clearWorkoutPlaybackRecoveryState()
        playback = await service.stop()
    }

    func performPrimaryAction() async {
        Self.logger.info(
            "Perform music primary action. isConnected=\(self.isConnected) canShowQuickPicks=\(self.canShowQuickPicks) needsPlaybackSetup=\(self.needsPlaybackSetup) action=\(self.primaryActionTitle, privacy: .public)"
        )
        if isConnected {
            await loadQuickPicks()
        } else {
            await connectAppleMusic()
        }
    }

    private func persistSelectedQuickPick() {
        defaults.set(selectedQuickPickID, forKey: selectedQuickPickKey)
    }

    private func persistSelectedCustomItems() {
        defaults.set(try? JSONEncoder().encode(selectedCustomItems), forKey: selectedCustomItemsKey)
    }

    private func persistMusicDisabled() {
        defaults.set(isMusicDisabled, forKey: musicDisabledKey)
    }

    private func persistWorkoutPlaybackRecoveryState() {
        defaults.set(startedPlaybackForWorkout, forKey: workoutPlaybackOwnedKey)
        defaults.set(shouldResumeWorkoutPlayback, forKey: workoutPlaybackShouldResumeKey)
        defaults.set(try? JSONEncoder().encode(activeWorkoutQuickPick), forKey: workoutQuickPickKey)
    }

    private func clearWorkoutPlaybackRecoveryState() {
        startedPlaybackForWorkout = false
        shouldResumeWorkoutPlayback = false
        activeWorkoutQuickPick = nil
        defaults.removeObject(forKey: workoutPlaybackOwnedKey)
        defaults.removeObject(forKey: workoutPlaybackShouldResumeKey)
        defaults.removeObject(forKey: workoutQuickPickKey)
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, from data: Data?) -> Value? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func describe(_ error: Error) -> String {
        let nsError = error as NSError
        var details = "error=\(nsError.domain)(\(nsError.code))"
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            details += " underlying=\(underlying.domain)(\(underlying.code))"
        }
        return details
    }
}

struct MusicPreferencesSnapshot: Codable, Equatable {
    let selectedQuickPickId: String?
    let selectedCustomItems: [MusicSearchResult]
    let isDisabled: Bool
    let repeatsQueue: Bool
    let shufflesQueue: Bool
}

enum MusicConnectionState: Equatable {
    case unavailable
    case notConnected
    case connecting
    case connected
    case denied
}

struct MusicConnectionSnapshot: Equatable {
    let providerName: String
    let connectionState: MusicConnectionState
    let statusTitle: String
    let statusDetail: String
    let canPlayCatalogContent: Bool

    func with(connectionState: MusicConnectionState) -> MusicConnectionSnapshot {
        MusicConnectionSnapshot(
            providerName: providerName,
            connectionState: connectionState,
            statusTitle: statusTitle,
            statusDetail: statusDetail,
            canPlayCatalogContent: canPlayCatalogContent
        )
    }
}

struct MusicPlaybackSnapshot: Equatable {
    let title: String
    let subtitle: String
    let isPlaying: Bool
    let hasActiveQueue: Bool

    static let empty = MusicPlaybackSnapshot(
        title: "No music selected",
        subtitle: "Pick a mix before you start.",
        isPlaying: false,
        hasActiveQueue: false
    )
}

struct MusicQuickPick: Identifiable, Codable, Equatable, Hashable {
    enum Kind: String, Codable, Hashable {
        case continueCurrent
        case searchSongs
    }

    let id: String
    let title: String
    let subtitle: String
    let symbolName: String
    let kind: Kind
    let query: String?
}

enum MusicSearchCategory: String, Codable, CaseIterable, Identifiable {
    case songs
    case albums
    case playlists
    var id: String { rawValue }
}

struct MusicSearchResult: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let category: MusicSearchCategory
}

enum WorkoutMusicRecoveryOutcome {
    case alreadyPlaying
    case resumedExistingQueue
    case rebuiltSelection
    case failed
}

@MainActor
protocol MusicService: AnyObject {
    var currentSnapshot: MusicConnectionSnapshot { get }
    var currentPlayback: MusicPlaybackSnapshot { get }

    func setPlaybackUpdateHandler(_ handler: @escaping @MainActor (MusicPlaybackSnapshot) -> Void)

    func refreshSnapshot() async -> MusicConnectionSnapshot
    func connect() async throws -> MusicConnectionSnapshot
    func loadQuickPicks() async throws -> [MusicQuickPick]
    func search(term: String, category: MusicSearchCategory) async throws -> [MusicSearchResult]
    func play(quickPick: MusicQuickPick, repeatAll: Bool, shuffle: Bool) async throws -> MusicPlaybackSnapshot
    func play(selection: [MusicSearchResult], repeatAll: Bool, shuffle: Bool) async throws -> MusicPlaybackSnapshot
    func pause() async -> MusicPlaybackSnapshot
    func stop() async -> MusicPlaybackSnapshot
    func resume() async throws -> MusicPlaybackSnapshot
    func skipToNext() async throws -> MusicPlaybackSnapshot
    func refreshPlayback() async -> MusicPlaybackSnapshot
    func handleGuideSpeechEvent(_ event: GuideSpeechEvent) async -> MusicPlaybackSnapshot
}

enum MusicServiceFactory {
    @MainActor
    static func makeDefault() -> any MusicService {
        if shouldUseMockMusic {
            return MockMusicService()
        }
        return AppleMusicService()
    }

    private static var shouldUseMockMusic: Bool {
        let processInfo = ProcessInfo.processInfo
        return processInfo.arguments.contains("-OutboundUseMockMusic")
            || processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}
