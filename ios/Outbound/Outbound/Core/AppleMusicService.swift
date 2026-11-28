import Combine
import Foundation
import MusicKit
import OSLog

@MainActor
final class AppleMusicService: MusicService {
    private static let logger = Logger(subsystem: "plainstride.outbound", category: "AppleMusic")

    private let player = ApplicationMusicPlayer.shared
    private var currentQuickPick: MusicQuickPick?
    private var currentSelection: [MusicSearchResult] = []
    private var queuedSongs: MusicItemCollection<Song>?
    private var lastKnownIsPlaying = false
    private var hasPreparedQueue = false
    private var hasStartedCurrentQueue = false
    private var playbackGeneration = 0
    private var playbackUpdateHandler: (@MainActor (MusicPlaybackSnapshot) -> Void)?
    private var playbackObservers: Set<AnyCancellable> = []

    init() {
        player.state.objectWillChange
            .sink { [weak self] in
                self?.publishPlaybackUpdateAfterStateChange()
            }
            .store(in: &playbackObservers)

        player.queue.objectWillChange
            .sink { [weak self] in
                self?.publishPlaybackUpdateAfterStateChange()
            }
            .store(in: &playbackObservers)
    }

    var currentSnapshot: MusicConnectionSnapshot {
        makeSnapshot(
            status: MusicAuthorization.currentStatus,
            canPlayCatalogContent: false
        )
    }

    var currentPlayback: MusicPlaybackSnapshot {
        playbackSnapshot()
    }

    func setPlaybackUpdateHandler(_ handler: @escaping @MainActor (MusicPlaybackSnapshot) -> Void) {
        playbackUpdateHandler = handler
    }

    func refreshSnapshot() async -> MusicConnectionSnapshot {
        let status = MusicAuthorization.currentStatus
        let canPlayCatalogContent = await fetchCanPlayCatalogContent(status: status)
        Self.logger.info(
            "Refresh Apple Music snapshot. authStatus=\(String(describing: status), privacy: .public) canPlayCatalogContent=\(canPlayCatalogContent)"
        )
        return makeSnapshot(status: status, canPlayCatalogContent: canPlayCatalogContent)
    }

    func connect() async throws -> MusicConnectionSnapshot {
        let status = await MusicAuthorization.request()
        let canPlayCatalogContent = await fetchCanPlayCatalogContent(status: status)
        Self.logger.info(
            "Apple Music connect completed. authStatus=\(String(describing: status), privacy: .public) canPlayCatalogContent=\(canPlayCatalogContent)"
        )
        return makeSnapshot(status: status, canPlayCatalogContent: canPlayCatalogContent)
    }

    func loadQuickPicks() async throws -> [MusicQuickPick] {
        var picks: [MusicQuickPick] = []
        if hasStartedCurrentQueue {
            picks.append(
                MusicQuickPick(
                    id: "continue-current",
                    title: "Continue last mix",
                    subtitle: "Resume your last Plainstride queue.",
                    symbolName: "play.circle.fill",
                    kind: .continueCurrent,
                    query: nil
                )
            )
        }

        picks.append(contentsOf: [
            MusicQuickPick(
                id: "outbound-upbeat",
                title: "Upbeat run mix",
                subtitle: "Fast pop and dance energy.",
                symbolName: "bolt.fill",
                kind: .searchSongs,
                query: "upbeat pop dance workout"
            ),
            MusicQuickPick(
                id: "outbound-electronic",
                title: "Electronic stride",
                subtitle: "Steady BPM for focused miles.",
                symbolName: "waveform.path.ecg",
                kind: .searchSongs,
                query: "electronic cardio running"
            ),
            MusicQuickPick(
                id: "outbound-recovery",
                title: "Easy day flow",
                subtitle: "Calmer tracks for recovery runs.",
                symbolName: "figure.walk.motion",
                kind: .searchSongs,
                query: "indie chill jogging"
            )
        ])

        return picks
    }

    func search(term: String, category: MusicSearchCategory) async throws -> [MusicSearchResult] {
        let types: [any MusicCatalogSearchable.Type]
        switch category {
        case .songs: types = [Song.self]
        case .albums: types = [Album.self]
        case .playlists: types = [Playlist.self]
        }
        var request = MusicCatalogSearchRequest(term: term, types: types)
        request.limit = 20
        let response = try await request.response()
        switch category {
        case .songs:
            return response.songs.map { .init(id: $0.id.rawValue, title: $0.title, subtitle: $0.artistName, category: .songs) }
        case .albums:
            return response.albums.map { .init(id: $0.id.rawValue, title: $0.title, subtitle: $0.artistName, category: .albums) }
        case .playlists:
            return response.playlists.map { .init(id: $0.id.rawValue, title: $0.name, subtitle: $0.curatorName ?? "Apple Music", category: .playlists) }
        }
    }

    func play(quickPick: MusicQuickPick, repeatAll: Bool, shuffle: Bool) async throws -> MusicPlaybackSnapshot {
        do {
            return try await playQuickPick(quickPick: quickPick, repeatAll: repeatAll, shuffle: shuffle)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Self.logger.error("Apple Music start failed. operation=resolve_or_play \(self.describe(error), privacy: .public)")
            if (error as NSError).domain == "OutboundMusic" { throw error }
            throw userFacingError(from: error, fallbackMessage: String(localized: "music.error.playback"))
        }
    }

    private func playQuickPick(quickPick: MusicQuickPick, repeatAll: Bool, shuffle: Bool) async throws -> MusicPlaybackSnapshot {
        let generation = playbackGeneration
        Self.logger.info(
            "Attempt Apple Music playback. quickPickID=\(quickPick.id, privacy: .public) kind=\(quickPick.kind.rawValue, privacy: .public)"
        )
        switch quickPick.kind {
        case .continueCurrent:
            try await resumeIfPossible()
        case .searchSongs:
            guard let query = quickPick.query else {
                throw NSError(domain: "OutboundMusic", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "This Apple Music mix is missing its search query."
                ])
            }
            let songs = try await loadSongs(for: query)
            guard generation == playbackGeneration else { throw CancellationError() }
            guard !songs.isEmpty else {
                Self.logger.error(
                    "Apple Music search returned no songs. quickPickID=\(quickPick.id, privacy: .public) query=\(query, privacy: .public)"
                )
                throw NSError(domain: "OutboundMusic", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Apple Music did not return enough songs for this mix."
                ])
            }
            Self.logger.info(
                "Apple Music search returned songs. quickPickID=\(quickPick.id, privacy: .public) songCount=\(songs.count)"
            )
            queuedSongs = songs
            currentQuickPick = quickPick
            currentSelection = []
            playbackGeneration += 1
            hasPreparedQueue = false
            hasStartedCurrentQueue = false
            lastKnownIsPlaying = false
            player.queue = ApplicationMusicPlayer.Queue(for: songs)
            player.state.repeatMode = repeatAll ? .all : .none
            player.state.shuffleMode = shuffle ? .songs : .off
            try await prepareAndPlay(operation: "start_mix")
            lastKnownIsPlaying = true
            Self.logger.info(
                "Apple Music player started. quickPickID=\(quickPick.id, privacy: .public)"
            )
        }

        return playbackSnapshot()
    }

    func play(selection: [MusicSearchResult], repeatAll: Bool, shuffle: Bool) async throws -> MusicPlaybackSnapshot {
        do {
            return try await playSelection(selection: selection, repeatAll: repeatAll, shuffle: shuffle)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Self.logger.error("Apple Music start failed. operation=resolve_or_play \(self.describe(error), privacy: .public)")
            if (error as NSError).domain == "OutboundMusic" { throw error }
            throw userFacingError(from: error, fallbackMessage: String(localized: "music.error.playback"))
        }
    }

    private func playSelection(selection: [MusicSearchResult], repeatAll: Bool, shuffle: Bool) async throws -> MusicPlaybackSnapshot {
        let generation = playbackGeneration
        guard let category = selection.first?.category, selection.allSatisfy({ $0.category == category }) else {
            throw NSError(domain: "OutboundMusic", code: 4, userInfo: [NSLocalizedDescriptionKey: "Choose songs together, or choose one album or playlist."])
        }
        let ids = selection.map { MusicItemID($0.id) }
        switch category {
        case .songs:
            let response = try await MusicCatalogResourceRequest<Song>(matching: \.id, memberOf: ids).response()
            guard generation == playbackGeneration else { throw CancellationError() }
            guard !response.items.isEmpty else { throw emptySelectionError() }
            queuedSongs = response.items
            playbackGeneration += 1
            hasPreparedQueue = false
            hasStartedCurrentQueue = false
            lastKnownIsPlaying = false
            player.queue = ApplicationMusicPlayer.Queue(for: response.items)
        case .albums:
            guard let id = ids.first else { throw emptySelectionError() }
            let response = try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: id).response()
            guard generation == playbackGeneration else { throw CancellationError() }
            guard let album = response.items.first else { throw emptySelectionError() }
            queuedSongs = nil
            playbackGeneration += 1
            hasPreparedQueue = false
            hasStartedCurrentQueue = false
            lastKnownIsPlaying = false
            player.queue = ApplicationMusicPlayer.Queue(for: [album])
        case .playlists:
            guard let id = ids.first else { throw emptySelectionError() }
            let response = try await MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: id).response()
            guard generation == playbackGeneration else { throw CancellationError() }
            guard let playlist = response.items.first else { throw emptySelectionError() }
            queuedSongs = nil
            playbackGeneration += 1
            hasPreparedQueue = false
            hasStartedCurrentQueue = false
            lastKnownIsPlaying = false
            player.queue = ApplicationMusicPlayer.Queue(for: [playlist])
        }
        currentQuickPick = nil
        currentSelection = selection
        player.state.repeatMode = repeatAll ? .all : .none
        player.state.shuffleMode = shuffle ? .songs : .off
        try await prepareAndPlay(operation: "start_selection")
        lastKnownIsPlaying = true
        return playbackSnapshot()
    }

    func pause() async -> MusicPlaybackSnapshot {
        Self.logger.info("Pause Apple Music playback.")
        player.pause()
        lastKnownIsPlaying = false
        return playbackSnapshot(isPlayingOverride: false)
    }

    func stop() async -> MusicPlaybackSnapshot {
        Self.logger.info("Stop Apple Music playback at workout end.")
        playbackGeneration += 1
        player.stop()
        hasPreparedQueue = false
        lastKnownIsPlaying = false
        return playbackSnapshot()
    }

    func resume() async throws -> MusicPlaybackSnapshot {
        Self.logger.info("Resume Apple Music playback.")
        try await resumeIfPossible()
        return playbackSnapshot(isPlayingOverride: true)
    }

    func skipToNext() async throws -> MusicPlaybackSnapshot {
        Self.logger.info("Skip Apple Music track.")
        do {
            try await player.skipToNextEntry()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Self.logger.error("Apple Music playback failed. operation=skip \(self.describe(error), privacy: .public)")
            throw userFacingError(from: error, fallbackMessage: String(localized: "music.error.playback"))
        }
        return playbackSnapshot()
    }

    func refreshPlayback() async -> MusicPlaybackSnapshot {
        playbackSnapshot()
    }

    func handleGuideSpeechEvent(_ event: GuideSpeechEvent) async -> MusicPlaybackSnapshot {
        Self.logger.info("Guide speech event received. event=\(String(describing: event), privacy: .public)")
        _ = event
        return playbackSnapshot()
    }

    private func resumeIfPossible() async throws {
        guard queuedSongs != nil || currentQuickPick != nil || !currentSelection.isEmpty else {
            throw NSError(domain: "OutboundMusic", code: 3, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "music.error.choose_mix")
            ])
        }
        // A queue assignment is not proof of readiness: a previous prepare may
        // have failed, or the media service may have discarded its prepared state.
        try await prepareAndPlay(operation: "resume")
    }

    private func prepareAndPlay(operation: String) async throws {
        let generation = playbackGeneration
        var stage = "prepare"
        do {
            try await player.prepareToPlay()
            guard generation == playbackGeneration else { throw CancellationError() }
            try Task.checkCancellation()
            stage = "play"
            try await player.play()
            guard generation == playbackGeneration else {
                player.stop()
                throw CancellationError()
            }
            hasPreparedQueue = true
            hasStartedCurrentQueue = true
            lastKnownIsPlaying = true
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            hasPreparedQueue = false
            lastKnownIsPlaying = false
            Self.logger.error("Apple Music playback failed. operation=\(operation, privacy: .public) stage=\(stage, privacy: .public) \(self.describe(error), privacy: .public)")
            throw userFacingError(from: error, fallbackMessage: String(localized: "music.error.playback"))
        }
    }

    private func loadSongs(for query: String) async throws -> MusicItemCollection<Song> {
        var request = MusicCatalogSearchRequest(term: query, types: [Song.self])
        request.limit = 20
        do {
            let response = try await request.response()
            return response.songs
        } catch {
            Self.logger.error("Apple Music search failed. \(self.describe(error), privacy: .public)")
            throw userFacingError(from: error, fallbackMessage: "Apple Music could not load tracks for this mix.")
        }
    }

    private func emptySelectionError() -> NSError {
        NSError(domain: "OutboundMusic", code: 5, userInfo: [NSLocalizedDescriptionKey: "Apple Music could not load that selection."])
    }

    private func fetchCanPlayCatalogContent(status: MusicAuthorization.Status) async -> Bool {
        guard status == .authorized else { return false }
        do {
            let subscription = try await MusicSubscription.current
            Self.logger.info(
                "Fetched Apple Music subscription. canPlayCatalogContent=\(subscription.canPlayCatalogContent)"
            )
            return subscription.canPlayCatalogContent
        } catch {
            Self.logger.error("Failed to fetch Apple Music subscription. \(self.describe(error), privacy: .public)")
            return false
        }
    }

    private func makeSnapshot(
        status: MusicAuthorization.Status,
        canPlayCatalogContent: Bool
    ) -> MusicConnectionSnapshot {
        switch status {
        case .authorized:
            return MusicConnectionSnapshot(
                providerName: "Apple Music",
                connectionState: .connected,
                statusTitle: canPlayCatalogContent ? "Connected" : "Connected, playback unavailable",
                statusDetail: canPlayCatalogContent
                    ? "Play Apple Music mixes during workouts and control them inside Plainstride."
                    : String(localized: "music.error.account"),
                canPlayCatalogContent: canPlayCatalogContent
            )
        case .denied:
            return MusicConnectionSnapshot(
                providerName: "Apple Music",
                connectionState: .denied,
                statusTitle: "Access denied",
                statusDetail: "Allow Apple Music access in Settings to choose a run mix inside Plainstride.",
                canPlayCatalogContent: false
            )
        case .notDetermined:
            return MusicConnectionSnapshot(
                providerName: "Apple Music",
                connectionState: .notConnected,
                statusTitle: "Not connected",
                statusDetail: "Connect Apple Music to bring workout mixes and playback controls into your run.",
                canPlayCatalogContent: false
            )
        case .restricted:
            return MusicConnectionSnapshot(
                providerName: "Apple Music",
                connectionState: .unavailable,
                statusTitle: "Unavailable",
                statusDetail: "Apple Music is restricted on this device.",
                canPlayCatalogContent: false
            )
        @unknown default:
            return MusicConnectionSnapshot(
                providerName: "Apple Music",
                connectionState: .unavailable,
                statusTitle: "Unavailable",
                statusDetail: "Apple Music could not be initialized on this device.",
                canPlayCatalogContent: false
            )
        }
    }

    private func playbackSnapshot(isPlayingOverride: Bool? = nil) -> MusicPlaybackSnapshot {
        // Reading MusicKit's playbackStatus can synchronously wait on its XPC
        // service. Keep UI snapshots based on completed commands so a stalled
        // Music process cannot block the app's main thread.
        let isPlaying = isPlayingOverride ?? lastKnownIsPlaying
        if let currentQuickPick {
            return MusicPlaybackSnapshot(
                title: currentQuickPick.title,
                subtitle: currentQuickPick.subtitle,
                isPlaying: isPlaying,
                hasActiveQueue: hasPreparedQueue
            )
        }
        if let first = currentSelection.first {
            let title = currentSelection.count > 1 ? "\(currentSelection.count) songs" : first.title
            return MusicPlaybackSnapshot(title: title, subtitle: first.subtitle, isPlaying: isPlaying, hasActiveQueue: hasPreparedQueue)
        }
        return .empty
    }

    private func publishPlaybackUpdateAfterStateChange() {
        // ObservableObject publishes before its properties mutate, so sample the
        // player on the next main-loop turn rather than inside the notification.
        DispatchQueue.main.async { [weak self] in
            guard let self, let playbackUpdateHandler else { return }
            playbackUpdateHandler(playbackSnapshot())
        }
    }

    private func describe(_ error: Error) -> String {
        let nsError = error as NSError
        var details = "error=\(nsError.domain)(\(nsError.code))"
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            details += " underlying=\(underlying.domain)(\(underlying.code))"
        }
        return details
    }

    private func userFacingError(from error: Error, fallbackMessage: String) -> NSError {
        let nsError = error as NSError
        let normalizedDescription = nsError.localizedDescription.lowercased()
        let normalizedFailureReason = (nsError.localizedFailureReason ?? "").lowercased()
        let combined = normalizedDescription + " " + normalizedFailureReason

        if combined.contains("developer token") {
            return NSError(domain: "OutboundMusic", code: 101, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "music.error.connection")
            ])
        }

        if combined.contains("subscription") || combined.contains("can play catalog content") {
            return NSError(domain: "OutboundMusic", code: 102, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "music.error.account")
            ])
        }

        return NSError(domain: "OutboundMusic", code: 100, userInfo: [
            NSLocalizedDescriptionKey: fallbackMessage,
            NSUnderlyingErrorKey: nsError
        ])
    }
}
