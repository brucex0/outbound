import Foundation

final class APIClient {
    static let shared = APIClient()
    private let base: URL

    private init() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let debugBaseURL: String? = {
            guard let index = arguments.firstIndex(of: "-OutboundAPIBaseURL"),
                  arguments.indices.contains(index + 1)
            else { return nil }
            return arguments[index + 1]
        }()
        let authEmulatorBaseURL: String? = {
            guard arguments.contains("-OutboundEnableDebugPersonas") else { return nil }
            let host: String
            if let index = arguments.firstIndex(of: "-OutboundLocalAPIHost"),
               arguments.indices.contains(index + 1) {
                host = arguments[index + 1]
            } else {
                host = "127.0.0.1"
            }
            return "http://\(host):3000/v1"
        }()
        #else
        let debugBaseURL: String? = nil
        let authEmulatorBaseURL: String? = nil
        #endif
        let configuredBaseURL =
            Bundle.main.object(forInfoDictionaryKey: "OutboundAPIBaseURL") as? String
        let baseURLString = configuredBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBaseURL = debugBaseURL
            ?? authEmulatorBaseURL
            ?? (baseURLString?.isEmpty == false ? baseURLString : nil)
            ?? "https://api.outbound.run/v1"
        guard let url = URL(string: resolvedBaseURL) else {
            fatalError("Invalid OutboundAPIBaseURL: \(resolvedBaseURL)")
        }
        self.base = url
    }

    func generateLoopRoutes(_ request: LoopPlanningRequest) async throws -> LoopPlanningResponse {
        try await post("/routes/generate", body: request)
    }

    func routePlanningCapabilities() async throws -> RoutePlanningCapabilities { try await get("/routes/capabilities") }
    func nearbyPlanningTrails(start: LoopPlanningCoordinate, activity: LoopPlanningActivity) async throws -> LoopPlanningTrailResponse {
        struct Body: Encodable { let start: LoopPlanningRequest.Coordinate; let activityType: LoopPlanningActivity }
        return try await post("/routes/nearby-trails", body: Body(start: .init(start), activityType: activity))
    }
    func publicRoutes(start: LoopPlanningCoordinate, activity: LoopPlanningActivity) async throws -> PublicRoutesResponse {
        struct Body: Encodable { let start: LoopPlanningRequest.Coordinate; let activityType: LoopPlanningActivity }
        return try await post("/routes/public-routes", body: Body(start: .init(start), activityType: activity))
    }

    func assessPlanningRoutes(_ routes: [LoopPlanningCandidate]) async throws -> RoutePlanningAssessmentResponse {
        struct Route: Encodable { let points: [LoopPlanningRequest.Coordinate] }
        struct Body: Encodable { let routes: [Route] }
        return try await post("/routes/assess", body: Body(routes: routes.map { Route(points: $0.points.map(LoopPlanningRequest.Coordinate.init)) }))
    }

    func fetchGuideProfile() async throws -> GuideProfile {
        try await get("/guide/profile")
    }

    func rebuildGuideProfile() async throws -> GuideProfile {
        try await post("/guide/rebuild", body: EmptyBody())
    }

    func scanEquipment(jpeg: Data, type: IndoorEquipmentType) async throws -> EquipmentScanResponse {
        let result: EquipmentScanResponse = try await scanDisplay(jpeg: jpeg, type: type.rawValue)
        guard result.contractVersion == "equipment-scan-v1", result.type == type else { throw URLError(.cannotParseResponse) }
        return result
    }

    func scanScaleWithConsent(jpeg: Data) async throws -> ScaleScanResponse {
        let result: ScaleScanResponse = try await scanDisplay(jpeg: jpeg, type: "body_scale", allowCloudReading: true)
        guard result.contractVersion == "scale-scan-v1", result.type == "body_scale" else { throw URLError(.cannotParseResponse) }
        return result
    }

    private func scanDisplay<Response: Decodable>(jpeg: Data, type: String, allowCloudReading: Bool = false) async throws -> Response {
        try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            try Task.checkCancellation()
            let boundary = UUID().uuidString
            var request = URLRequest(url: url(for: "/activities/equipment-scan"))
            request.httpMethod = "POST"; request.timeoutInterval = 5
            configureLocale(on: &request)
            if let token = try await resolvedAuthToken() {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            } else if allowCloudReading {
                throw APIError.http(statusCode: 401, message: "Display scan requires authentication", code: nil)
            }
            try Task.checkCancellation()
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"type\"\r\n\r\n\(type)\r\n".utf8)
            if allowCloudReading {
                body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"allowCloudReading\"\r\n\r\ntrue\r\n".utf8))
            }
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"screen.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
            body.append(jpeg); body.append(Data("\r\n--\(boundary)--\r\n".utf8)); request.httpBody = body
            let (data, response) = try await authenticatedData(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw APIError.http(statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1, message: "Equipment scan failed", code: nil)
            }
            return try decoder.decode(Response.self, from: data)
        }
    }

    func uploadActivity(_ request: ActivityUploadRequest) async throws -> ActivityUploadResponse {
        #if DEBUG
        if DebugActivityRepositoryTransport.enabled { return try await DebugActivityRepositoryTransport.upload(request) }
        #endif
        return try await post("/activities", body: request)
    }

    func correctTerrainElevation(
        _ request: TerrainElevationCorrectionRequest
    ) async throws -> TerrainElevationCorrectionResponse {
        try await post("/elevation/correct", body: request)
    }

    func fetchAccountStatistics() async throws -> AccountStatisticsSnapshot {
        #if DEBUG
        if DebugActivityRepositoryTransport.enabled {
            try ActivityAccountBoundary.validate()
            let data = try DebugRepositorySupplementalTransport.enabled ? DebugRepositorySupplementalTransport.statisticsData() : DebugActivityRepositoryTransport.data("statistics")
            return try decoder.decode(AccountStatisticsSnapshot.self, from: data)
        }
        #endif
        return try await get("/statistics", queryItems: [
            URLQueryItem(name: "timeZone", value: TimeZone.current.identifier),
            URLQueryItem(name: "firstWeekday", value: String(2))
        ], headers: Self.garminLinkHeaders)
    }

    func knownImportIdentities(_ externalIDs: [String], sourceKind: String) async throws -> Set<String> {
        var known: Set<String> = []
        for start in stride(from: 0, to: externalIDs.count, by: 200) {
            let response: ImportIdentityResponse = try await post("/statistics/import-identities", body: ImportIdentityRequest(externalIDs: Array(externalIDs[start..<min(start + 200, externalIDs.count)]), sourceKind: sourceKind, sessionIDs: []))
            known.formUnion(response.externalIDs)
        }
        return known
    }

    func ownedSessionActivities(_ sessionIDs: [String]) async throws -> [String] {
        var ids: [String] = []
        for start in stride(from: 0, to: sessionIDs.count, by: 200) {
            let response: ImportIdentityResponse = try await post("/statistics/import-identities", body: ImportIdentityRequest(externalIDs: [], sourceKind: "appleHealth", sessionIDs: Array(sessionIDs[start..<min(start + 200, sessionIDs.count)])))
            ids.append(contentsOf: response.sessionActivityIDs)
        }
        return ids
    }

    func saveActivityJournal(serverID: String, mutation: ActivityJournalMutation) async throws -> ActivityJournalMutationResult {
        try await put("/activities/\(serverID)/journal", body: mutation, headers: Self.garminLinkHeaders)
    }

    func fetchCachedActivityChanges(_ records: [CachedActivityVersion]) async throws -> ActivitySyncListResponse {
        #if DEBUG
        if DebugActivityRepositoryTransport.enabled { return .init(activities: [], hasMore: false, nextCursor: nil) }
        #endif
        return try await post("/activities/cached-changes", body: CachedActivityVersions(records: records), headers: Self.garminLinkHeaders)
    }

    func fetchActivities(offset: Int = 0, cursor: String? = nil, ids: [String]? = nil, includeRoute: Bool = true, limit: Int = 20) async throws -> ActivitySyncListResponse {
        #if DEBUG
        if DebugActivityRepositoryTransport.enabled {
            let records = DebugRepositorySupplementalTransport.enabled && ids != nil ? DebugRepositorySupplementalTransport.canonicalRecord().map { [$0] } ?? [] : []
            return .init(activities: records, hasMore: false, nextCursor: nil)
        }
        #endif
        return try await get("/activities", queryItems: [
            URLQueryItem(name: "limit", value: String(ids?.count ?? limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "cursor", value: cursor),
            URLQueryItem(name: "ids", value: ids?.joined(separator: ",")),
            URLQueryItem(name: "includeRoute", value: ids == nil || !includeRoute ? "false" : "true")
        ].filter { $0.value != nil }, headers: Self.garminLinkHeaders)
    }

    func deleteActivity(id: String) async throws -> ActivityDeleteResponse {
        try await delete("/activities/\(id)")
    }

    func fetchRecognitionAwards(
        timeZoneIdentifier: String,
        firstWeekday: Int
    ) async throws -> RecognitionAwardsResponseDTO {
        try await get("/recognition", queryItems: [
            URLQueryItem(name: "timeZoneIdentifier", value: timeZoneIdentifier),
            URLQueryItem(name: "firstWeekday", value: String(firstWeekday))
        ])
    }

    func claimRecognitionAwards(
        _ claims: [RecognitionClaimDTO]
    ) async throws -> RecognitionAwardsResponseDTO {
        try await post("/recognition/claims", body: RecognitionClaimsRequestDTO(claims: claims))
    }

    func findRoutes(_ request: RouteFindRequest) async throws -> RouteFindResponse {
        do { return try await post("/routes/find", body: request) }
        catch APIError.http(let status, _, _) where status == 404 {
            // Older servers retain useful community search; only the missing
            // endpoint uses this fallback, never authorization/network failures.
            if request.raceOnly == true { return .init(routes: [], nextCursor: nil) }
            let routes: [CommunityRoute]
            if request.savedOnly == true { routes = try await fetchMyRoutes().routes }
            else if let q = request.q, !q.isEmpty { routes = try await fetchCommunityRoutes(query: q).routes }
            else if let near = request.near {
                routes = try await fetchNearbyRoutes(latitude: near.latitude, longitude: near.longitude, radiusKM: near.radiusKm).routes
            } else { routes = try await fetchCommunityRoutes().routes }
            return .init(routes: routes.filter {
                (request.activityType == nil || $0.activityType == request.activityType)
                && (request.q?.isEmpty != false || $0.name.localizedStandardContains(request.q!))
            }.map(RouteFindSummary.community), nextCursor: nil)
        }
    }

    func fetchRaceCourse(id: String, revisionID: String) async throws -> RouteFindSummary {
        try await get("/routes/race-courses/\(id)", queryItems: [URLQueryItem(name: "revisionId", value: revisionID)])
    }
    func setRaceCourseBookmark(id: String, revisionID: String, saved: Bool) async throws {
        struct Body: Encodable { let revisionId: String }
        struct Response: Decodable { let ok: Bool }
        let _: Response = saved
            ? try await put("/routes/race-courses/\(id)/bookmark", body: Body(revisionId: revisionID))
            : try await delete("/routes/race-courses/\(id)/bookmark")
    }

    func fetchCommunityRoutes(query: String = "") async throws -> CommunityRouteListResponse {
        try await get("/routes/search", queryItems: query.isEmpty ? [] : [URLQueryItem(name: "q", value: query)])
    }

    func fetchMyRoutes() async throws -> CommunityRouteListResponse {
        try await get("/routes/mine")
    }

    func fetchNearbyRoutes(latitude: Double, longitude: Double, radiusKM: Double = 25) async throws -> CommunityRouteListResponse {
        try await get("/routes/nearby", queryItems: [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "radiusKm", value: String(radiusKM))
        ])
    }

    func fetchCommunityRoute(id: String) async throws -> CommunityRoute {
        try await get("/routes/\(id)")
    }

    func publishRoute(activityID: String, name: String) async throws -> CommunityRoute {
        try await post("/routes/from-activity/\(activityID)", body: PublishCommunityRouteRequest(name: name))
    }

    func setRouteBookmark(id: String, bookmarked: Bool) async throws -> RouteBookmarkResponse {
        if bookmarked {
            return try await put("/routes/\(id)/bookmark", body: EmptyBody())
        }
        return try await delete("/routes/\(id)/bookmark")
    }

    func removePublishedRoute(id: String) async throws -> CommunityRouteMutationResponse {
        try await delete("/routes/\(id)")
    }

    func uploadActivityPhoto(_ request: ActivityPhotoUploadRequest) async throws -> RemoteActivityPhoto {
        #if DEBUG
        if DebugRepositorySupplementalTransport.enabled {
            return .init(id: "uploaded-\(request.clientPhotoId)", clientPhotoId: request.clientPhotoId, thumbnailUrl: nil,
                takenAt: request.takenAt, paceAtShot: request.paceAtShot, hrAtShot: request.hrAtShot, distAtShot: request.distAtShot,
                latitude: request.latitude, longitude: request.longitude, captureContext: request.captureContext,
                byteSize: 0, sha256: "synthetic", createdAt: Date(), updatedAt: Date())
        }
        #endif
        return try await post("/media/activity-photos", body: request)
    }

    func deleteActivityPhoto(id: String) async throws {
        let _: ActivityDeleteResponse = try await delete("/media/activity-photos/\(id)")
    }

    func mediaURL(_ url: URL) -> URL {
        guard url.scheme == nil else { return url }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return self.url(for: url.absoluteString)
        }
        var resolved = self.url(for: components.path)
        if let query = components.query, var resolvedComponents = URLComponents(url: resolved, resolvingAgainstBaseURL: false) {
            resolvedComponents.percentEncodedQuery = query
            resolved = resolvedComponents.url ?? resolved
        }
        return resolved
    }

    func activityPhotoURL(id: String, thumbnail: Bool = false) -> URL {
        url(for: "/media/activity-photos/\(id)/\(thumbnail ? "thumbnail" : "content")")
    }

    func downloadActivityPhoto(id: String, thumbnail: Bool = false) async throws -> Data {
        let resource = thumbnail ? "thumbnail" : "content"
        var req = URLRequest(url: url(for: "/media/activity-photos/\(id)/\(resource)"))
        configureLocale(on: &req)
        if let token = try await resolvedAuthToken() {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await authenticatedData(for: req)
        try validate(response: response, data: data)
        return data
    }

    func interpretAssistant(_ request: LocalAssistantInterpretRequest) async throws -> LocalAssistantInterpretation {
        try await post("/assistant/interpret", body: request)
    }

    func chatWithAssistant(_ request: AssistantChatRequest) async throws -> AssistantChatResponse {
        try await post("/assistant/chat", body: request, headers: Self.garminLinkHeaders)
    }

    func fetchLiveCoachConfig() async throws -> LiveCoachConfigDTO {
        try await get("/live-coach/config")
    }

    func fetchLiveCoachCatalog(locale: String) async throws -> LiveCoachCatalogDTO {
        try await get("/live-coach/catalog", queryItems: [URLQueryItem(name: "locale", value: locale)])
    }

    func prepareLiveCoach(_ request: CreateLiveCoachSessionRequest) async throws -> LiveCoachPreparationDTO {
        try await post("/live-coach/preparations", body: request)
    }

    func generateLiveCoachPreparation(id: String) async throws -> LiveCoachPreparationDTO {
        try await post("/live-coach/preparations/\(id)/generate", body: EmptyBody())
    }

    func fetchLiveCoachSession(id: String) async throws -> CreateLiveCoachSessionResponse {
        try await get("/live-coach/sessions/\(id)")
    }

    func createLiveCoachSession(_ request: CreateLiveCoachSessionRequest) async throws -> CreateLiveCoachSessionResponse {
        try await post("/live-coach/sessions", body: request)
    }

    func requestLiveCoachCue(sessionID: String, request: LiveCoachCueRequest) async throws -> LiveCoachCueResponse {
        try await post("/live-coach/sessions/\(sessionID)/cues", body: request)
    }

    func streamLiveCoachCue(
        sessionID: String,
        request: LiveCoachCueRequest
    ) async throws -> LiveCoachCueStreamResponse {
        let requestStartedAt = Date()
        var req = URLRequest(url: url(for: "/live-coach/sessions/\(sessionID)/cues/stream"))
        req.httpMethod = "POST"
        configureLocale(on: &req)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/vnd.plainstride.live-coach-stream", forHTTPHeaderField: "Accept")
        if let token = try await resolvedAuthToken() {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try encoder.encode(request)
        let (bytes, response) = try await authenticatedBytes(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw APIError.http(
                statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1,
                message: "Live-coach audio stream request failed.",
                code: "stream_request_failed"
            )
        }
        guard http.value(forHTTPHeaderField: "Content-Type")?.lowercased()
            .contains("application/vnd.plainstride.live-coach-stream") == true else {
            throw APIError.http(statusCode: http.statusCode, message: "Invalid live-coach stream response.", code: "invalid_stream")
        }

        let reader = LiveCoachStreamFrameReader(iterator: bytes.makeAsyncIterator())
        guard let metadataFrame = try await reader.nextFrame(), metadataFrame.type == 1 else {
            throw APIError.http(statusCode: http.statusCode, message: "Live-coach stream metadata is missing.", code: "invalid_stream")
        }
        let metadata = try decoder.decode(LiveCoachCueStreamMetadata.self, from: metadataFrame.payload)
        guard metadata.audio != nil else {
            return LiveCoachCueStreamResponse(metadata: metadata, audioStream: nil, cachedAudioData: nil)
        }

        let relay = LiveCoachFirstAudioRelay()
        let chunks = AsyncThrowingStream<Data, Error> { continuation in
            let task = Task {
                do {
                    while let frame = try await reader.nextFrame() {
                        switch frame.type {
                        case 2:
                            relay.reportFirstAudio(at: Date())
                            continuation.yield(frame.payload)
                        case 3:
                            continuation.finish()
                            return
                        case 4:
                            throw APIError.http(
                                statusCode: 502,
                                message: "Live-coach audio stream was interrupted.",
                                code: "stream_interrupted"
                            )
                        default:
                            throw APIError.http(statusCode: 502, message: "Invalid live-coach stream frame.", code: "invalid_stream")
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return LiveCoachCueStreamResponse(
            metadata: metadata,
            audioStream: LiveCoachPCMStream(
                chunks: chunks,
                requestStartedAt: requestStartedAt,
                relay: relay
            ),
            cachedAudioData: nil
        )
    }

    func fetchStretchAudio(cue: String, locale: String, voice: String) async throws -> Data {
        var req = URLRequest(url: url(for: "/live-coach/stretch/audio"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["cue": cue, "locale": locale, "voiceProfileId": voice])
        if let token = try await resolvedAuthToken() {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await authenticatedData(for: req)
        try validate(response: response, data: data)
        guard (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.contains("audio/wav") == true,
              data.count >= 44, data.count <= 512 * 1024 else {
            throw APIError.http(statusCode: 502, message: "Invalid stretch audio.", code: "invalid_audio")
        }
        return data
    }

    func fetchLiveCoachPhraseAudio(sessionID: String, phraseID: String) async throws -> Data {
        var req = URLRequest(url: url(for: "/live-coach/sessions/\(sessionID)/phrases/\(phraseID)/audio"))
        req.httpMethod = "POST"
        configureLocale(on: &req)
        if let token = try await resolvedAuthToken() {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await authenticatedData(for: req)
        try validate(response: response, data: data)
        guard (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?
            .lowercased().contains("audio/wav") == true else {
            throw APIError.http(statusCode: 502, message: "Invalid planned coaching audio.", code: "invalid_audio")
        }
        return data
    }

    func recordLiveCoachCachedCue(sessionID: String, request: LiveCoachCueRequest) async throws {
        let _: LiveCoachCachedCueAck = try await post(
            "/live-coach/sessions/\(sessionID)/cues/cached",
            body: request
        )
    }

    func endLiveCoachSession(sessionID: String, request: EndLiveCoachSessionRequest) async throws -> EndLiveCoachSessionResponse {
        try await post("/live-coach/sessions/\(sessionID)/end", body: request)
    }

    func sendCompanionTurn(_ request: CompanionTurnRequestDTO) async throws -> CompanionTurnResponseDTO {
        try await post("/companion/turns", body: request)
    }

    func decideCompanionAction(id: String, accept: Bool) async throws -> CompanionActionDecisionResponseDTO {
        try await post(
            "/companion/actions/\(id)/decision",
            body: CompanionActionDecisionRequestDTO(decision: accept ? "accept" : "reject")
        )
    }

    func fetchCompanionMemories() async throws -> CompanionMemoriesResponseDTO {
        try await get("/companion/memories")
    }

    func correctCompanionMemory(
        stableKey: String,
        summary: String,
        label: String?
    ) async throws -> CompanionMemoryCorrectionResponseDTO {
        try await put(
            "/companion/memories/\(stableKey)",
            body: CompanionMemoryCorrectionRequestDTO(
                value: summary,
                summary: summary,
                label: label,
                idempotencyKey: UUID().uuidString
            )
        )
    }

    func forgetCompanionMemory(stableKey: String) async throws -> CompanionMemoryForgetResponseDTO {
        try await post(
            "/companion/memories/\(stableKey)/forget",
            body: CompanionMemoryForgetRequestDTO(idempotencyKey: UUID().uuidString)
        )
    }

    func fetchCompanionSessionBrief(workoutID: String?) async throws -> CompanionSessionBriefDTO {
        try await get(
            "/companion/session-brief",
            queryItems: workoutID.map { [URLQueryItem(name: "workoutId", value: $0)] } ?? []
        )
    }

    func fetchTrainingPlanState(readiness: DailyReadiness?) async throws -> TrainingPlanStateResponse {
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-OutboundUITestSeedData"),
           arguments.contains("-OutboundUITestPausedPlan") || arguments.contains("-OutboundUITestRestDayPlan") {
            let availability = PlanAvailabilityDTO(paused: arguments.contains("-OutboundUITestPausedPlan"),
                pausedOn: arguments.contains("-OutboundUITestFuturePause") ? "2099-01-01" : "2020-01-01")
            let plan = ActiveTrainingPlan(id: "paused-plan-fixture", templateID: "fixture", focus: .consistency,
                sport: .run, titleKey: "training_plan.focus.base", subtitle: "", durationWeeks: 8,
                sessionsPerWeek: 3, targetWeeklyMinutes: 90, longSessionMinutes: 40,
                createdAt: Date(), availability: availability)
            let calendar = PlanningCalendarContext(policyVersion: "monday-v1", timeZone: TimeZone.current.identifier,
                firstWeekday: 2, weekStart: Date().addingTimeInterval(-86400), weekEnd: Date().addingTimeInterval(6 * 86400),
                planStartDate: nil, planWeekIndex: 1, isPartialWeek: false)
            let week = TrainingPlanWeekSnapshot(calendar: calendar, currentWeekIndex: 1, totalWeeks: 8,
                completedSessions: 0, targetSessions: 0, completedMinutes: 0, targetMinutes: 0,
                progressPercent: 0, summaryLine: "", guideLine: "", focus: "", weekSummary: "",
                scheduledWorkouts: [], notes: [])
            return TrainingPlanStateResponse(activePlan: plan, recommendations: [],
                currentWeek: arguments.contains("-OutboundUITestFuturePause") ? nil : week,
                todaySuggestion: nil, activitySuggestion: nil)
        }
        #endif
        #if DEBUG
        if DebugActivityRepositoryTransport.enabled {
            try ActivityAccountBoundary.validate()
            if DebugRepositorySupplementalTransport.enabled, !DebugRepositorySupplementalTransport.planningResponses.isEmpty {
                let value = DebugRepositorySupplementalTransport.planningResponses.removeFirst()
                DebugRepositorySupplementalTransport.planningStarted += 1
                try await Task.sleep(for: value.1)
                try ActivityAccountBoundary.validate()
                return value.0
            }
            if DebugActivityRepositoryTransport.failPlanning { throw URLError(.notConnectedToInternet) }
            let state = try decoder.decode(PlanningAPIStateResponse.self, from: DebugActivityRepositoryTransport.data(DebugActivityRepositoryTransport.accepted > 0 ? "confirmedPlanning" : "planning"))
            let suggestion = try decoder.decode(ActivitySuggestionResponse.self, from: DebugActivityRepositoryTransport.data("suggestion"))
            return state.trainingPlanState(readiness: readiness, activitySuggestion: suggestion)
        }
        #endif
        let state: PlanningAPIStateResponse = try await get("/planning/state")
        let activitySuggestion = try? await fetchActivitySuggestion()
        return state.trainingPlanState(readiness: readiness, activitySuggestion: activitySuggestion)
    }

    func skipOnboarding() async throws -> OnboardingResolutionResponse {
        try await post("/auth/onboarding/skip", body: EmptyBody())
    }

    func createPersonalizedTrainingPlan(
        _ request: PlanningGoalRequest,
        readiness: DailyReadiness?
    ) async throws -> TrainingPlanStateResponse {
        let state: PlanningAPIStateResponse = try await post("/planning/goals", body: request)
        let activitySuggestion = try? await fetchActivitySuggestion()
        return state.trainingPlanState(readiness: readiness, activitySuggestion: activitySuggestion)
    }

    func fetchPlanIntakeContext(objective: String? = nil) async throws -> PlanIntakeContextDTO {
        try await get(
            "/planning/intake-context",
            queryItems: objective.map { [URLQueryItem(name: "objective", value: $0)] } ?? []
        )
    }

    func interpretPlanIntake(_ request: PlanIntakeInterpretRequestDTO) async throws -> PlanIntakeInterpretationDTO {
        try await post("/planning/intake/interpret", body: request)
    }

    func createTrainingPlan(
        from recommendation: TrainingPlanRecommendation,
        readiness: DailyReadiness?
    ) async throws -> TrainingPlanStateResponse {
        let state: PlanningAPIStateResponse = try await post(
            "/planning/goals",
            body: PlanningGoalRequest(recommendation: recommendation)
        )
        let activitySuggestion = try? await fetchActivitySuggestion()
        return state.trainingPlanState(
            readiness: readiness,
            fallbackRecommendation: recommendation,
            activitySuggestion: activitySuggestion
        )
    }

    func submitTrainingReadiness(_ readiness: DailyReadiness) async throws -> TrainingPlanStateResponse {
        let state: PlanningAPIStateResponse = try await post(
            "/planning/readiness",
            body: PlanningReadinessRequest(readiness: readiness)
        )
        let activitySuggestion = try? await fetchActivitySuggestion()
        return state.trainingPlanState(readiness: readiness, activitySuggestion: activitySuggestion)
    }

    func completePlannedWorkout(
        id: String,
        request: PlannedWorkoutCompletionRequest
    ) async throws {
        let _: PlanningAPIStateResponse = try await post(
            "/planning/workouts/\(id)/complete",
            body: request
        )
    }

    func setManualWorkoutCompletion(id: String, action: String, activityId: String?, readiness: DailyReadiness?) async throws -> TrainingPlanStateResponse {
        struct Request: Encodable { let manualAction: String; let activityId: String? }
        let state: PlanningAPIStateResponse = try await post("/planning/workouts/\(id)/complete", body: Request(manualAction: action, activityId: activityId))
        return state.trainingPlanState(readiness: readiness)
    }

    func updateRaceGoal(goalID: String, request: RaceGoalUpdateRequest, readiness: DailyReadiness?) async throws -> TrainingPlanStateResponse {
        let state: PlanningAPIStateResponse = try await patch("/planning/goals/\(goalID)", body: request)
        return state.trainingPlanState(readiness: readiness)
    }

    func updateRunningBenchmark(goalID: String, report: RunningBenchmarkReport?, readiness: DailyReadiness?) async throws -> TrainingPlanStateResponse {
        let state: PlanningAPIStateResponse = try await patch("/planning/goals/\(goalID)/running-benchmark", body: RunningBenchmarkUpdateRequest(runningBenchmark: report))
        let suggestion: ActivitySuggestionResponse?
        do { suggestion = try await fetchActivitySuggestion() }
        catch is CancellationError { throw CancellationError() }
        catch {
            ActivityDiagnosticLog.error(.sync, "running_benchmark_suggestion_refresh_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            suggestion = nil
        }
        return state.trainingPlanState(readiness: readiness, activitySuggestion: suggestion)
    }

    func clearActiveTrainingPlan(readiness: DailyReadiness?) async throws -> TrainingPlanStateResponse {
        let state: PlanningAPIStateResponse = try await delete("/planning/plan")
        let activitySuggestion = try? await fetchActivitySuggestion()
        return state.trainingPlanState(readiness: readiness, activitySuggestion: activitySuggestion)
    }

    func fetchActivitySuggestion() async throws -> ActivitySuggestionResponse {
        try await get("/planning/activity-suggestion")
    }

    func fetchPlanRecommendations() async throws -> PlanRecommendationsResponse {
        try await get("/planning/recommendations")
    }

    func fetchPublicPlanCatalog() async throws -> PublicPlanCatalogResponse {
        try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            var request = URLRequest(url: url(for: "/planning/catalog"))
            configureLocale(on: &request)
            if let token = try await resolvedAuthToken() { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            let (data, response) = try await authenticatedData(for: request)
            try validate(response: response, data: data)
            let catalog = try await Task.detached(priority: .userInitiated) {
                try JSONDecoder().decode(PublicPlanCatalogResponse.self, from: data)
            }.value
            try Task.checkCancellation()
            try ActivityAccountBoundary.validate()
            return catalog
        }
    }

    func fetchStandaloneWorkouts() async throws -> StandaloneWorkoutCatalogResponse {
        // Keep auth/retry/account validation on the usual path, but decode this
        // full browsing catalog away from the main actor used by APIClient.
        try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            var request = URLRequest(url: url(for: "/planning/standalone-workouts"))
            configureLocale(on: &request)
            if let token = try await resolvedAuthToken() {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await authenticatedData(for: request)
            try validate(response: response, data: data)
            let catalog = try await Task.detached(priority: .userInitiated) {
                try JSONDecoder().decode(StandaloneWorkoutCatalogResponse.self, from: data)
            }.value
            try Task.checkCancellation()
            try ActivityAccountBoundary.validate()
            return catalog
        }
    }

    func fetchPersonalizationSnapshot() async throws -> PersonalizationSnapshotDTO {
        #if DEBUG
        if DebugRepositorySupplementalTransport.enabled { return try await DebugRepositorySupplementalTransport.personalization() }
        #endif
        return try await get("/personalization/snapshot")
    }

    func updateRunnerProfile(_ request: RunnerProfileRequestDTO) async throws -> PersonalizationMutationResponseDTO {
        try await put("/personalization/profile", body: request)
    }

    func fetchTrainingProfile() async throws -> TrainingProfileDTO {
        try await get("/personalization/profile/training")
    }

    func updateTrainingProfile(_ request: TrainingProfileUpdateDTO) async throws -> TrainingProfileDTO {
        try await patch("/personalization/profile/training", body: request)
    }

    func submitPersonalizationReadiness(_ request: ReadinessCheckInRequestDTO) async throws -> PersonalizationMutationResponseDTO {
        #if DEBUG
        if DebugRepositorySupplementalTransport.enabled {
            try ActivityAccountBoundary.validate()
            DebugRepositorySupplementalTransport.queueOwners.append(ActivityAccountBoundary.context.owner)
            return .init(accepted: true, adjustment: nil, personalization: try await DebugRepositorySupplementalTransport.personalization())
        }
        #endif
        return try await post("/personalization/readiness", body: request)
    }

    func fetchPlanChangeContext() async throws -> PlanChangeContextDTO {
        try await get("/planning/plan-changes/context")
    }

    func previewPlanChange(_ request: PlanChangeRequestDTO) async throws -> PlanChangePreviewDTO {
        try await post("/planning/plan-changes/preview", body: request)
    }

    func applyPlanChange(_ request: PlanChangeApplyRequestDTO, readiness: DailyReadiness?) async throws -> TrainingPlanStateResponse {
        let response: PlanChangeApplyResponseDTO = try await post("/planning/plan-changes/apply", body: request)
        return response.state.trainingPlanState(readiness: readiness, activitySuggestion: response.activitySuggestion)
    }

    func applyWorkoutEdit(_ request: WorkoutEditApplyRequestDTO, readiness: DailyReadiness?) async throws -> TrainingPlanStateResponse {
        let response: WorkoutEditApplyResponseDTO = try await post("/planning/workout-edits/apply", body: request)
        return response.state.trainingPlanState(readiness: readiness, activitySuggestion: response.activitySuggestion)
    }

    func submitWorkoutFeedback(_ request: WorkoutFeedbackRequestDTO) async throws -> PersonalizationMutationResponseDTO {
        try await post("/personalization/workouts/\(request.workoutId)/feedback", body: request)
    }

    func decidePersonalizationAdjustment(id: String, accept: Bool) async throws -> AdjustmentProposalDTO {
        try await post(
            "/personalization/adjustments/\(id)/decision",
            body: AdjustmentDecisionRequestDTO(decision: accept ? "accept" : "reject")
        )
    }

    func fetchGroups() async throws -> GroupListResponseDTO {
        try await get("/social/groups", queryItems: [URLQueryItem(name: "scope", value: "mine")])
    }

    func fetchGroup(id: String, invitationID: String? = nil) async throws -> GroupDTO {
        let query = invitationID.map { [URLQueryItem(name: "invitationId", value: $0)] } ?? []
        return try await get("/social/groups/\(id)", queryItems: query)
    }

    func uploadGroupImage(id: String, data: Data) async throws -> GroupDTO {
        try await patch("/social/groups/\(id)/image", body: AppUserAvatarUploadDTO(base64: data.base64EncodedString(), contentType: "image/jpeg"))
    }

    func setupCommunityGroup(_ request: CommunityGroupSetupRequestDTO) async throws -> GroupDTO {
        try await post("/social/groups/setup", body: request)
    }

    func shareCommunityGroup(id: String) async throws -> CommunityGroupShareDTO {
        try await post("/social/groups/\(id)/share-links", body: EmptyBody())
    }

    func communityGroupPreview(token: String) async throws -> CommunityGroupPreviewDTO {
        try await get("/invite/community/\(token)/preview")
    }

    func joinCommunityGroup(token: String) async throws -> CommunityGroupJoinDTO {
        try await post("/invite/community/\(token)/join", body: EmptyBody())
    }

    func createGroup(_ request: GroupCreateRequestDTO) async throws -> GroupDTO {
        try await post("/social/groups", body: request)
    }

    func inviteToGroup(id: String, request: GroupInviteRequestDTO) async throws -> GroupInvitationMutationResponseDTO {
        try await post("/social/groups/\(id)/invitations", body: request)
    }

    func fetchGroupInvitations() async throws -> GroupInvitationListResponseDTO {
        try await get("/social/groups/invitations/inbox")
    }

    func acceptGroupInvitation(id: String) async throws -> GroupDTO {
        try await post("/social/groups/invitations/\(id)/accept", body: EmptyBody())
    }

    func declineGroupInvitation(id: String) async throws -> GroupConnectionMutationDTO {
        try await post("/social/groups/invitations/\(id)/decline", body: EmptyBody())
    }

    func updateGroupName(id: String, name: String) async throws -> GroupDTO {
        try await patch("/social/groups/\(id)", body: ["name": name])
    }

    func updateGroupDetails(id: String, name: String?, city: String??, memberActivityCreation: Bool? = nil) async throws -> GroupDTO {
        try await patch("/social/groups/\(id)", body: GroupDetailsRequestDTO(name: name, city: city, memberActivityCreation: memberActivityCreation))
    }

    func updateGroupMembershipPolicy(id: String, request: GroupMembershipPolicyDTO) async throws -> GroupDTO {
        try await patch("/social/groups/\(id)", body: request)
    }

    func reviewGroupMembership(id: String, requestID: String, approve: Bool) async throws -> GroupDTO {
        let decision = approve ? "approve" : "deny"
        let response: GroupNoticeReadResponseDTO = try await post("/social/groups/\(id)/join-requests/\(requestID)/\(decision)", body: EmptyBody())
        return response.group
    }

    func createGroupNotice(id: String, request: GroupNoticeRequestDTO) async throws -> GroupDTO {
        let response: GroupNoticeMutationResponseDTO = try await post("/social/groups/\(id)/notices", body: request)
        return response.group
    }

    func markGroupNoticesRead(id: String) async throws -> GroupDTO {
        let response: GroupNoticeReadResponseDTO = try await post("/social/groups/\(id)/notices/read", body: EmptyBody())
        return response.group
    }

    func createGroupInviteLink(id: String) async throws -> GroupInviteLinkDTO {
        try await post("/social/groups/\(id)/invite-links", body: EmptyBody())
    }

    func consumeGroupInvite(token: String) async throws -> GroupDTO {
        let response: GroupInviteConsumeResponseDTO = try await post("/invite/group/\(token)/consume", body: EmptyBody())
        return response.group
    }

    func updateGroupFocus(id: String, request: GroupFocusRequestDTO) async throws -> GroupDTO {
        try await post("/social/groups/\(id)/focus", body: request)
    }

    func updateGroupCommitment(id: String, request: GroupCommitmentRequestDTO) async throws -> GroupDTO {
        try await put("/social/groups/\(id)/commitment", body: request)
    }

    func sendGroupCheer(id: String, request: GroupCheerRequestDTO) async throws -> GroupCheerResponseDTO {
        try await post("/social/groups/\(id)/cheers", body: request)
    }

    func cancelGroupInvitation(groupID: String, invitationID: String) async throws -> GroupInvitationCancellationResponseDTO {
        try await post("/social/groups/\(groupID)/invitations/\(invitationID)/cancel", body: EmptyBody())
    }

    func updateGroupCalendar(id: String, request: GroupCalendarRequestDTO) async throws -> GroupDTO {
        try await put("/social/groups/\(id)/calendar", body: request)
    }

    func removeGroupCheer(id: String, cheerID: String) async throws -> GroupCheerResponseDTO {
        try await delete("/social/groups/\(id)/cheers/\(cheerID)")
    }

    func setGroupNotifications(id: String, muted: Bool) async throws -> GroupDTO {
        try await put("/social/groups/\(id)/notifications", body: GroupMuteRequestDTO(muted: muted))
    }

    func leaveGroup(id: String) async throws -> GroupMutationResponseDTO {
        try await post("/social/groups/\(id)/leave", body: EmptyBody())
    }

    func removeGroupMember(id: String, memberUserID: String) async throws -> GroupDTO {
        try await delete("/social/groups/\(id)/members/\(memberUserID)")
    }

    func updateGroupMemberRole(id: String, memberUserID: String, role: String) async throws -> GroupDTO {
        try await patch("/social/groups/\(id)/members/\(memberUserID)/role", body: ["role": role])
    }

    func transferGroupOwnership(id: String, recipientUserID: String) async throws -> GroupDTO {
        try await post("/social/groups/\(id)/transfer", body: GroupTransferRequestDTO(recipientUserId: recipientUserID))
    }

    func archiveGroup(id: String) async throws -> GroupDTO {
        try await post("/social/groups/\(id)/archive", body: EmptyBody())
    }

    func reactivateGroup(id: String) async throws -> GroupDTO {
        try await post("/social/groups/\(id)/reactivate", body: EmptyBody())
    }

    func presentGroupWeek(groupID: String, weekID: String) async throws -> GroupPresentationResponseDTO {
        try await post("/social/groups/\(groupID)/weeks/\(weekID)/presentation", body: EmptyBody())
    }

    func fetchTogether(feedCursor: String? = nil) async throws -> TogetherResponseDTO {
        try await get("/social/home", queryItems: feedCursor.map {
            [URLQueryItem(name: "feedCursor", value: $0)]
        } ?? [])
    }

    func fetchSocialPosts(userID: String, cursor: String? = nil) async throws -> SocialPostsResponseDTO {
        var query = [URLQueryItem(name: "userId", value: userID)]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await get("/social/posts", queryItems: query)
    }

    func fetchSocialConnections(cursor: String? = nil) async throws -> SocialConnectionsResponseDTO {
        try await get("/social/connections", queryItems: cursor.map {
            [URLQueryItem(name: "cursor", value: $0)]
        } ?? [])
    }

    func searchSocialPeople(query: String) async throws -> SocialPeopleSearchResponseDTO {
        try await get("/social/people/search", queryItems: [
            URLQueryItem(name: "q", value: query)
        ])
    }

    func fetchSocialProfile(userID: String) async throws -> SocialProfileResponseDTO {
        try await get("/social/users/\(userID)/profile")
    }

    func requestSocialConnection(userID: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/connections", body: SocialConnectionRequestDTO(userId: userID))
    }

    func createConnectionLink() async throws -> ConnectionLinkResponseDTO {
        try await post("/social/connection-links", body: EmptyBody())
    }

    func fetchConnectionLinkProfile(linkCode: String) async throws -> ConnectionLinkProfileResponseDTO {
        try await get("/social/connection-links/\(linkCode)")
    }

    func requestConnection(linkCode: String) async throws -> ConnectionLinkRequestResponseDTO {
        try await post("/social/connection-links/\(linkCode)/request", body: EmptyBody())
    }

    func acceptSocialConnection(id: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/connections/\(id)/accept", body: EmptyBody())
    }

    func removeSocialConnection(id: String) async throws -> SocialConnectionMutationDTO {
        try await delete("/social/connections/\(id)")
    }

    func refreshWorkoutPresence(clientSessionID: UUID) async throws -> SocialConnectionMutationDTO {
        try await put(
            "/social/workout-presence",
            body: WorkoutPresenceRequestDTO(clientSessionId: clientSessionID)
        )
    }

    func endWorkoutPresence(clientSessionID: UUID) async throws -> SocialConnectionMutationDTO {
        try await delete("/social/workout-presence/\(clientSessionID.uuidString.lowercased())")
    }

    func createTogetherInvitation(runID: String, recipientUserID: String? = nil, scope: String? = nil) async throws -> TogetherInvitationResponseDTO {
        try await post("/social/activity-events/\(runID)/invitations", body: TogetherInvitationRequestDTO(recipientUserId: recipientUserID, scope: scope))
    }

    func createActivityEvent(_ request: CreateActivityEventRequestDTO) async throws -> ActivityEventDetailDTO {
        try await post("/social/activity-events", body: request)
    }

    func cancelActivityEvent(id: String, scope: String = "this") async throws -> ActivityEventDetailDTO {
        try await post(
            "/social/activity-events/\(id)/cancel",
            body: [String: String](),
            queryItems: [URLQueryItem(name: "scope", value: scope)]
        )
    }

    func updateActivityEvent(id: String, _ request: UpdateActivityEventRequestDTO) async throws -> ActivityEventDetailDTO {
        try await patch("/social/activity-events/\(id)", body: request)
    }

    func inviteConnections(_ userIDs: [String], toActivityEvent id: String) async throws -> ActivityEventInvitationBatchResponseDTO {
        try await post(
            "/social/activity-events/\(id)/invitations/batch",
            body: ActivityEventInvitationBatchRequestDTO(recipientUserIds: userIDs)
        )
    }

    func deleteActivityEventInvitation(id invitationID: String, activityEventID: String) async throws -> SocialConnectionMutationDTO {
        try await delete("/social/activity-events/\(activityEventID)/invitations/\(invitationID)")
    }

    func fetchActivityEventResults(id: String) async throws -> ActivityEventResultDTO {
        try await get("/social/activity-events/\(id)/results")
    }

    func linkActivity(_ activityID: String, toActivityEvent id: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/activity-events/\(id)/link-activity", body: LinkActivityEventRequestDTO(activityId: activityID))
    }

    func startActivityEvent(id: String, startedAt: Date = Date()) async throws -> SocialConnectionMutationDTO {
        try await post("/social/activity-events/\(id)/start", body: ["startedAt": ISO8601DateFormatter().string(from: startedAt)])
    }

    func markActivityEventWithoutRecording(id: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/activity-events/\(id)/no-recording", body: EmptyBody())
    }

    func createReferralLink() async throws -> ReferralLinkResponseDTO {
        try await post("/social/referrals", body: EmptyBody())
    }

    func claimReferral(code: String) async throws -> ReferralClaimResponseDTO {
        try await post("/social/referrals/\(code)/claim", body: EmptyBody())
    }

    func fetchRewardsStatus() async throws -> RewardsStatusDTO {
        try await get("/rewards")
    }

    func claimInvitationCode(_ code: String) async throws -> RewardRedemptionDTO {
        try await post("/rewards/referrals/claim", body: RewardCodeRequestDTO(code: code))
    }

    func redeemEntitlementCode(_ code: String) async throws -> RewardRedemptionDTO {
        try await post("/rewards/codes/redeem", body: RewardCodeRequestDTO(code: code))
    }

    func reconcileSubscription() async throws -> SubscriptionReconciliationDTO {
        try await post("/rewards/subscription/reconcile", body: EmptyBody())
    }

    func reactToTogetherPost(postID: String, type: String) async throws -> TogetherReactionDTO {
        try await post("/social/posts/\(postID)/reactions", body: TogetherReactionRequestDTO(type: type))
    }

    func cheerSocialPost(postID: String) async throws -> TogetherReactionDTO {
        try await put("/social/posts/\(postID)/cheer", body: EmptyBody())
    }

    func removeCheerFromSocialPost(postID: String) async throws -> SocialConnectionMutationDTO {
        try await delete("/social/posts/\(postID)/cheer")
    }

    func fetchSocialPostPhotos(postID: String) async throws -> TogetherActivityPhotosResponseDTO {
        try await get("/social/posts/\(postID)/photos")
    }

    func fetchSocialComments(postID: String) async throws -> TogetherCommentsResponseDTO {
        try await get("/social/posts/\(postID)/comments")
    }

    func commentOnSocialPost(postID: String, body: String) async throws -> TogetherCommentDTO {
        try await post("/social/posts/\(postID)/comments", body: TogetherCommentRequestDTO(body: body))
    }

    func deleteSocialComment(id: String) async throws -> SocialConnectionMutationDTO {
        try await delete("/social/comments/\(id)")
    }

    func shareSocialActivity(activityID: String, caption: String?) async throws -> TogetherPostDTO {
        try await post(
            "/social/activity-shares",
            body: SocialActivityShareRequestDTO(activityId: activityID, caption: caption, visibility: "connections")
        )
    }

    func updateSocialPostMapVisibility(postID: String, hideRouteEndpoints: Bool) async throws -> TogetherPostDTO {
        try await patch("/social/posts/\(postID)/map-visibility", body: ["hideRouteEndpoints": hideRouteEndpoints])
    }

    func deleteSocialPost(id: String) async throws -> SocialConnectionMutationDTO {
        try await delete("/social/posts/\(id)")
    }

    func reportSocialContent(_ request: SocialReportRequestDTO) async throws -> SocialReportResponseDTO {
        try await post("/social/reports", body: request)
    }

    func blockSocialUser(id: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/users/\(id)/block", body: EmptyBody())
    }

    func fetchSocialBlocks() async throws -> SocialBlocksResponseDTO {
        try await get("/social/blocks")
    }

    func unblockSocialUser(id: String) async throws -> SocialConnectionMutationDTO {
        try await delete("/social/users/\(id)/block")
    }

    func fetchSocialNotifications() async throws -> SocialNotificationsResponseDTO {
        try await get("/social/notifications")
    }

    func markSocialNotificationsRead() async throws -> SocialConnectionMutationDTO {
        try await post("/social/notifications/read-all", body: EmptyBody())
    }

    func registerPushDevice(_ request: PushDeviceRegistrationDTO) async throws -> SocialConnectionMutationDTO {
        try await put("/notifications/devices", body: request)
    }

    func unregisterPushDevice(token: String) async throws -> SocialConnectionMutationDTO {
        try await delete("/notifications/devices/\(token.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? token)")
    }

    func fetchSocialGroups(scope: String = "mine", query: String? = nil, city: String? = nil, cursor: String? = nil) async throws -> SocialGroupsResponseDTO {
        try await get("/social/groups", queryItems: [
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "query", value: query?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? query?.trimmingCharacters(in: .whitespacesAndNewlines) : nil),
            URLQueryItem(name: "city", value: city?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? city?.trimmingCharacters(in: .whitespacesAndNewlines) : nil),
            URLQueryItem(name: "cursor", value: cursor),
        ])
    }

    func joinSocialGroup(id: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/groups/\(id)/join-requests", body: EmptyBody())
    }

    func leaveSocialGroup(id: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/groups/\(id)/leave", body: EmptyBody())
    }

    func fetchOpenRoomInvitation(eventID: String? = nil) async throws -> OpenRoomInvitationResponse {
        try await get("/social/activity-events/open-room", queryItems: eventID.map { [URLQueryItem(name: "activityEventId", value: $0)] } ?? [], headers: ["Cache-Control": "no-cache"])
    }

    func setWeeklyRunGuestLink(id: String, enabled: Bool) async throws -> WeeklyRunGuestsDTO {
        if enabled { return try await post("/social/activity-events/\(id)/guest-link", body: [String: String]()) }
        return try await delete("/social/activity-events/\(id)/guest-link")
    }

    func fetchActivityEvent(id: String) async throws -> ActivityEventDetailDTO {
        try await get("/social/activity-events/\(id)", headers: ["Cache-Control": "no-cache"])
    }

    func joinActivityEvent(id: String, attendanceMode: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/activity-events/\(id)/rsvp", body: ActivityEventAttendanceRequestDTO(attendanceMode: attendanceMode))
    }

    func setActivityEventArrival(id: String, arrived: Bool) async throws -> SocialConnectionMutationDTO {
        try await post("/social/activity-events/\(id)/arrival", body: ["arrived": arrived])
    }

    func setActivityEventFinish(id: String, finished: Bool) async throws -> SocialConnectionMutationDTO {
        try await post("/social/activity-events/\(id)/finish", body: ["finished": finished])
    }

    func leaveActivityEvent(id: String) async throws -> SocialConnectionMutationDTO {
        try await delete("/social/activity-events/\(id)/rsvp")
    }

    func acceptSocialRunInvitation(id: String, attendanceMode: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/invitations/\(id)/accept", body: ActivityEventAttendanceRequestDTO(attendanceMode: attendanceMode))
    }

    func acceptActivityEventInvitation(token: String, eventID: String? = nil, startsAt: Date? = nil) async throws -> SocialConnectionMutationDTO {
        try await post("/social/invitations/token/\(token)/accept", body: ActivityInvitationAcceptanceRequest(eventId: eventID, startsAt: startsAt.map { date in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.string(from: date)
        }))
    }

    func submitCycleTrainingSignal(_ request: CycleTrainingSignalRequestDTO) async throws -> CycleTrainingSignalResponseDTO {
        try await post("/personalization/cycle-signal", body: request)
    }

    func submitFeedback(_ request: FeedbackSubmissionRequest) async throws -> FeedbackSubmissionResponse {
        try await post("/feedback", body: request)
    }

    func fetchMyProfile() async throws -> AppUserProfileDTO {
        try await get("/auth/me")
    }

    func updateMyProfile(_ request: AppUserProfileUpdateDTO) async throws -> AppUserProfileDTO {
        try await patch("/auth/me", body: request)
    }

    func fetchDogs() async throws -> DogProfileIndexDTO {
        try await get("/dogs")
    }

    func putDog(_ dog: DogIdentity, nameChanged: Bool, photo: DogPhotoEdit) async throws -> DogProfileDTO {
        struct Body: Encodable {
            let name: String?
            let photo: DogPhotoEdit

            func encode(to encoder: Encoder) throws {
                var fields = encoder.container(keyedBy: CodingKeys.self)
                try fields.encodeIfPresent(name, forKey: .name)
                switch photo {
                case .keep: break
                case .replace(let jpeg): try fields.encode(jpeg.base64EncodedString(), forKey: .photoBase64)
                case .remove: try fields.encodeNil(forKey: .photoBase64)
                }
            }

            private enum CodingKeys: String, CodingKey { case name, photoBase64 }
        }
        let confirmed: DogProfileDTO = try await put("/dogs/\(dog.id.uuidString.lowercased())", body: Body(name: nameChanged ? dog.name : nil, photo: photo))
        guard confirmed.identity.id == dog.id else { throw URLError(.cannotParseResponse) }
        return confirmed
    }

    func fetchDogPhoto(id: UUID, revision: String) async throws -> Data {
        let (data, response) = try await getData("/dogs/\(id.uuidString.lowercased())/photo", headers: ["Accept": "image/jpeg"])
        guard (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag") == "\"\(revision)\"",
              response.mimeType == "image/jpeg", !data.isEmpty, data.count <= DogPhotoBytes.maxSize else {
            throw URLError(.cannotDecodeContentData)
        }
        return data
    }

    func archiveDog(id: UUID) async throws {
        _ = try await deleteData("/dogs/\(id.uuidString.lowercased())")
    }

    func fetchUserPreferences() async throws -> UserPreferencesResponseDTO {
        try await get("/auth/me/preferences")
    }

    func fetchAccountConfiguration() async throws -> AccountConfigurationResponse {
        try await get("/auth/me/configuration")
    }

    func patchAccountConfiguration(_ mutation: AccountConfigurationMutation) async throws -> AccountConfigurationMutationResponse {
        try await patch("/auth/me/configuration", body: mutation)
    }

    func updateUserPreferences(_ preferences: UserPreferencesSnapshotDTO) async throws -> UserPreferencesResponseDTO {
        try await put("/auth/me/preferences", body: preferences)
    }

    func uploadMyAvatar(jpegData: Data) async throws -> AppUserProfileDTO {
        try await patch(
            "/auth/me/avatar",
            body: AppUserAvatarUploadDTO(base64: jpegData.base64EncodedString(), contentType: "image/jpeg")
        )
    }

    func removeMyAvatar() async throws -> AppUserProfileDTO {
        try await delete("/auth/me/avatar")
    }

    func createAppleSession(_ request: AppleSessionRequest) async throws -> AuthSession {
        try await unauthenticatedPost("/auth/apple", body: request)
    }

    func createIdentityLinkIntent() async throws -> IdentityLinkIntentResponse {
        try await post("/auth/link-intents", body: EmptyBody())
    }

    func createDebugPersonaSession(_ request: DebugPersonaSessionRequest) async throws -> AuthSession {
        try await unauthenticatedPost("/auth/debug/persona", body: request)
    }

    func refreshSession(refreshToken: String) async throws -> AuthSession {
        #if DEBUG
        if DebugRepositorySupplementalTransport.enabled { return try await DebugRepositorySupplementalTransport.refreshSession() }
        #endif
        return try await unauthenticatedPost("/auth/refresh", body: RefreshSessionRequest(refreshToken: refreshToken))
    }

    func logout(refreshToken: String?) async throws {
        let _: LogoutResponse = try await post("/auth/logout", body: LogoutSessionRequest(refreshToken: refreshToken))
    }

    func acceptTerms(version: Int) async throws -> TermsAcceptanceResponse {
        try await post("/auth/terms/accept", body: TermsAcceptanceRequest(termsVersion: version))
    }

    func deleteMyAccount(_ request: DeleteAccountRequest) async throws {
        let _: AccountDeletionResponse = try await delete("/auth/me", body: request)
    }

    func createLiveShare(_ request: LiveShareCreateRequest) async throws -> LiveShareCreateResponse {
        try await post("/safety/live-shares", body: request)
    }

    func fetchTrustedContacts() async throws -> TrustedContactsResponse {
        try await get("/safety/trusted-contacts")
    }

    func updateTrustedContacts(_ request: TrustedContactsUpdateRequest) async throws -> TrustedContactsResponse {
        try await put("/safety/trusted-contacts", body: request)
    }

    func updateLiveShareLocation(
        shareID: String,
        request: LiveShareLocationUpdateRequest
    ) async throws -> LiveShareStatusResponse {
        try await patch("/safety/live-shares/\(shareID)/location", body: request)
    }

    func endLiveShare(shareID: String) async throws -> LiveShareStatusResponse {
        try await post("/safety/live-shares/\(shareID)/end", body: EmptyBody())
    }

    func fetchInvitedLiveShares() async throws -> InvitedLiveSharesResponse {
        try await get("/safety/live-shares/invited")
    }

    func fetchInvitedLiveShare(id: String) async throws -> InvitedLiveShareDTO {
        try await get("/safety/live-shares/invited/\(id)")
    }

    func sendVoiceCheer(shareID: String, audio: Data, durationMs: Int) async throws -> VoiceCheerReceiptDTO {
        try await post("/safety/live-shares/invited/\(shareID)/cheers", body: VoiceCheerUploadRequest(audioBase64: audio.base64EncodedString(), contentType: "audio/mp4", durationMs: durationMs))
    }

    func fetchVoiceCheers(shareID: String) async throws -> VoiceCheersResponse {
        try await get("/safety/live-shares/\(shareID)/cheers")
    }

    func markVoiceCheerPlayed(shareID: String, cheerID: String) async throws -> VoiceCheerReceiptDTO {
        try await post("/safety/live-shares/\(shareID)/cheers/\(cheerID)/played", body: EmptyBody())
    }

    func acknowledgeVoiceCheer(shareID: String, cheerID: String) async throws -> VoiceCheerReceiptDTO {
        try await post("/safety/live-shares/\(shareID)/cheers/\(cheerID)/acknowledge", body: EmptyBody())
    }

    func issueRealtimeToken(kind: String, sessionID: String) async throws -> RealtimeTokenDTO {
        try await post("/realtime/token", body: RealtimeTokenRequestDTO(kind: kind, sessionId: sessionID))
    }

    func ensureAdhocActivityEvent(_ request: AdhocActivityEventRequest) async throws -> ActivityEventDetailDTO {
        try await post("/social/activity-events/adhoc", body: request)
    }

    func activityEventInvitationContext(token: String) async throws -> ActivityEventInvitationContext {
        try await get("/social/invitations/token/\(token)", queryItems: [URLQueryItem(name: "review", value: "true")])
    }

    func closeActivityEvent(id: String) async throws -> SocialConnectionMutationDTO {
        try await post("/social/activity-events/\(id)/close", body: EmptyBody())
    }

    func joinLiveGroupRun(activityEventID: String) async throws -> LiveGroupSessionResponse {
        struct Consent: Encodable { let explicitLocationConsent = true }
        return try await post("/live/group-runs/activity-events/\(activityEventID)", body: Consent())
    }

    func fetchLiveGroupRun(sessionID: String) async throws -> LiveGroupSessionResponse {
        try await get("/live/group-runs/\(sessionID)")
    }

    func updateLiveGroupLocation(
        sessionID: String,
        request: LiveGroupLocationUpdateRequest
    ) async throws -> LiveGroupSessionResponse {
        try await patch("/live/group-runs/\(sessionID)/participants/me/location", body: request)
    }

    func leaveLiveGroupRun(sessionID: String) async throws -> LiveGroupSessionResponse {
        try await post("/live/group-runs/\(sessionID)/participants/me/leave", body: EmptyBody())
    }

    func finishLiveGroupRunParticipation(sessionID: String) async throws -> LiveGroupSessionResponse {
        try await post("/live/group-runs/\(sessionID)/participants/me/finish", body: EmptyBody())
    }



    func endLiveVoiceParticipation(eventID: String) async throws -> LiveVoiceOKDTO { try await post("/voice/contexts/group/\(eventID)/end", body: EmptyBody()) }
    func groupCoachSnapshot(eventID: String) async throws -> GroupCoachSnapshot {
        try await get("/live/group-runs/activity-events/\(eventID)/coach-view")
    }
    func liveVoiceContext(kind: String, id: String) async throws -> LiveVoiceRoomDTO {
        try await get("/voice/contexts/\(kind)/\(id)")
    }
    func liveVoiceMessages(roomID: String) async throws -> LiveVoiceFeedDTO { try await get("/voice/\(roomID)/messages") }
    func sendLiveVoice(roomID: String, request: LiveVoiceUploadDTO) async throws -> LiveVoiceIDDTO { try await post("/voice/\(roomID)/messages", body: request) }
    func markLiveVoicePlayed(roomID: String, messageID: String) async throws -> LiveVoiceOKDTO { try await post("/voice/\(roomID)/messages/\(messageID)/played", body: EmptyBody()) }
    func setLiveVoiceLeader(roomID: String, userID: String, enabled: Bool) async throws -> LiveVoiceOKDTO { try await put("/voice/\(roomID)/leaders/\(userID)", body: LiveVoiceLeaderDTO(enabled: enabled)) }

    // Sent by builds with the current Garmin privacy notice, import UX and safe history decoding.
    private static let garminLinkHeaders = ["X-Plainstride-Garmin-Capability": "ios-summary-import-v1"]

    func getGarminStatus() async throws -> GarminConnectionStatus {
        try await get("/integrations/garmin/status", headers: Self.garminLinkHeaders)
    }

    func startGarminAuthorization() async throws -> GarminAuthorizationResponse {
        try await post("/integrations/garmin/oauth/start", body: EmptyBody(), headers: Self.garminLinkHeaders)
    }

    func sendToGarmin(kind: String, sourceID: String, reverse: Bool) async throws -> GarminExportResponse {
        struct Body: Encodable { let kind: String; let sourceId: String; let reverse: Bool }
        return try await post("/integrations/garmin/export", body: Body(kind: kind, sourceId: sourceID, reverse: reverse))
    }

    func sendCourseToGarmin(course: GarminInlineCourse, reverse: Bool) async throws -> GarminExportResponse {
        struct Body: Encodable { let kind = "course"; let reverse: Bool; let course: GarminInlineCourse }
        return try await post("/integrations/garmin/export", body: Body(reverse: reverse, course: course))
    }

    func disconnectGarmin() async throws -> GarminConnectionStatus {
        try await delete("/integrations/garmin")
    }

    // MARK: - Helpers

    private func get<T: Decodable>(
        _ path: String,
        queryItems: [URLQueryItem] = [],
        headers: [String: String] = [:]
    ) async throws -> T {
        let (data, _) = try await getData(path, queryItems: queryItems, headers: headers)
        return try decoder.decode(T.self, from: data)
    }

    private func getData(
        _ path: String,
        queryItems: [URLQueryItem] = [],
        headers: [String: String] = [:]
    ) async throws -> (Data, URLResponse) {
        return try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            var req = URLRequest(url: url(for: path, queryItems: queryItems))
            configureLocale(on: &req)
            for (field, value) in headers { req.setValue(value, forHTTPHeaderField: field) }
            if let token = try await resolvedAuthToken() {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await authenticatedData(for: req)
            try validate(response: response, data: data)
            return (data, response)
        }
    }

    private func post<T: Decodable, B: Encodable>(
        _ path: String,
        body: B,
        queryItems: [URLQueryItem] = [],
        headers: [String: String] = [:]
    ) async throws -> T {
        return try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            var req = URLRequest(url: url(for: path, queryItems: queryItems))
            req.httpMethod = "POST"
            configureLocale(on: &req)
            for (field, value) in headers { req.setValue(value, forHTTPHeaderField: field) }
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token = try await resolvedAuthToken() {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = try encoder.encode(body)
            let (data, response) = try await authenticatedData(for: req)
            try validate(response: response, data: data)
            return try decoder.decode(T.self, from: data)
        }
    }

    private func unauthenticatedPost<T: Decodable, B: Encodable>(_ path: String, body: B) async throws -> T {
        var req = URLRequest(url: url(for: path))
        req.httpMethod = "POST"
        configureLocale(on: &req)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(body)
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response: response, data: data)
        return try decoder.decode(T.self, from: data)
    }

    private func patch<T: Decodable, B: Encodable>(_ path: String, body: B) async throws -> T {
        return try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            var req = URLRequest(url: url(for: path))
            req.httpMethod = "PATCH"
            configureLocale(on: &req)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token = try await resolvedAuthToken() {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = try encoder.encode(body)
            let (data, response) = try await authenticatedData(for: req)
            try validate(response: response, data: data)
            return try decoder.decode(T.self, from: data)
        }
    }

    private func put<T: Decodable, B: Encodable>(_ path: String, body: B, headers: [String: String] = [:]) async throws -> T {
        return try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            var req = URLRequest(url: url(for: path))
            req.httpMethod = "PUT"
            configureLocale(on: &req)
            for (field, value) in headers { req.setValue(value, forHTTPHeaderField: field) }
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token = try await resolvedAuthToken() {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = try encoder.encode(body)
            let (data, response) = try await authenticatedData(for: req)
            try validate(response: response, data: data)
            return try decoder.decode(T.self, from: data)
        }
    }

    private func delete<T: Decodable>(
        _ path: String,
        queryItems: [URLQueryItem] = []
    ) async throws -> T {
        let data = try await deleteData(path, queryItems: queryItems)
        return try decoder.decode(T.self, from: data)
    }

    private func deleteData(_ path: String, queryItems: [URLQueryItem] = []) async throws -> Data {
        return try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            var req = URLRequest(url: url(for: path, queryItems: queryItems))
            req.httpMethod = "DELETE"
            configureLocale(on: &req)
            if let token = try await resolvedAuthToken() {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await authenticatedData(for: req)
            try validate(response: response, data: data)
            return data
        }
    }

    private func delete<T: Decodable, B: Encodable>(_ path: String, body: B) async throws -> T {
        return try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            var req = URLRequest(url: url(for: path))
            req.httpMethod = "DELETE"
            configureLocale(on: &req)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token = try await resolvedAuthToken() { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            req.httpBody = try encoder.encode(body)
            let (data, response) = try await authenticatedData(for: req)
            try validate(response: response, data: data)
            return try decoder.decode(T.self, from: data)
        }
    }

    private func url(for path: String, queryItems: [URLQueryItem] = []) -> URL {
        let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var url = base
        for component in trimmedPath.split(separator: "/") {
            url.appendPathComponent(String(component))
        }

        guard !queryItems.isEmpty else { return url }

        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = queryItems
        return components?.url ?? url
    }

    private func resolvedAuthToken() async throws -> String? {
        try ActivityAccountBoundary.validate()
        let token = try await SessionCoordinator.shared.accessToken()
        try ActivityAccountBoundary.validate()
        return token
    }

    #if DEBUG
    func verifyRepositoryAuthentication(_ request: URLRequest, coordinator: SessionCoordinator) async throws -> (Data, URLResponse) {
        try await authenticatedData(for: request, coordinator: coordinator)
    }
    #endif

    private func requestData(for request: URLRequest, session: URLSession) async throws -> (Data, URLResponse) {
        #if DEBUG
        if DebugRepositorySupplementalTransport.enabled, request.url?.host == "repository-auth.invalid" {
            return await DebugRepositorySupplementalTransport.unauthorizedData(request)
        }
        #endif
        return try await session.data(for: request)
    }

    private func authenticatedData(
        for request: URLRequest, coordinator: SessionCoordinator = .shared, session: URLSession = .shared
    ) async throws -> (Data, URLResponse) {
        return try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            let first = try await requestData(for: request, session: session)
            try ActivityAccountBoundary.validate()
            guard (first.1 as? HTTPURLResponse)?.statusCode == 401,
                  let replacement = try await coordinator.refreshAfterUnauthorized(
                    rejectedAccessToken: request.bearerToken
                  ) else { return first }
            try ActivityAccountBoundary.validate()
            var replay = request
            replay.setValue("Bearer \(replacement)", forHTTPHeaderField: "Authorization")
            let replayed = try await requestData(for: replay, session: session)
            try ActivityAccountBoundary.validate()
            return replayed
        }
    }

    private func authenticatedBytes(
        for request: URLRequest
    ) async throws -> (URLSession.AsyncBytes, URLResponse) {
        return try await ActivityAccountBoundary.withAccount {
            try ActivityAccountBoundary.validate()
            let first = try await URLSession.shared.bytes(for: request)
            try ActivityAccountBoundary.validate()
            guard (first.1 as? HTTPURLResponse)?.statusCode == 401,
                  let replacement = try await SessionCoordinator.shared.refreshAfterUnauthorized(
                    rejectedAccessToken: request.bearerToken
                  ) else { return first }
            try ActivityAccountBoundary.validate()
            var replay = request
            replay.setValue("Bearer \(replacement)", forHTTPHeaderField: "Authorization")
            return try await URLSession.shared.bytes(for: replay)
        }
    }

    private func configureLocale(on request: inout URLRequest) {
        request.setValue(AppLanguage.currentIdentifier, forHTTPHeaderField: "Accept-Language")
        request.setValue(AppLanguage.currentIdentifier, forHTTPHeaderField: "X-Plainstride-Locale")
        request.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Plainstride-Time-Zone")
        request.setValue(String(2), forHTTPHeaderField: "X-Plainstride-First-Weekday")
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let payload = decodeErrorPayload(from: data)
            let message = payload?.error ?? String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Request failed."
            throw APIError.http(
                statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1,
                message: message,
                code: payload?.code
            )
        }
    }

    private func decodeErrorPayload(from data: Data) -> APIErrorPayload? {
        guard !data.isEmpty else { return nil }
        return try? decoder.decode(APIErrorPayload.self, from: data)
    }

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: value) { return date }
            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: value) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date: \(value)")
        }
        return d
    }()

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private struct EmptyBody: Encodable {}
}

// MARK: - Private measurements

extension APIClient {
    private static let measurementSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    func fetchWeighIns(from: WeighInDay? = nil, to: WeighInDay? = nil, before: WeighInDay? = nil,
                       limit: Int = 100) async throws -> WeighInPage {
        let query = [
            URLQueryItem(name: "from", value: from?.label),
            URLQueryItem(name: "to", value: to?.label),
            URLQueryItem(name: "before", value: before?.label),
            URLQueryItem(name: "limit", value: String(limit))
        ].filter { $0.value != nil }
        let data = try await measurementData("/weigh-ins", query: query)
        return try decoder.decode(WeighInPage.self, from: data)
    }

    func fetchWeighIn(_ id: UUID) async throws -> WeighIn {
        let data = try await measurementData("/weigh-ins/\(id.uuidString.lowercased())")
        return try decoder.decode(WeighIn.self, from: data)
    }

    func saveWeighIn(id: UUID, current: WeighIn?, day: WeighInDay, grams: Int,
                     photo: WeighInPhotoChange) async throws -> WeighIn {
        let body = WeighInWrite(id: current == nil ? id : nil, measuredOn: day, weightGrams: grams, photo: photo)
        let path = current.map { "/weigh-ins/\($0.id.uuidString.lowercased())" } ?? "/weigh-ins"
        let data = try await measurementData(path, method: current == nil ? "POST" : "PATCH",
                                             body: try encoder.encode(body), revision: current?.revision)
        return try decoder.decode(WeighIn.self, from: data)
    }

    func deleteWeighIn(_ entry: WeighIn) async throws {
        _ = try await measurementData("/weigh-ins/\(entry.id.uuidString.lowercased())",
                                      method: "DELETE", revision: entry.revision)
    }

    func fetchWeighInPhoto(_ id: UUID) async throws -> Data {
        try await measurementData("/weigh-ins/\(id.uuidString.lowercased())/photo", jpeg: true)
    }

    private nonisolated struct MeasurementPhotoUpload: Encodable, Sendable {
        let clientPhotoId: UUID
        let purpose: MeasurementPhotoPurpose
        let base64: Data // JSONEncoder's default data strategy is base64.
    }

    func uploadMeasurementPhoto(_ photo: MeasurementPhoto, purpose: MeasurementPhotoPurpose) async throws -> String {
        struct Receipt: Decodable { let photoId: String }
        guard !photo.jpeg.isEmpty, photo.jpeg.count <= 4 * 1024 * 1024 else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        let body = try await Task.detached(priority: .userInitiated) {
            try JSONEncoder().encode(MeasurementPhotoUpload(clientPhotoId: photo.clientID, purpose: purpose, base64: photo.jpeg))
        }.value
        let data = try await measurementData("/media/measurement-photos", method: "POST", body: body)
        return try decoder.decode(Receipt.self, from: data).photoId
    }

    func fetchEquipmentDisplayPhoto(activityID: String) async throws -> Data {
        try await measurementData("/media/equipment-display/\(activityID)", jpeg: true)
    }

    func setEquipmentDisplayPhoto(activityID: String, uploadID: String?) async throws {
        struct Body: Encodable {
            let photoUploadId: String?
            enum CodingKeys: String, CodingKey { case photoUploadId }
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(photoUploadId, forKey: .photoUploadId)
            }
        }
        _ = try await measurementData("/media/equipment-display/\(activityID)", method: "PUT",
                                      body: try encoder.encode(Body(photoUploadId: uploadID)))
    }

    private func measurementData(
        _ path: String, method: String = "GET", query: [URLQueryItem] = [],
        body: Data? = nil, revision: Int? = nil, jpeg: Bool = false
    ) async throws -> Data {
        try await ActivityAccountBoundary.withAccount {
            try Task.checkCancellation()
            guard ActivityAccountBoundary.context.owner != "guest", let token = try await resolvedAuthToken() else {
                throw APIError.http(statusCode: 401, message: "Authentication required", code: nil)
            }
            var request = URLRequest(url: url(for: path, queryItems: query), timeoutInterval: 25)
            request.httpMethod = method
            configureLocale(on: &request)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(jpeg ? "image/jpeg" : "application/json", forHTTPHeaderField: "Accept")
            request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
            if let body {
                request.httpBody = body
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            if let revision { request.setValue("\"\(revision)\"", forHTTPHeaderField: "If-Match") }
            let (data, response) = try await authenticatedData(for: request, session: Self.measurementSession)
            try Task.checkCancellation()
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(status) else {
                struct StructuredError: Decodable {
                    struct Detail: Decodable { let code: String }
                    let error: Detail
                }
                let code = decodeErrorPayload(from: data)?.code
                    ?? (try? decoder.decode(StructuredError.self, from: data))?.error.code
                throw APIError.http(statusCode: status, message: "Private measurement request failed", code: code)
            }
            if jpeg {
                guard (response as? HTTPURLResponse)?.mimeType?.lowercased() == "image/jpeg",
                      !data.isEmpty, data.count <= 4 * 1024 * 1024 else { throw URLError(.cannotDecodeContentData) }
            }
            return data
        }
    }
}

nonisolated enum APIError: LocalizedError, Sendable {
    case http(statusCode: Int, message: String, code: String?)

    var errorDescription: String? {
        switch self {
        case let .http(statusCode, message, code):
            switch code {
            case "long_run_days_selection": return String(localized: "planning.long_days.selection")
            case "long_run_days_capacity": return String(localized: "planning.long_days.capacity")
            case "long_run_days_modalities": return String(localized: "planning.long_days.modalities")
            case "long_run_days_programme": return String(localized: "planning.long_days.programme")
            case "long_run_days_catalog": return String(localized: "planning.long_days.catalog")
            default: break
            }
            if code == "plan_catalog_refresh_required" { return String(localized: "plan_catalog.refresh_required") }
            if code == "planning_context_changed" { return String(localized: "planning.context_changed", defaultValue: "Your training context changed. Refresh and review your answers before creating your plan.") }
            if code == "daily_availability_conflict" { return eventText("daily_conflict") }
            if code == "running_schedule_conflict" { return String(localized: "planning.running_schedule_conflict") }
            if code == "running_baseline_required" { return String(localized: "planning.running_baseline_required") }
            if code == "programme_timeline_conflict" { return String(localized: "planning.programme_timeline_conflict") }
            if code == "programme_constraints_conflict" { return String(localized: "planning.programme_constraints_conflict") }
            if code == "goal_timeline_unrealistic" {
                return String(localized: "planning.goal_timeline_unrealistic", defaultValue: "This goal isn’t realistic from your current starting point. Choose a later race or start with a shorter-distance plan.")
            }
            return "HTTP \(statusCode): \(message)"
        }
    }
}

extension Error {
    /// Only known actionable plan validation is displayed; unrelated HTTP bodies stay hidden.
    nonisolated var planningValidationMessage: String? {
        guard let apiError = self as? APIError,
              case let .http(_, _, code) = apiError,
              let code,
              ["daily_availability_conflict", "running_baseline_required", "running_schedule_conflict", "programme_timeline_conflict", "programme_constraints_conflict", "goal_timeline_unrealistic", "long_run_days_selection", "long_run_days_capacity", "long_run_days_modalities", "long_run_days_programme", "long_run_days_catalog"].contains(code) else { return nil }
        return apiError.errorDescription
    }

    nonisolated var isPlanCatalogRefreshRequired: Bool {
        guard let apiError = self as? APIError, case let .http(_, _, code) = apiError else { return false }
        return code == "plan_catalog_refresh_required"
    }

    nonisolated var isPlanningContextChanged: Bool {
        guard let apiError = self as? APIError, case let .http(_, _, code) = apiError else { return false }
        return code == "planning_context_changed"
    }

    /// True when the server rejected the request's credentials (401). Used by
    /// callers that can safely wait out a transient auth blip and retry once.
    nonisolated var isAuthenticationRejected: Bool {
        guard let apiError = self as? APIError,
              case let .http(statusCode, _, _) = apiError else { return false }
        return statusCode == 401
    }

    nonisolated var isPermanentSessionRefreshFailure: Bool {
        guard let apiError = self as? APIError,
              case let .http(statusCode, _, code) = apiError else { return false }
        return statusCode == 401 && code == "invalid_refresh_token"
    }
}

private struct APIErrorPayload: Decodable {
    let error: String
    let code: String?
}

private struct LiveCoachCachedCueAck: Decodable {
    let contractVersion: Int
    let recorded: Bool
}

private struct LiveCoachStreamFrame {
    let type: UInt8
    let payload: Data
}

private actor LiveCoachStreamFrameReader {
    private var iterator: URLSession.AsyncBytes.Iterator
    private var buffer = Data()

    init(iterator: URLSession.AsyncBytes.Iterator) {
        self.iterator = iterator
    }

    func nextFrame() async throws -> LiveCoachStreamFrame? {
        while buffer.count < 5 {
            guard let byte = try await nextByte() else {
                if buffer.isEmpty { return nil }
                throw APIError.http(statusCode: 502, message: "Truncated live-coach stream header.", code: "invalid_stream")
            }
            buffer.append(byte)
        }
        let length = Int(buffer[1]) << 24
            | Int(buffer[2]) << 16
            | Int(buffer[3]) << 8
            | Int(buffer[4])
        guard (0...512 * 1_024).contains(length) else {
            throw APIError.http(statusCode: 502, message: "Live-coach stream frame is too large.", code: "invalid_stream")
        }
        while buffer.count < 5 + length {
            guard let byte = try await nextByte() else {
                throw APIError.http(statusCode: 502, message: "Truncated live-coach stream payload.", code: "invalid_stream")
            }
            buffer.append(byte)
        }
        let frame = LiveCoachStreamFrame(type: buffer[0], payload: Data(buffer[5..<(5 + length)]))
        buffer.removeSubrange(0..<(5 + length))
        return frame
    }

    private func nextByte() async throws -> UInt8? {
        var localIterator = iterator
        let value = try await localIterator.next()
        iterator = localIterator
        return value
    }
}

private extension URLRequest {
    var bearerToken: String? {
        guard let authorization = value(forHTTPHeaderField: "Authorization"),
              authorization.hasPrefix("Bearer ") else { return nil }
        return String(authorization.dropFirst("Bearer ".count))
    }
}

private struct AccountDeletionResponse: Decodable {
    let deleted: Bool
    let appleRevocationConfirmed: Bool?
}

private struct LogoutResponse: Decodable { let loggedOut: Bool }

private extension PlanningAPIStateResponse {
    func trainingPlanState(
        readiness: DailyReadiness?,
        fallbackRecommendation: TrainingPlanRecommendation? = nil,
        activitySuggestion: ActivitySuggestionResponse? = nil
    ) -> TrainingPlanStateResponse {
        func ordered(_ state: TrainingPlanStateResponse) -> TrainingPlanStateResponse {
            var result = state
            result.revision = revision
            return result
        }
        guard let goal, let plan else {
            return ordered(TrainingPlanStateResponse(
                activePlan: nil,
                recommendations: recommendations ?? [],
                currentWeek: nil,
                todaySuggestion: activitySuggestion?.todayTrainingSuggestion(),
                activitySuggestion: activitySuggestion,
                scheduledWorkouts: [],
                calendar: self.calendar
            ))
        }

        // Presentation dates preserve logical labels on a travelling device.
        let context = self.calendar
        let calendar = context?.calendar ?? PlanningCalendarContext.accountCalendar()
        let createdAt = APIDateParser.date(from: plan.createdAt)
            ?? APIDateParser.date(from: goal.createdAt)
            ?? Date()
        let focus = TrainingPlanFocus.apiFocus(from: goal, fallbackRecommendation: fallbackRecommendation)
        let sport = goal.activities.count > 1
            ? TrainingPlanSport.mixed
            : TrainingPlanSport.apiSport(from: goal.activities.first ?? "run")
        var workoutsByID: [String: PlanningAPIWorkout] = [:]
        for workout in (workouts ?? []) + upcoming where workoutsByID[workout.id] == nil {
            workoutsByID[workout.id] = workout
        }
        let planWorkouts = workoutsByID.values.sorted { $0.scheduledDate < $1.scheduledDate }
        let planStart = context?.planStartDate.flatMap { PlanningCalendarContext.logicalDate($0, calendar: calendar) } ?? createdAt
        let currentWeekIndex = context?.planWeekIndex ?? Self.currentWeekIndex(createdAt: planStart, calendar: calendar)
        let weekWorkouts = planWeekWorkouts(
            inPlanWeek: currentWeekIndex,
            createdAt: planStart,
            calendar: calendar,
            planWorkouts: planWorkouts
        )
        let scheduledWorkouts = weekWorkouts.map { $0.trainingPlanWorkout() }
        let planSchedule = planWorkouts.filter { workout in
            guard APIDateParser.planningDate(from: workout.scheduledDate, calendar: calendar) != nil else { return false }
            return !["cancelled", "canceled", "superseded", "rest"].contains(workout.status.lowercased())
        }.map { $0.trainingPlanWorkout() }
        let notificationWorkouts = upcoming.compactMap { workout -> ScheduledWorkoutReminder? in
            guard !["completed", "cancelled", "canceled", "skipped", "rest"].contains(workout.status.lowercased()),
                  let scheduledDate = APIDateParser.planningDate(from: workout.scheduledDate) else { return nil }
            return ScheduledWorkoutReminder(
                id: "\(plan.id)-\(workout.id)",
                workoutID: workout.id,
                date: scheduledDate,
                title: workout.title,
                durationSeconds: workout.durationSeconds,
                sport: TrainingPlanSport.apiSport(from: workout.modality),
                source: "planning_state"
            )
        }
        let eventWeeks = goal.targetDate.flatMap { APIDateParser.planningDate(from: $0) }.map {
            max(1, Int(ceil(Double((calendar.dateComponents([.day], from: calendar.dateInterval(of: .weekOfYear, for: planStart)?.start ?? calendar.startOfDay(for: planStart), to: $0).day ?? 0) + 1) / 7.0)))
        }
        let goalDurationWeeks = plan.source == "generated" ? goal.reviewHorizonWeeks ?? eventWeeks : nil
        let durationWeeks = currentVersion?.engineDecision?.nominalSourceWeeks
            ?? fallbackRecommendation?.durationWeeks
            ?? goalDurationWeeks
            ?? Self.estimatedDurationWeeks(createdAt: createdAt, workouts: planWorkouts, calendar: calendar)
        let sessionsPerWeek = goal.daysPerWeekTarget
            ?? fallbackRecommendation?.sessionsPerWeek
            ?? max(1, scheduledWorkouts.count)
        let targetWeeklyMinutes = fallbackRecommendation?.targetWeeklyMinutes
            ?? max(20, scheduledWorkouts.filter { !$0.isOptional }.reduce(0) { $0 + $1.durationMinutesRounded })
        let longSessionMinutes = goal.maxSessionMinutes
            ?? fallbackRecommendation?.longSessionMinutes
            ?? max(20, upcoming.map { Int(ceil(Double($0.durationSeconds) / 60.0)) }.max() ?? 30)

        let activePlan = ActiveTrainingPlan(
            id: plan.id,
            templateID: fallbackRecommendation?.template.id ?? "adaptive-\(goal.id)",
            focus: focus,
            sport: sport,
            titleKey: fallbackRecommendation?.template.titleKey ?? focus.adaptiveTitleKey,
            subtitle: currentVersion?.localizedSummary ?? "Adaptive plan generated from your recent training.",
            durationWeeks: durationWeeks,
            sessionsPerWeek: sessionsPerWeek,
            targetWeeklyMinutes: targetWeeklyMinutes,
            longSessionMinutes: longSessionMinutes,
            createdAt: createdAt,
            calendar: context,
            raceGoal: goal.type == "eventPreparation" ? SavedRaceGoal(id: goal.id, targetDate: goal.targetDate, targetDistanceMeters: goal.targetDistanceMeters, eventIntent: goal.eventIntent ?? "finish", targetTimeSeconds: goal.targetTimeSeconds, daysPerWeekTarget: sessionsPerWeek, maxSessionMinutes: longSessionMinutes, shortRunSessions: goal.shortRunSessions ?? false, optionalMobility: goal.optionalMobility ?? false, editable: plan.source == "generated", weekdaySessionMinutes: goal.weekdaySessionMinutes, enduranceContext: goal.enduranceContext, preferredDays: goal.preferredDays) : nil,
            runningBenchmark: goal.activities.contains("run") ? RunningBenchmarkContext(goalID: goal.id, fitness: goal.currentRunningFitness) : nil,
            roadmap: roadmap,
            plannedSchedule: planSchedule,
            programmeProgress: goal.activities.contains("run") ? currentVersion?.engineDecision : nil,
            availability: plan.availability
        )

        let completedWorkouts = weekWorkouts.filter { $0.status == "completed" }
        let completedSessions = completedWorkouts.filter { $0.prescription?.optional != true }.count
        let completedMinutes = completedWorkouts.filter { $0.prescription?.optional != true }.reduce(0) { $0 + Int(ceil(Double($1.durationSeconds) / 60.0)) }
        let targetMinutes = scheduledWorkouts.filter { !$0.isOptional }.reduce(0) { $0 + $1.durationMinutesRounded }
        let targetSessions = scheduledWorkouts.filter { !$0.isOptional }.count
        let progressPercent = min(
            1,
            max(
                Double(completedSessions) / Double(max(1, targetSessions)),
                Double(completedMinutes) / Double(max(1, targetMinutes))
            )
        )
        let weekSnapshot = TrainingPlanWeekSnapshot(
            calendar: context,
            currentWeekIndex: context != nil || currentVersion?.engineDecision?.programme != nil ? currentWeekIndex : min(currentWeekIndex, durationWeeks),
            totalWeeks: durationWeeks,
            completedSessions: completedSessions,
            targetSessions: targetSessions,
            completedMinutes: completedMinutes,
            targetMinutes: targetMinutes,
            progressPercent: progressPercent,
            summaryLine: TrainingPlanWeekSnapshot.progressSummary(completedSessions: completedSessions, targetSessions: targetSessions, completedMinutes: completedMinutes, targetMinutes: targetMinutes),
            guideLine: guideLine(fallbackFocus: focus),
            focus: BuiltinWorkoutText.localized(plan.currentPhase.capitalized),
            weekSummary: currentVersion?.localizedSummary ?? "This week is being generated from your current training data.",
            scheduledWorkouts: scheduledWorkouts,
            notes: latestAdjustment.map { [$0.message == "plan.adjust.applied" ? planAdjustText("applied") : String(localized: String.LocalizationValue($0.message))] } ?? []
        )

        // Keep Today tied to the account-local scheduled date. Upcoming workouts
        // remain available in Plan Details and reminders, never as today's session.
        let todayDate = calendar.startOfDay(for: Date())
        let apiWorkout = today.flatMap { candidate -> PlanningAPIWorkout? in
            guard let scheduledDate = APIDateParser.planningDate(from: candidate.scheduledDate, calendar: calendar),
                  calendar.isDate(scheduledDate, inSameDayAs: todayDate) else { return nil }
            return candidate
        }
        let stalePlanFallback = activePlan != nil && activitySuggestion?.relationship == "planFallback"
        let todaySuggestion: TodayTrainingSuggestion?
        if !stalePlanFallback, let activityTodaySuggestion = activitySuggestion?.todayTrainingSuggestion() {
            todaySuggestion = activityTodaySuggestion
        } else if stalePlanFallback {
            todaySuggestion = nil
        } else if activitySuggestion?.shouldSuppressLocalSuggestion == true {
            todaySuggestion = nil
        } else if let apiWorkout {
            todaySuggestion = makeTodaySuggestion(
                for: apiWorkout.trainingPlanWorkout(dayLabel: "Today"),
                apiWorkout: apiWorkout,
                readiness: readiness
            )
        } else {
            todaySuggestion = nil
        }

        return ordered(TrainingPlanStateResponse(
            activePlan: activePlan,
            recommendations: [],
            currentWeek: weekSnapshot,
            todaySuggestion: todaySuggestion,
            activitySuggestion: stalePlanFallback ? nil : activitySuggestion,
            scheduledWorkouts: notificationWorkouts,
            calendar: context
        ))
    }

    private func planWeekWorkouts(
        inPlanWeek weekIndex: Int,
        createdAt: Date,
        calendar: Calendar,
        planWorkouts: [PlanningAPIWorkout]
    ) -> [PlanningAPIWorkout] {
        let planStart = calendar.dateInterval(of: .weekOfYear, for: createdAt)?.start ?? calendar.startOfDay(for: createdAt)
        guard let weekStart = calendar.date(byAdding: .day, value: (weekIndex - 1) * 7, to: planStart),
              let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) else {
            return planWorkouts
        }
        return planWorkouts.filter { workout in
            guard let scheduledDate = APIDateParser.planningDate(from: workout.scheduledDate, calendar: calendar) else { return false }
            return scheduledDate >= weekStart && scheduledDate < weekEnd
        }
    }

    private func guideLine(fallbackFocus: TrainingPlanFocus) -> String {
        if let adjustmentLine = localizedAdjustmentLine {
            return adjustmentLine
        }

        if planningStatus == "reassessing" {
            return "I am checking the latest training data before locking in the next adjustment."
        }

        switch athleteState?.fatigueRisk {
        case "high":
            return "The plan is watching fatigue today, so keep this one controlled."
        case "medium":
            return "There is useful work here, but the win is staying smooth."
        default:
            return "This session is matched to the current \(fallbackFocus.shortTitle.lowercased()) plan."
        }
    }

    private var localizedAdjustmentLine: String? {
        guard let latestAdjustment else { return nil }
        switch latestAdjustment.eventType {
        case "workoutMissed":
            return String(
                localized: "today.race_goal.missed"
            )
        case "workoutSkipped":
            return String(
                localized: "today.race_goal.missed"
            )
        default:
            return String(localized: String.LocalizationValue(latestAdjustment.message))
        }
    }

    private func makeTodaySuggestion(
        for workout: TrainingPlanWorkout,
        apiWorkout: PlanningAPIWorkout,
        readiness: DailyReadiness?
    ) -> TodayTrainingSuggestion? {
        guard let sport = SportType.apiSport(from: apiWorkout.modality) else { return nil }
        let lowReadiness = readiness == .lowEnergy || readiness == .stressed
        let adjustmentLine = localizedAdjustmentLine
            ?? (lowReadiness ? "Dialed in around today's readiness." : nil)
        let guideLine = localizedAdjustmentLine ?? workout.guideCue
        let suggestion = SuggestedSession(
            id: "plan-\(apiWorkout.id)",
            sport: sport,
            title: workout.title,
            durationLabel: workout.durationLabel,
            activityLabel: workout.kind.displayName,
            framing: workout.purpose,
            guideLine: guideLine,
            startLabel: "Start now",
            targetDistanceMeters: workout.targetCalories == nil ? workout.targetDistanceMeters : nil,
            targetDurationSeconds: workout.targetCalories == nil ? workout.durationSeconds : nil,
            targetCalories: workout.targetCalories,
            estimatedDistanceMeters: workout.targetCalories == nil ? nil : workout.targetDistanceMeters,
            estimatedDurationSeconds: workout.targetCalories == nil ? nil : workout.durationSeconds,
            allowsCalorieGoal: ["easyAerobic", "recovery"].contains(apiWorkout.stimulus),
            plannedWorkoutID: apiWorkout.id,
            routeName: nil,
            workoutSteps: workout.sessionIntentSteps,
            performedWorkoutReference: apiWorkout.performedWorkoutReference
        )

        return TodayTrainingSuggestion(
            title: workout.title,
            detail: "Adaptive session • \(workout.durationLabel) • \(workout.effortLabel)",
            guideLine: guideLine,
            adjustmentLine: adjustmentLine,
            suggestedSession: suggestion,
            workout: workout,
            stepSummary: workout.stepSummary
        )
    }

    private static func currentWeekIndex(createdAt: Date, calendar: Calendar) -> Int {
        let planStart = calendar.dateInterval(of: .weekOfYear, for: createdAt)?.start ?? calendar.startOfDay(for: createdAt)
        let today = calendar.startOfDay(for: Date())
        let elapsedDays = max(0, calendar.dateComponents([.day], from: planStart, to: today).day ?? 0)
        return (elapsedDays / 7) + 1
    }

    private static func estimatedDurationWeeks(
        createdAt: Date,
        workouts: [PlanningAPIWorkout],
        calendar: Calendar
    ) -> Int {
        let lastWorkoutDate = workouts
            .compactMap { APIDateParser.planningDate(from: $0.scheduledDate) }
            .max()
        guard let lastWorkoutDate else { return 4 }
        let planStart = calendar.dateInterval(of: .weekOfYear, for: createdAt)?.start ?? calendar.startOfDay(for: createdAt)
        let lastWorkoutDay = calendar.startOfDay(for: lastWorkoutDate)
        let coveredDays = max(1, (calendar.dateComponents([.day], from: planStart, to: lastWorkoutDay).day ?? 0) + 1)
        return max(1, Int(ceil(Double(coveredDays) / 7.0)))
    }
}

private extension PlanningAPIWorkout {
    func trainingPlanWorkout(dayLabel overrideDayLabel: String? = nil) -> TrainingPlanWorkout {
        let mappedSteps = blocks.flatMap { $0.trainingPlanSteps(workoutID: id) }
        let steps = mappedSteps.isEmpty
            ? [
                TrainingPlanWorkoutStep(
                    id: "\(id)-main",
                    kind: stimulus.stepKind,
                    label: BuiltinWorkoutText.localized(title),
                    durationSeconds: durationSeconds,
                    detail: stimulus.stepDetail
                )
            ]
            : mappedSteps

        return TrainingPlanWorkout(
            id: id,
            scheduledDate: APIDateParser.planningDate(from: scheduledDate),
            title: BuiltinWorkoutText.localized(title),
            kind: stimulus.workoutKind,
            dayLabel: overrideDayLabel ?? APIDateParser.planningWeekdayLabel(from: scheduledDate),
            summary: stimulus.summaryLabel,
            purpose: stimulus.purposeLabel,
            guideCue: stimulus.guideCue,
            effortLabel: stimulus.effortLabel,
            durationSeconds: durationSeconds,
            distanceLabel: distanceMeters.map { APIDateParser.distanceLabel(meters: $0) },
            targetCalories: targetCalories,
            steps: targetCalories == nil ? steps : [],
            isOptional: prescription?.optional ?? false,
            status: status,
            scheduledDateKey: String(scheduledDate.prefix(10)),
            modality: modality,
            stimulus: stimulus,
            completionMode: completionMode
        )
    }
}

private struct PlanningWorkoutPrescription: Decodable { let optional: Bool? }

private func planStepKind(_ phase: String?, stimulus: String) -> TrainingPlanWorkoutStepKind {
    if phase == "work" {
        switch stimulus {
        case "threshold": return .tempo
        case "speed": return .interval
        default: return .run
        }
    }
    return (phase ?? stimulus).stepKind
}

private extension PlanningAPIWorkoutBlock {
    func trainingPlanSteps(workoutID: String) -> [TrainingPlanWorkoutStep] {
        if steps.isEmpty, let durationSeconds {
            return [
                TrainingPlanWorkoutStep(
                    id: "\(workoutID)-\(blockType)",
                    kind: stimulus.stepKind,
                    label: BuiltinWorkoutText.localized(blockType.capitalized),
                    durationSeconds: durationSeconds,
                    detail: stimulus.stepDetail
                )
            ]
        }

        return steps.map { step in
            TrainingPlanWorkoutStep(
                id: step.id,
                kind: step.kind.stepKind,
                label: BuiltinWorkoutText.localized(step.label),
                durationSeconds: step.durationSeconds ?? durationSeconds ?? 0,
                detail: step.detail.map(BuiltinWorkoutText.localized) ?? step.kind.stepDetail,
                rpeMin: step.target?.rpe?.first,
                rpeMax: step.target?.rpe?.last,
                estimatedPace: step.target?.paceEstimatePolicy == "reported-maximal-running-v1" ? step.target?.pace : nil
            )
        }
    }
}

private extension TrainingPlanFocus {
    static func apiFocus(
        from goal: PlanningAPIGoal,
        fallbackRecommendation: TrainingPlanRecommendation?
    ) -> TrainingPlanFocus {
        if let focus = TrainingPlanFocus(rawValue: goal.type) {
            return focus
        }

        if let targetDistanceMeters = goal.targetDistanceMeters {
            if targetDistanceMeters >= 40_000 { return .marathon }
            if targetDistanceMeters >= 20_000 { return .halfMarathon }
            if targetDistanceMeters >= 15_000 { return .tenMile }
            if targetDistanceMeters >= 9_000 { return .tenK }
            if targetDistanceMeters >= 4_000 { return .fiveK }
        }

        let loweredType = goal.type.lowercased()
        if loweredType.contains("comeback") { return .comeback }
        if loweredType.contains("marathon"), !loweredType.contains("half") { return .marathon }
        if loweredType.contains("half") { return .halfMarathon }
        if loweredType.contains("10k") { return .tenK }
        if loweredType.contains("5k") { return .fiveK }
        return fallbackRecommendation?.template.focus ?? .consistency
    }

    var targetDistanceMeters: Double? {
        switch self {
        case .fiveK: return 5_000
        case .tenK: return 10_000
        case .tenMile: return 16_093.4
        case .halfMarathon: return 21_097.5
        case .marathon: return 42_195
        case .consistency, .comeback: return nil
        }
    }

    var adaptiveTitleKey: String {
        switch self {
        case .consistency: return "training_plan.title.adaptive_consistency"
        case .comeback: return "training_plan.title.adaptive_comeback"
        case .fiveK: return "training_plan.title.adaptive_5k"
        case .tenK: return "training_plan.title.adaptive_10k"
        case .tenMile: return "training_plan.title.adaptive_10mile"
        case .halfMarathon: return "training_plan.title.adaptive_half"
        case .marathon: return "training_plan.title.adaptive_marathon"
        }
    }
}

private extension TrainingPlanSport {
    var apiPlanningModality: String {
        switch self {
        case .run: return "run"
        case .walk: return "walk"
        case .bike: return "bike"
        case .strength: return "strength"
        case .mobility: return "mobility"
        case .mixed: return "mixed"
        }
    }

    static func apiSport(from modality: String) -> TrainingPlanSport {
        switch modality {
        case "walk": return .walk
        case "bike": return .bike
        case "run": return .run
        case "strength": return .strength
        case "mobility": return .mobility
        default: return .mixed
        }
    }
}

private extension SportType {
    static func apiSport(from modality: String) -> SportType? {
        switch modality {
        case "bike": .bike
        case "walk": .walk
        case "strength": .strength
        case "mobility": .mobility
        case "run": .run
        default: nil
        }
    }
}

private extension String {
    var workoutKind: TrainingPlanWorkoutKind {
        switch self {
        case "longEndurance": return .longRun
        case "threshold": return .tempo
        case "speed": return .interval
        case "recovery": return .recovery
        case "mobility", "strength", "hypertrophy": return .crossTrain
        default: return .easy
        }
    }

    var stepKind: TrainingPlanWorkoutStepKind {
        switch self {
        case "warmup": return .warmup
        case "cooldown": return .cooldown
        case "walk": return .walk
        case "threshold": return .tempo
        case "speed": return .interval
        case "longEndurance": return .steady
        case "recovery": return .recovery
        case "mobility", "strength", "hypertrophy", "crossTrain": return .crossTrain
        case "race": return .race
        default: return .run
        }
    }

    var effortLabel: String {
        switch self {
        case "threshold", "speed": return String(localized: "Moderate")
        case "longEndurance": return String(localized: "Easy endurance")
        case "recovery", "mobility": return String(localized: "Very easy")
        default: return String(localized: "Easy")
        }
    }

    var summaryLabel: String {
        switch self {
        case "longEndurance": return String(localized: "A longer aerobic session.")
        case "threshold": return String(localized: "Controlled faster running with easy support.")
        case "speed": return String(localized: "Shorter quality work with full control.")
        case "recovery": return String(localized: "A lighter session to absorb the week.")
        case "mobility": return String(localized: "Mobility and easy movement.")
        case "strength", "hypertrophy": return String(localized: "Strength support for the plan.")
        default: return String(localized: "A steady aerobic session.")
        }
    }

    var purposeLabel: String {
        switch self {
        case "longEndurance": return String(localized: "Build durable aerobic capacity.")
        case "threshold": return String(localized: "Raise sustainable effort without overreaching.")
        case "speed": return String(localized: "Touch faster mechanics while keeping the dose small.")
        case "recovery", "mobility": return String(localized: "Protect consistency while lowering strain.")
        case "strength", "hypertrophy": return String(localized: "Support resilience for future sessions.")
        default: return String(localized: "Keep the plan moving with manageable aerobic work.")
        }
    }

    var guideCue: String {
        switch self {
        case "threshold", "speed": return String(localized: "Smooth and controlled beats forcing it today.")
        case "longEndurance": return String(localized: "Stay patient early so the finish still feels composed.")
        case "recovery", "mobility": return String(localized: "Let this feel restorative from the first minute.")
        default: return String(localized: "Keep it conversational and leave a little in reserve.")
        }
    }

    var stepDetail: String {
        switch self {
        case "threshold": return String(localized: "Comfortably hard, never strained.")
        case "speed": return String(localized: "Fast but relaxed.")
        case "longEndurance": return String(localized: "Easy enough to repeat next week.")
        case "recovery", "mobility": return String(localized: "Light and restorative.")
        default: return String(localized: "Conversational effort.")
        }
    }
}

private enum APIDateParser {
    static func date(from value: String?) -> Date? {
        guard let value else { return nil }
        if let date = fractionalFormatter.date(from: value) {
            return date
        }
        return plainFormatter.date(from: value)
    }

    static func planningDate(from value: String, calendar: Calendar = PlanningCalendarContext.accountCalendar()) -> Date? {
        guard let instant = date(from: value) else { return nil }
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = utcCalendar.dateComponents([.year, .month, .day], from: instant)
        return calendar.date(from: components)
    }

    static func planningWeekdayLabel(from value: String) -> String {
        guard let date = planningDate(from: value) else { return "Planned" }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }

    static func distanceLabel(meters: Double) -> String {
        if meters >= 1000 {
            return String(format: "%.1f km", meters / 1000)
        }
        return "\(Int(meters.rounded())) m"
    }

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

struct AssistantChatRequest: Encodable {
    let prompt: String
    let capability: String
    let context: AssistantChatAPIContext
    let messages: [AssistantChatAPIPriorMessage]
}

struct AssistantChatAPIContext: Encodable {
    let guideName: String
    let activityCount: Int
    let weeklyDistanceKilometers: Double
    let currentGoalSummary: String?
    let currentScreen: String?
    let isRecordingActive: Bool
    let timeZoneIdentifier: String
}

struct AssistantChatAPIPriorMessage: Encodable {
    let role: String
    let text: String
    let capability: String?
}

struct AssistantChatResponse: Decodable {
    let message: String
    let locale: String?
}

struct TrainingPlanStateResponse: Codable {
    var revision: Int? = nil
    var calendar: PlanningCalendarContext? = nil
    let activePlan: ActiveTrainingPlan?
    let recommendations: [TrainingPlanRecommendation]
    let currentWeek: TrainingPlanWeekSnapshot?
    let todaySuggestion: TodayTrainingSuggestion?
    let activitySuggestion: ActivitySuggestionResponse?
    let scheduledWorkouts: [ScheduledWorkoutReminder]

    init(
        activePlan: ActiveTrainingPlan?,
        recommendations: [TrainingPlanRecommendation],
        currentWeek: TrainingPlanWeekSnapshot?,
        todaySuggestion: TodayTrainingSuggestion?,
        activitySuggestion: ActivitySuggestionResponse?,
        scheduledWorkouts: [ScheduledWorkoutReminder] = [],
        calendar: PlanningCalendarContext? = nil
    ) {
        self.calendar = calendar
        self.activePlan = activePlan
        self.recommendations = recommendations
        self.currentWeek = currentWeek
        self.todaySuggestion = todaySuggestion
        self.activitySuggestion = activitySuggestion
        self.scheduledWorkouts = scheduledWorkouts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        revision = try container.decodeIfPresent(Int.self, forKey: .revision)
        calendar = try container.decodeIfPresent(PlanningCalendarContext.self, forKey: .calendar)
        activePlan = try container.decodeIfPresent(ActiveTrainingPlan.self, forKey: .activePlan)
        recommendations = try container.decodeIfPresent([TrainingPlanRecommendation].self, forKey: .recommendations) ?? []
        currentWeek = try container.decodeIfPresent(TrainingPlanWeekSnapshot.self, forKey: .currentWeek)
        todaySuggestion = try container.decodeIfPresent(TodayTrainingSuggestion.self, forKey: .todaySuggestion)
        activitySuggestion = try container.decodeIfPresent(ActivitySuggestionResponse.self, forKey: .activitySuggestion)
        scheduledWorkouts = try container.decodeIfPresent([ScheduledWorkoutReminder].self, forKey: .scheduledWorkouts) ?? []
    }
}

struct ActivitySuggestionResponse: Codable, Equatable {
    let status: String
    let source: String
    let relationship: String
    let primary: ActivitySuggestionPayload?
    let alternates: [ActivitySuggestionPayload]
    let guideLine: String
    let planningStatus: String
    let generatedAt: String
    let validForDate: String
    let validUntil: String
    let planVersionId: String?
    let planContext: ActivitySuggestionPlanContext?
    let activityWatermark: ActivitySuggestionWatermark
    let decision: ActivitySuggestionDecision
    var editContext: WorkoutEditContextDTO? = nil
    var workoutEditOperation: String? = nil
}

struct PlanRecommendationsResponse: Codable, Equatable {
    let recommendations: [TrainingPlanRecommendation]
    let source: String
    let generatedAt: Date
    let activePlanId: String?
    let catalogVersion: String?
}

struct PlannedWorkoutCompletionRequest: Encodable {
    var workoutEditId: String? = nil
    var workoutRevision: String? = nil
    let activityId: String?
    let completedAt: Date
    let durationSeconds: Int
    let distanceMeters: Double
    let targetCalories: Int?
    let energyKilocalories: Int?
    let avgPace: Double?
    let avgHeartRate: Int?
    var perceivedEffort: Int? = nil
    let completionQuality: String
}

struct ActivitySuggestionPlanContext: Codable, Equatable {
    let planId: String
    let planVersionId: String?
    let title: String?
}

struct ActivitySuggestionPayload: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let modality: String
    let stimulus: String
    let durationMinutes: Int
    let distanceMeters: Double?
    let targetCalories: Int?
    let effortLabel: String
    let intensityModel: String
    let why: String
    let steps: [String]
    let startLabel: String
    let plannedWorkoutId: String?
    let archetypeId: String?
    var catalogWorkout: StandaloneWorkout? = nil
    var effectiveWorkout: StandaloneWorkout? = nil
    var catalogVersion: Int? = nil
    var durationSeconds: Int? = nil
    var workoutEditId: String? = nil
    var workoutRevision: String? = nil
    var performedWorkoutReference: PerformedWorkoutReference? = nil
    let optional: Bool
}

struct ActivitySuggestionWatermark: Codable, Equatable {
    let lastActivityId: String?
    let lastActivityStartedAt: String?
}

struct ActivitySuggestionDecision: Codable, Equatable {
    let algorithmVersion: String
    let reasons: [String]
    let safetyFlags: [String]
}

extension ActivitySuggestionResponse {
    var recoveryChangeRecommended: Bool { decision.reasons.contains("recovery_change_recommended") }
    var recoveryAdvised: Bool { decision.reasons.contains("recovery_advised") }

    /// Safety- and recovery-oriented suggestions are the canonical Today action,
    /// even while the runner still has calibration sessions to complete.
    var shouldSupersedeCalibration: Bool {
        if status == "restRecommended" { return true }
        guard primary != nil else { return false }
        return recoveryAdvised || primary?.workoutEditId != nil || primary?.id.hasPrefix("changed-") == true || primary?.catalogWorkout != nil
            || ["optionalRecovery", "adjustedFromPlan"].contains(relationship)
    }

    var isPlanLinkedToPlan: Bool {
        planVersionId != nil
            || planContext != nil
            || source == "plan"
            || ["todayPlannedWorkout", "adjustedFromPlan", "planFallback"].contains(relationship)
            || decision.reasons.contains("active_plan_present")
            || primary?.plannedWorkoutId != nil
            || alternates.contains { $0.plannedWorkoutId != nil }
    }

    var shouldSuppressLocalSuggestion: Bool {
        status == "restRecommended" || status == "noSuggestion" || primary != nil
    }

    var isScheduledRestDay: Bool {
        decision.reasons.contains("scheduled_rest_day")
    }

    func isValid(now: Date = Date()) -> Bool {
        guard let validUntilDate = APIDateParser.date(from: validUntil) else {
            return false
        }
        return now < validUntilDate
    }

    var localizedPlanAdvice: String? {
        if decision.reasons.contains("plan_paused") { return planAdjustText("today_paused") }
        if decision.reasons.contains("temporarily_unavailable") { return planAdjustText("today_unavailable") }
        if recoveryChangeRecommended {
            return String(localized: "today.recovery.caution", defaultValue: "Recovery is recommended. Your planned workout is unchanged. Choose a recovery workout or skip today before adding more strain.")
        }
        if recoveryAdvised {
            return String(localized: "today.recovery.choice", defaultValue: "Choose a short, very easy recovery workout, or skip today. Your planned workout changes only after you apply your choice.")
        }
        if decision.reasons.contains("planned_workout_completed_today") {
            return String(localized: "today.plan.completed_recovery", defaultValue: "Today’s planned session is complete. Rest is enough; gentle movement is optional.")
        }
        if decision.reasons.contains("unlinked_activity_logged_today") {
            return String(localized: "today.plan.incomplete_after_activity", defaultValue: "An activity is logged today. This planned session is still incomplete.")
        }
        return nil
    }

    func todayTrainingSuggestion() -> TodayTrainingSuggestion? {
        primary?.todayTrainingSuggestion(guideLine: guideLine, displayAdvice: localizedPlanAdvice)
    }
}

extension ActivitySuggestionPayload {
    func todayTrainingSuggestion(guideLine: String, displayAdvice: String? = nil) -> TodayTrainingSuggestion? {
        guard let sport = SportType.apiSport(from: modality) else { return nil }
        let catalog = (effectiveWorkout ?? catalogWorkout).map { $0.withCatalogVersion(catalogVersion ?? $0.catalogVersion ?? 1) }
        let structuredEfforts = catalog.map { workout -> (work: SessionWorkoutCue.Effort?, recovery: SessionWorkoutCue.Effort?) in
            let cuesByID = workout.guideInstructions.segments.reduce(into: [String: SessionWorkoutCue.Effort]()) { result, cue in
                if result[cue.id] == nil { result[cue.id] = cue.effort }
            }
            let phases = workout.steps.compactMap { step -> (String, SessionWorkoutCue.Effort)? in
                guard let phase = step.coachingTarget?.phase.rawValue, let effort = cuesByID[step.id] else { return nil }
                return (phase, effort)
            }
            func aggregate(_ phase: String) -> SessionWorkoutCue.Effort? {
                let values = phases.filter { $0.0 == phase }.map(\.1)
                guard let min = values.map(\.rpeMin).min(), let max = values.map(\.rpeMax).max() else { return nil }
                return SessionWorkoutCue.Effort(rpeMin: min, rpeMax: max, feel: "")
            }
            return (aggregate("work"), aggregate("recovery"))
        }
        let displayEffort: String = {
            if let work = structuredEfforts?.work, let recovery = structuredEfforts?.recovery {
                let rangeFormat = String(localized: "plan.details.rpe_range", defaultValue: "RPE %1$d–%2$d")
                let workRange = String(format: rangeFormat, work.rpeMin, work.rpeMax)
                let recoveryRange = String(format: rangeFormat, recovery.rpeMin, recovery.rpeMax)
                return String(format: String(localized: "plan.details.work_recovery_effort", defaultValue: "Work %@ · Recovery %@"), workRange, recoveryRange)
            }
            if let efforts = catalog?.guideInstructions.segments.map(\.effort),
               let min = efforts.map(\.rpeMin).min(), let max = efforts.map(\.rpeMax).max() {
                return String(format: String(localized: "today.change.rpe_range", defaultValue: "RPE %1$d–%2$d"), locale: .autoupdatingCurrent, min, max)
            }
            return BuiltinWorkoutText.localized(effortLabel)
        }()
        let durationSeconds = self.durationSeconds ?? durationMinutes * 60
        let durationText = durationSeconds % 60 == 0
            ? String(format: String(localized: "activity.completed.duration.format", defaultValue: "%d min"), locale: .autoupdatingCurrent, durationSeconds / 60)
            : String(format: String(localized: "today.change.duration_seconds", defaultValue: "%1$d min %2$d sec"), locale: .autoupdatingCurrent, durationSeconds / 60, durationSeconds % 60)
        let catalogDetail = catalog.map { workout in
            workout.targetDistanceMeters.map { distance in
                String(format: String(localized: "today.change.distance_estimate", defaultValue: "%1$@ · about %2$@"), APIDateParser.distanceLabel(meters: distance), durationText)
            } ?? "\(durationText) • \(displayEffort)"
        }
        let calorieDetail = targetCalories.map { targetCalories in
            let target = String(
                format: String(localized: "activity.goal.calories.format", defaultValue: "%d kcal"),
                locale: .autoupdatingCurrent,
                targetCalories
            )
            if let distanceMeters {
                return String(
                    format: String(
                        localized: "today.calorie_goal.summary_format",
                        defaultValue: "%@ · about %@ · %d min"
                    ),
                    locale: .autoupdatingCurrent,
                    target,
                    APIDateParser.distanceLabel(meters: distanceMeters),
                    durationMinutes
                )
            }
            let duration = String(
                format: String(localized: "activity.completed.duration.format", defaultValue: "%d min"),
                locale: .autoupdatingCurrent,
                durationMinutes
            )
            return "\(target) · \(duration)"
        }
        let stepDuration = max(60, durationSeconds / max(1, steps.count))
        let workoutSteps = catalog?.steps.map { step in
            let effort = catalog?.guideInstructions.segments.first(where: { $0.id == step.id })?.effort
            return TrainingPlanWorkoutStep(id: step.id, kind: planStepKind(step.coachingTarget?.phase.rawValue, stimulus: stimulus), label: step.label, durationSeconds: step.durationSeconds, detail: step.detail ?? "", rpeMin: effort?.rpeMin, rpeMax: effort?.rpeMax,
                estimatedPace: step.coachingTarget?.paceEstimatePolicy == "reported-maximal-running-v1" ? step.coachingTarget?.pace.map { RunningPhasePace(targetSecondsPerKilometer: $0.targetSecondsPerKilometer, fasterToleranceSeconds: $0.fasterToleranceSeconds, slowerToleranceSeconds: $0.slowerToleranceSeconds) } : nil)
        } ?? steps.enumerated().map { index, step in
            TrainingPlanWorkoutStep(
                id: "\(id)-step-\(index)",
                kind: stimulus.stepKind,
                label: step,
                durationSeconds: stepDuration,
                detail: displayEffort
            )
        }
        let workout = TrainingPlanWorkout(
            id: plannedWorkoutId ?? id,
            title: catalog?.title ?? BuiltinWorkoutText.localized(title),
            kind: stimulus.workoutKind,
            dayLabel: "Today",
            summary: displayAdvice ?? catalog?.detail ?? why,
            purpose: displayAdvice ?? catalog?.guideInstructions.objective ?? why,
            guideCue: displayAdvice ?? catalog?.guideLine ?? guideLine,
            effortLabel: displayEffort,
            durationSeconds: durationSeconds,
            distanceLabel: distanceMeters.map { APIDateParser.distanceLabel(meters: $0) },
            targetCalories: targetCalories,
            steps: targetCalories != nil || catalog?.targetDistanceMeters != nil
                ? []
                : workoutSteps.isEmpty ? [
                    TrainingPlanWorkoutStep(
                        id: "\(id)-main",
                        kind: stimulus.stepKind,
                        label: title,
                        durationSeconds: durationSeconds,
                        detail: displayEffort
                    )
                ]
                : workoutSteps,
            isOptional: optional
        )
        let suggestion = SuggestedSession(
            id: plannedWorkoutId ?? archetypeId ?? id,
            sport: sport,
            title: catalog?.title ?? BuiltinWorkoutText.localized(title),
            durationLabel: durationText,
            activityLabel: displayEffort.lowercased(),
            framing: displayAdvice ?? why,
            guideLine: displayAdvice ?? catalog?.guideLine ?? guideLine,
            startLabel: startLabel,
            targetDistanceMeters: targetCalories == nil ? distanceMeters : nil,
            targetDurationSeconds: targetCalories == nil ? durationSeconds : nil,
            targetCalories: targetCalories,
            estimatedDistanceMeters: targetCalories == nil ? nil : distanceMeters,
            estimatedDurationSeconds: targetCalories == nil ? nil : durationSeconds,
            allowsCalorieGoal: workoutEditId == nil && modality == "run" && ["easyAerobic", "recovery"].contains(stimulus),
            plannedWorkoutID: plannedWorkoutId,
            catalogWorkout: catalogWorkout.map { $0.withCatalogVersion(catalogVersion ?? $0.catalogVersion ?? 1) },
            effectiveWorkout: effectiveWorkout.map { $0.withCatalogVersion(catalogVersion ?? $0.catalogVersion ?? 1) },
            workoutEditID: workoutEditId, workoutRevision: workoutRevision,
            performedWorkoutReference: performedWorkoutReference
        )

        return TodayTrainingSuggestion(
            title: catalog?.title ?? BuiltinWorkoutText.localized(title),
            detail: calorieDetail ?? catalogDetail ?? "\(String(localized: "\(durationMinutes) min")) • \(displayEffort)",
            guideLine: displayAdvice ?? catalog?.guideLine ?? guideLine,
            adjustmentLine: optional ? "Optional" : nil,
            suggestedSession: suggestion,
            workout: workout,
            stepSummary: catalog?.steps.map(\.label) ?? steps
        )
    }
}

/// Preserve typed array preferences in the canonical constraints JSON.
struct PlanningGoalConstraints: Encodable {
    let values: [String: String]
    let preferredLongRunDays: [String]

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for (key, value) in values { try container.encode(value, forKey: Key(stringValue: key)) }
        if !preferredLongRunDays.isEmpty {
            try container.encode(preferredLongRunDays, forKey: Key(stringValue: "preferredLongRunDays"))
        }
    }
}

struct PlanningIntakeBaselineRequest: Encodable {
    let recentSessionsPerWeek: Int
    let comfortableDurationMinutes: Int
    let recentWeeklyRunMinutes: Int?
    let source: String
}

struct PlanningGoalRequest: Encodable {
    let intakeBaseline: PlanningIntakeBaselineRequest?
    let type: String
    let activities: [String]
    let baselineContext: String
    let targetDate: String?
    let targetDistanceMeters: Double?
    let eventIntent: String?
    let targetTimeSeconds: Int?
    let reviewHorizonWeeks: Int?
    let successSignal: String?
    let goalDescription: String?
    let intakeContextVersion: String?
    let priority: String
    let preferredDays: [String]
    let daysPerWeekTarget: Int
    let maxSessionMinutes: Int
    let riskTolerance: String
    let weekdaySessionMinutes: [String: Int]?
    let enduranceContext: EnduranceContext?
    let constraints: PlanningGoalConstraints

    init(
        type: String,
        activities: [String],
        baselineContext: String,
        intakeBaseline: PlanningIntakeBaselineRequest? = nil,
        targetDate: String?,
        targetDistanceMeters: Double?,
        eventIntent: String? = nil,
        targetTimeSeconds: Int? = nil,
        reviewHorizonWeeks: Int? = nil,
        successSignal: String? = nil,
        goalDescription: String? = nil,
        intakeContextVersion: String? = nil,
        priority: String,
        preferredDays: [String],
        daysPerWeekTarget: Int,
        maxSessionMinutes: Int,
        riskTolerance: String,
        weekdaySessionMinutes: [String: Int] = [:],
        enduranceContext: EnduranceContext? = nil,
        preferredLongRunDays: [String] = [],
        constraints: [String: String]
    ) {
        self.type = type
        self.activities = activities
        self.baselineContext = baselineContext
        self.intakeBaseline = intakeBaseline
        self.targetDate = targetDate
        self.targetDistanceMeters = targetDistanceMeters
        self.eventIntent = eventIntent
        self.targetTimeSeconds = targetTimeSeconds
        self.reviewHorizonWeeks = reviewHorizonWeeks
        self.successSignal = successSignal
        self.goalDescription = goalDescription
        self.intakeContextVersion = intakeContextVersion
        self.priority = priority
        self.preferredDays = preferredDays
        self.daysPerWeekTarget = daysPerWeekTarget
        self.maxSessionMinutes = maxSessionMinutes
        self.riskTolerance = riskTolerance
        self.weekdaySessionMinutes = weekdaySessionMinutes
        self.enduranceContext = enduranceContext
        self.constraints = PlanningGoalConstraints(values: constraints, preferredLongRunDays: preferredLongRunDays)
    }

    init(recommendation: TrainingPlanRecommendation) {
        type = recommendation.template.focus.rawValue
        activities = recommendation.template.sport == .mixed
            ? ["run", "walk", "bike"]
            : [recommendation.template.sport.apiPlanningModality]
        baselineContext = "currentlyActive"
        intakeBaseline = nil
        targetDate = nil
        targetDistanceMeters = recommendation.template.focus.targetDistanceMeters
        eventIntent = nil
        targetTimeSeconds = nil
        reviewHorizonWeeks = nil
        successSignal = nil
        goalDescription = nil
        intakeContextVersion = nil
        priority = recommendation.template.focus == .comeback ? "rebuild" : "fitness"
        preferredDays = []
        daysPerWeekTarget = recommendation.sessionsPerWeek
        maxSessionMinutes = recommendation.longSessionMinutes
        riskTolerance = "balanced"
        weekdaySessionMinutes = nil
        enduranceContext = nil
        var selection = ["candidateID": recommendation.id, "templateID": recommendation.template.id]
        if let source = recommendation.selectionSource { selection["selectionSource"] = source }
        if let version = recommendation.catalogVersion { selection["catalogVersion"] = version }
        constraints = PlanningGoalConstraints(values: selection, preferredLongRunDays: [])
    }
}

struct PlanIntakeContextDTO: Decodable, Sendable {
    let contractVersion: Int
    let policyVersion: String
    let contextVersion: String
    let dataTier: String
    let evidenceState: String
    let questions: [String]
    let bodyProfile: PlanIntakeBodyProfileDTO
    let observedBaseline: PlanIntakeObservedBaselineDTO?
    let observedRunningBaseline: PlanIntakeRunningBaselineDTO?
    let suggestedSetup: PlanIntakeSuggestedSetupDTO?
    let previousSchedule: PlanIntakePreviousScheduleDTO?
    let requiredBodyFields: [String]
}

struct PlanIntakeBodyProfileDTO: Decodable, Sendable {
    let sexAtBirth: TrainingProfileSex?
    let birthDate: String?
    let heightCentimeters: Double?
    let weightKilograms: Double?
    let completeForPlanning: Bool
    let source: String
}

struct PlanIntakeRunningBaselineDTO: Decodable, Sendable {
    let weeklyMinutes: Int
    let established: Bool
}

struct PlanIntakeObservedBaselineDTO: Decodable, Sendable {
    let source: String
    let confidence: String
    let windowDays: Int
    let sessionCount: Int
    let activeWeekCount: Int
    let sessionsPerWeek: Int
    let comfortableMinutes: Int?
    let longestSessionMinutes: Int?
    let latestActivityAt: String?
    let activityMix: [String]
}

struct PlanIntakePreviousScheduleDTO: Decodable, Sendable {
    let source: String
    let preferredDays: [String]
    let sessionsPerWeek: Int
    let weekdaySessionMinutes: [String: Int]?
    let maxSessionMinutes: Int
    let requiresConfirmation: Bool
}

struct PlanIntakeSuggestedSetupDTO: Decodable, Sendable {
    struct Evidence: Decodable, Sendable {
        let windowDays: Int
        let sessionCount: Int
        let activeWeekCount: Int
    }

    let source: String
    let confidence: String
    let activities: [String]
    let baselineContext: String
    let sessionsPerWeek: Int
    let maxSessionMinutes: Int
    let preferredDays: [String]
    let evidence: Evidence
    let requiresConfirmation: Bool
}

struct PlanIntakeInterpretRequestDTO: Encodable, Sendable {
    struct Draft: Encodable, Sendable {
        let objective: String?
        let activities: [String]
        let eventDate: String?
        let eventDistanceMeters: Double?
        let eventIntent: String?
        let targetTimeSeconds: Int?
        let reviewHorizonWeeks: Int?
        let sessionsPerWeek: Int?
        let maxSessionMinutes: Int?
    }
    let message: String
    let contextVersion: String
    let draft: Draft
}

struct PlanIntakeInterpretationDTO: Decodable, Sendable {
    let objective: String?
    let activities: [String]
    let eventDate: String?
    let eventDistanceMeters: Double?
    let eventIntent: String?
    let targetTimeSeconds: Int?
    let reviewHorizonWeeks: Int?
    let goalDescription: String?
    let recognizedFields: [String]
    let assistantReply: String
}

struct OnboardingResolutionResponse: Decodable { let onboardingStatus: OnboardingStatus }

private struct PlanningReadinessRequest: Encodable {
    let energy: Int
    let soreness: Int
    let sleepQuality: Int
    let stress: Int
    let motivation: Int
    let illnessOrPain: Bool

    init(readiness: DailyReadiness) {
        switch readiness {
        case .lowEnergy:
            energy = 2
            soreness = 2
            sleepQuality = 2
            stress = 3
            motivation = 2
            illnessOrPain = false
        case .okay:
            energy = 3
            soreness = 2
            sleepQuality = 3
            stress = 2
            motivation = 3
            illnessOrPain = false
        case .ready:
            energy = 5
            soreness = 1
            sleepQuality = 4
            stress = 1
            motivation = 5
            illnessOrPain = false
        case .stressed:
            energy = 2
            soreness = 3
            sleepQuality = 2
            stress = 5
            motivation = 2
            illnessOrPain = false
        }
    }
}

private struct PlanningAPIStateResponse: Decodable {
    let revision: Int?
    let calendar: PlanningCalendarContext?
    let goal: PlanningAPIGoal?
    let roadmap: RaceGoalRoadmap?
    let plan: PlanningAPIPlan?
    let currentVersion: PlanningAPIVersion?
    let today: PlanningAPIWorkout?
    let workouts: [PlanningAPIWorkout]?
    let upcoming: [PlanningAPIWorkout]
    let recommendations: [TrainingPlanRecommendation]?
    let athleteState: PlanningAPIAthleteState?
    let latestAdjustment: PlanningAPIAdjustment?
    let planningStatus: String
}

private struct PlanningAPIGoal: Decodable {
    let id: String
    let type: String
    let activities: [String]
    let targetDistanceMeters: Double?
    let targetDate: String?
    let reviewHorizonWeeks: Int?
    let eventIntent: String?
    let targetTimeSeconds: Int?
    let currentRunningFitness: RunningBenchmarkFitness?
    let shortRunSessions: Bool?
    let optionalMobility: Bool?
    let daysPerWeekTarget: Int?
    let weekdaySessionMinutes: [String: Int]?
    let enduranceContext: EnduranceContext?
    let preferredDays: [String]?
    let maxSessionMinutes: Int?
    let createdAt: String?
}

private struct PlanningAPIPlan: Decodable {
    let id: String
    let source: String
    let currentPhase: String
    let availability: PlanAvailabilityDTO?
    let createdAt: String?
}

private struct PlanningAPIVersion: Decodable {
    var localizedSummary: String {
        summary == "Replanned for a conservative return without catch-up workouts." ? planAdjustText("return_summary") : summary
    }
    let versionNumber: Int
    let reason: String
    let summary: String
    let engineDecision: RunningProgrammeProgress?
}

private struct PlanningAPIWorkout: Decodable {
    let id: String
    let scheduledDate: String
    let modality: String
    let stimulus: String
    let title: String
    let durationSeconds: Int
    let distanceMeters: Double?
    let targetCalories: Int?
    let isKeyWorkout: Bool
    let completionMode: String?
    let status: String
    let prescription: PlanningWorkoutPrescription?
    let performedWorkoutReference: PerformedWorkoutReference?
    let blocks: [PlanningAPIWorkoutBlock]
}

private struct PlanningAPIWorkoutBlock: Decodable {
    let blockType: String
    let modality: String
    let stimulus: String
    let durationSeconds: Int?
    let distanceMeters: Double?
    let steps: [PlanningAPIWorkoutStep]
}

private struct PlanningAPIWorkoutStep: Decodable {
    let id: String
    let label: String
    let kind: String
    let durationSeconds: Int?
    let distanceMeters: Double?
    let detail: String?
    let target: PlanningAPIStepTarget?
}

private struct PlanningAPIStepTarget: Decodable {
    let rpe: [Int]?
    let pace: RunningPhasePace?
    let paceEstimatePolicy: String?
}

private struct PlanningAPIAthleteState: Decodable {
    let fatigueRisk: String
    let adherenceRate: Double
    let consistencyScore: Double
    let weeklyMinutes: Int
    let weeklyDistanceMeters: Double
}

private struct PlanningAPIAdjustment: Decodable {
    let message: String
    let eventType: String
    let createdAt: String?
}

struct ActivityUploadRequest: Encodable {
    let clientActivityId: String
    let syncSource: String
    let type: String
    let title: String
    let startedAt: Date
    let endedAt: Date
    let durationSecs: Int
    let distanceM: Double
    let elevationM: Double?
    let avgPace: Double?
    let avgHeartRate: Int?
    let energyKilocalories: Int?
    let companionType: String?
    let dogs: [DogIdentity]?
    let activityEventId: String?
    let followedRouteId: String?
    let followedRouteCompleted: Bool?
    let route: SavedRoute?
    let reflection: FinishReflection?
    let clientData: ActivityClientExtras
    let clientUpdatedAt: Date
    let recognitionContext: RecognitionContextDTO
}

struct RecognitionContextDTO: Encodable {
    let timeZoneIdentifier: String
    let firstWeekday: Int
}

struct ActivityUploadResponse: Decodable {
    let id: String
    let clientActivityId: String?
    let status: String
    let uploadedAt: Date
    let serverUpdatedAt: Date
    let groupContributions: [GroupContributionDTO]?
    let reconciliation: ActivityReconciliationReceipt
}

struct TerrainElevationCorrectionRequest: Encodable {
    let points: [TerrainElevationRequestPoint]
}

struct TerrainElevationRequestPoint: Encodable {
    let latitude: Double
    let longitude: Double
    let startsNewSegment: Bool
}

struct TerrainElevationCorrectionResponse: Decodable {
    let elevationGainMeters: Double
    let elevationsMeters: [Double]
    let algorithmVersion: String
    let approximateResolutionMeters: Double
    let attribution: TerrainElevationAttribution
}

struct TerrainElevationAttribution: Decodable {
    let provider: String
    let text: String
    let url: String
    let modified: Bool
}

struct ActivitySyncListResponse: Decodable {
    let activities: [RemoteActivityRecord]
    let hasMore: Bool
    let nextCursor: String?
}

struct RemoteActivityRecord: Decodable {
    var journal: ActivityJournalServerValue? = nil
    var completionPolicyVersion: String? = nil
    var completion: ActivityCompletionAssociation? = nil
    let id: String
    let clientActivityId: String?
    let clientData: ActivityClientExtras?
    let activityType: ActivityType
    let title: String
    let reflection: FinishReflection?
    let companionType: ActivityCompanionType?
    var dogs: [DogIdentity]? = nil
    let startedAt: Date
    let endedAt: Date
    let durationSecs: Int
    let distanceM: Double
    let avgPace: Double?
    let elevationGainM: Double?
    let route: SavedRoute?
    let clientUpdatedAt: Date?
    let deletedAt: Date?
    let createdAt: Date
    let updatedAt: Date
    let photos: [RemoteActivityPhoto]?
}

struct ActivityPhotoUploadRequest: Encodable {
    let activityId: String
    let clientPhotoId: String
    let base64: String
    let takenAt: Date
    let paceAtShot: Double?
    let hrAtShot: Int?
    let distAtShot: Double
    let latitude: Double?
    let longitude: Double?
    let captureContext: String
}

struct RemoteActivityPhoto: Decodable {
    let id: String
    let clientPhotoId: String
    let thumbnailUrl: URL?
    let takenAt: Date
    let paceAtShot: Double?
    let hrAtShot: Int?
    let distAtShot: Double?
    let latitude: Double?
    let longitude: Double?
    let captureContext: String?
    let byteSize: Int
    let sha256: String
    let createdAt: Date
    let updatedAt: Date
}

struct ActivityDeleteResponse: Decodable {
    let status: String
    let id: String?
    let deletedAt: Date?
}

struct TrustedContactsResponse: Decodable {
    let contractVersion: Int
    let contactUserIds: [String]
    let defaultContactUserId: String?
    let updatedAt: Date?
}

struct TrustedContactsUpdateRequest: Encodable {
    let contactUserIds: [String]
    let defaultContactUserId: String?
}

struct LiveShareCreateRequest: Encodable {
    let recipientUserIds: [String]
    let sport: String?
    let title: String?
    let expiresInSeconds: Int?
}

struct LiveShareCreateResponse: Decodable {
    let id: String
    let status: String
    let startedAt: Date
    let expiresAt: Date
    let voiceCheerEnabled: Bool
}

struct LiveShareLocationUpdateRequest: Encodable {
    let recordedAt: Date
    let latitude: Double
    let longitude: Double
    let altitudeM: Double?
    let accuracyM: Double?
    let elapsedSeconds: Int
    let distanceM: Double
    let currentPaceSecsPerKm: Double?
    let heartRate: Int?
}

struct LiveShareStatusResponse: Decodable {
    let id: String
    let status: String
    let startedAt: Date
    let expiresAt: Date
    let endedAt: Date?
    let lastLocationAt: Date?
}

struct InvitedLiveSharesResponse: Decodable { let sessions: [InvitedLiveShareDTO] }
struct LiveShareRunnerDTO: Decodable { let id: String; let displayName: String; let username: String; let avatarUrl: URL? }
struct LiveSharePointDTO: Decodable, Identifiable {
    var id: String { "\(recordedAt.timeIntervalSince1970)-\(latitude)-\(longitude)" }
    let recordedAt: Date; let latitude: Double; let longitude: Double; let courseDegrees: Double?

    init(recordedAt: Date, latitude: Double, longitude: Double, courseDegrees: Double? = nil) {
        self.recordedAt = recordedAt
        self.latitude = latitude
        self.longitude = longitude
        self.courseDegrees = courseDegrees
    }
}
struct InvitedLiveShareDTO: Decodable, Identifiable {
    var id: String; var status: String; var runner: LiveShareRunnerDTO; var sport: String; var title: String
    var voiceCheerEnabled: Bool; var startedAt: Date; var expiresAt: Date; var endedAt: Date?; var lastLocationAt: Date?
    var lastLocation: LiveSharePointDTO?; var routePreview: [LiveSharePointDTO]
    var elapsedSeconds: Int; var distanceM: Double; var currentPaceSecsPerKm: Double?; var heartRate: Int?
    var latestCheer: VoiceCheerReceiptDTO?
}
private struct VoiceCheerUploadRequest: Encodable { let audioBase64: String; let contentType: String; let durationMs: Int }
private struct RealtimeTokenRequestDTO: Encodable { let kind: String; let sessionId: String }
struct RealtimeTokenDTO: Decodable { let token: String; let expiresAt: Int64; let channel: String; let clientId: String }
struct VoiceCheerReceiptDTO: Decodable, Identifiable {
    let id: String
    let createdAt: Date
    let deliveredAt: Date?
    let playedAt: Date?
    let acknowledgedAt: Date?
}
struct VoiceCheersResponse: Decodable { let cheers: [VoiceCheerDTO] }
struct VoiceCheerDTO: Decodable, Identifiable {
    let id: String; let audioBase64: String; let contentType: String; let durationMs: Int; let createdAt: Date; let deliveredAt: Date
    let sender: VoiceCheerSenderDTO
    var audioData: Data? { Data(base64Encoded: audioBase64) }
}
struct VoiceCheerSenderDTO: Decodable { let id: String; let displayName: String; let avatarUrl: URL? }

struct RewardsStatusDTO: Decodable {
    let referral: RewardsReferralDTO
    let referralProgram: ReferralProgramDTO
    let bankedRewardDays: Int
    let entitlements: [CapabilityEntitlementDTO]
    let featureControls: RewardsFeatureControlsDTO
}

struct RewardsFeatureControlsDTO: Decodable {
    let paywallEnabled: Bool
    let rewardsCenterEnabled: Bool

    private enum CodingKeys: String, CodingKey { case paywallEnabled, rewardsCenterEnabled }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        paywallEnabled = try values.decode(Bool.self, forKey: .paywallEnabled)
        rewardsCenterEnabled = try values.decodeIfPresent(Bool.self, forKey: .rewardsCenterEnabled) ?? false
    }
}

struct ReferralProgramDTO: Decodable {
    let termsVersion: Int
    let inviteeRewardDays: Int
    let inviterRewardDays: Int
    let claimWindowDays: Int
    let qualifyingActivitySeconds: Int
    let inviterRewardEligible: Bool
    let foundingMember: Bool
}

struct RewardsReferralDTO: Decodable {
    let code: String
    let shareURL: URL
    let claimStatus: String?
    let qualifiedCount: Int
    let pendingCount: Int
}

struct CapabilityEntitlementDTO: Decodable, Identifiable {
    var id: String { capability }
    let capability: String
    let allowed: Bool
    let expiresAt: Date?
    let sources: [String]
}

private struct RewardCodeRequestDTO: Encodable { let code: String }
struct RewardRedemptionDTO: Decodable {
    let claimed: Bool?
    let redeemed: Bool?
    let rewardDays: Int?
    let durationDays: Int?
    let bundle: String?
}

struct SubscriptionReconciliationDTO: Decodable {
    let reconciled: Bool
    let active: Bool
    let expiresAt: Date?
}

struct AdhocActivityEventRequest: Encodable {
    let title: String
    let activityType: String
}

struct ActivityEventInvitationContext: Decodable {
    var scope: String? = nil
    let kind: String
    let review: ActivityInvitationReviewDTO?
}

struct ActivityInvitationReviewDTO: Decodable {
    let eventId: String
    let title: String
    let activityType: String?
    let startsAt: Date
    let endsAt: Date?
    let expiresAt: Date
    let groupName: String?
    let inviter: TogetherPersonDTO
    let organizer: TogetherPersonDTO?
    let participantCount: Int
    let rosterPreview: [String]?
    let meetupName: String?
    let note: String?
    let options: [Option]
    struct Option: Decodable {
        let label: String
        let distanceMeters: Double?
        let paceMinSeconds: Double?
        let paceMaxSeconds: Double?
    }
}

struct LiveGroupLocationUpdateRequest: Encodable {
    var sharingStartedAt: Date? = nil
    let recordedAt: Date
    let latitude: Double
    let longitude: Double
    let altitudeM: Double?
    let accuracyM: Double?
    let elapsedSeconds: Int
    let distanceM: Double
    let paceSecondsPerKM: Double?

    private enum CodingKeys: String, CodingKey {
        case sharingStartedAt, recordedAt, latitude, longitude, altitudeM, accuracyM
        case elapsedSeconds, distanceM, paceSecondsPerKM
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // joinedAt is an exact server-side consent generation. The API client's
        // default Date strategy drops milliseconds and invalidates that generation.
        try container.encodeIfPresent(sharingStartedAt.map(LiveLocationTimestamp.string(from:)), forKey: .sharingStartedAt)
        try container.encode(LiveLocationTimestamp.string(from: recordedAt), forKey: .recordedAt)
        try container.encode(latitude, forKey: .latitude)
        try container.encode(longitude, forKey: .longitude)
        try container.encodeIfPresent(altitudeM, forKey: .altitudeM)
        try container.encodeIfPresent(accuracyM, forKey: .accuracyM)
        try container.encode(elapsedSeconds, forKey: .elapsedSeconds)
        try container.encode(distanceM, forKey: .distanceM)
        try container.encodeIfPresent(paceSecondsPerKM, forKey: .paceSecondsPerKM)
    }
}

struct LiveGroupSessionResponse: Decodable {
    var locationAuthorizationVersion: Int? = nil
    let id: String
    let activityEventId: String
    let status: String
    let title: String?
    let sport: String?
    let creatorUserId: String
    let currentUserId: String
    let startedAt: Date
    let expiresAt: Date
    let endedAt: Date?
    let activityEventKind: String
    let eventClosedAt: Date?
    let capabilities: ActivityEventCapabilitiesDTO
    let participants: [LiveGroupParticipantResponse]
}

struct LiveGroupParticipantResponse: Decodable, Identifiable, Hashable {
    let id: String
    let userId: String
    let displayName: String
    let status: String
    let joinedAt: Date
    let leftAt: Date?
    let lastLocationAt: Date?
    let lastLocation: LiveGroupLocationResponse?
    let lastActivitySnapshot: LiveGroupActivitySnapshotResponse?
}

struct LiveGroupLocationResponse: Decodable, Hashable {
    let latitude: Double
    let longitude: Double
    let altitudeM: Double?
    let accuracyM: Double?
}

struct LiveGroupActivitySnapshotResponse: Decodable, Hashable {
    let elapsedSeconds: Int?
    let distanceM: Double?
    let paceSecondsPerKM: Double?
}

private struct ImportIdentityRequest: Encodable { let externalIDs: [String]; let sourceKind: String; let sessionIDs: [String] }
private struct ImportIdentityResponse: Decodable { let externalIDs: [String]; let sessionActivityIDs: [String] }

struct CachedActivityVersion: Encodable { let id: String; let updatedAt: Date? }
private struct CachedActivityVersions: Encodable { let records: [CachedActivityVersion] }

private struct WorkoutEditApplyResponseDTO: Decodable {
    let receipt: Receipt
    let state: PlanningAPIStateResponse
    let activitySuggestion: ActivitySuggestionResponse
    struct Receipt: Decodable { let plannedWorkoutId: String?; let workoutEditId: String; let revision: String }
}

#if DEBUG
/// Loads only developer-supplied synthetic JSON from this simulator's Documents.
enum DebugRunningPlanFixture {
    private struct Envelope: Decodable {
        let planning: PlanningAPIStateResponse
        let suggestion: ActivitySuggestionResponse
    }
    /// Uses production DTO conversion, launch recovery, durable storage and private wire encoding only.
    /// Never uploads or touches a recorder; removes only the new synthetic local row.
    static func verifyReceiptTransport() async {
        guard let session = load()?.todaySuggestion?.suggestedSession, let issued = session.performedWorkoutReference else {
            print("[planning_debug] receipt_transport_unavailable category=missing_synthetic_receipt")
            return
        }
        for modified in [false, true] {
            var saved: SavedActivity?
            do {
                let original = session.intent
                let intent = modified ? original.replacingGoal(.timeSeconds((original.targetDurationSeconds ?? 1800) + 60), unitSystem: .metric) : original
                let data = try JSONEncoder().encode(SessionWorkoutRecoverySnapshot(intent))
                let restored = try JSONDecoder().decode(SessionWorkoutRecoverySnapshot.self, from: data).intent(preparedRoute: nil, activityEvent: nil)
                let reference = restored.workoutReference?.performedWorkoutReference
                let end = Date(), duration = restored.targetDurationSeconds ?? 1800
                let activity = try await ActivityPersistence.shared.save(
                    summary: ActivitySummary(startedAt: end.addingTimeInterval(-Double(duration)), endedAt: end, durationSecs: duration, distanceM: 3000, avgPace: 420, elevationGainM: 0, trackPoints: []),
                    photos: [], activityType: .running, title: "Synthetic retained receipt", guideNudge: "", reflection: nil, goal: restored.activityGoal,
                    energyKilocalories: nil, source: .outboundRecorded, gear: nil, manualEdits: nil, indoor: nil, cadence: nil, heartRateZones: nil,
                    recordingSession: nil, activityEventID: nil, followedRoute: nil, recognitionBadgeIDs: [], companionType: nil,
                    sessionEffortRating: 4, performedWorkoutReference: reference, plannedWorkoutCompletionQuality: "completed")
                saved = activity
                let loaded = try await ActivityPersistence.shared.load().first { $0.id == activity.id }
                let copied = loaded?.withRoute(loaded?.route)
                let extras = copied.map(ActivityClientExtras.init(from:))
                let wire = try extras.map { try JSONEncoder().encode($0) }
                let reloaded = try wire.map { try JSONDecoder().decode(ActivityClientExtras.self, from: $0) }
                let exact = reference.map { value in
                    value.policyVersion == issued.policyVersion && value.issuanceId == issued.issuanceId
                        && value.revision == issued.revision && value.plannedWorkoutId == issued.plannedWorkoutId
                        && value.planVersionId == issued.planVersionId && value.workoutEditId == issued.workoutEditId
                        && value.workoutRevision == issued.workoutRevision
                } ?? false
                print("[planning_debug] receipt_transport local_variant=\(modified) same_issued_reference=\(exact) as_issued=\(reference?.performedAsIssued == true) persisted=\(reloaded?.performedWorkoutReference == reference) rating=\(reloaded?.sessionEffortRating == 4)")
                try await ActivityPersistence.shared.delete(activity)
                saved = nil
            } catch {
                print("[planning_debug] receipt_transport_failed category=local_serialization_or_persistence")
                if let saved {
                    do { try await ActivityPersistence.shared.delete(saved) }
                    catch { print("[planning_debug] receipt_cleanup_failed category=local_persistence") }
                }
            }
        }
    }
    static func load(filename: String = "planning-fixture.json") -> TrainingPlanStateResponse? {
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        do {
            let data = try Data(contentsOf: directory.appendingPathComponent(filename))
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom { value in
                let text = try value.singleValueContainer().decode(String.self)
                guard let date = APIDateParser.date(from: text) else {
                    throw DecodingError.dataCorrupted(.init(codingPath: value.codingPath, debugDescription: "Invalid fixture date"))
                }
                return date
            }
            let fixture = try decoder.decode(Envelope.self, from: data)
            return fixture.planning.trainingPlanState(readiness: nil, activitySuggestion: fixture.suggestion)
        } catch {
            print("[planning_debug] fixture_load_failed category=invalid_or_missing_fixture")
            return nil
        }
    }
}
#endif

private struct PlanChangeApplyResponseDTO: Decodable {
    let state: PlanningAPIStateResponse
    let activitySuggestion: ActivitySuggestionResponse
}

struct LiveVoicePersonDTO: Decodable, Identifiable { let id: String; let displayName: String; let isLeader: Bool?; let avatarUrl: URL? }
struct LiveVoiceRoomDTO: Decodable { var coachId: String? = nil; var role: String? = nil; var replyTargetId: String? = nil; let id: String; let kind: String; let expiresAt: Date; let isHost: Bool; let canBroadcast: Bool; let participants: [LiveVoicePersonDTO] }
struct LiveVoiceMessageDTO: Decodable, Identifiable { let id: String; let sender: LiveVoicePersonDTO; let audience: String; let audioBase64: String; let durationMs: Int; let createdAt: Date; let expiresAt: Date }
struct LiveVoiceReceiptDTO: Decodable { let deliveredAt: Date?; let playedAt: Date? }
struct LiveVoiceSentDTO: Decodable, Identifiable { let id: String; let audience: String; let recipients: [LiveVoiceReceiptDTO] }
struct LiveVoiceCompletionDTO: Decodable { let messageIds: [String]; let cheerIds: [String] }
struct LiveVoiceFeedDTO: Decodable { let completed: LiveVoiceCompletionDTO; let messages: [LiveVoiceMessageDTO]; let sent: [LiveVoiceSentDTO] }
struct LiveVoiceUploadDTO: Encodable { let clientId: String; let audience: String; let recipientId: String?; let audioBase64: String; let durationMs: Int }
struct LiveVoiceIDDTO: Decodable { let id: String; let completed: LiveVoiceCompletionDTO; let peerId: String? }
struct LiveVoiceOKDTO: Decodable { let ok: Bool }
struct LiveVoiceLeaderDTO: Encodable { let enabled: Bool }

private struct ActivityInvitationAcceptanceRequest: Encodable { let eventId: String?; let startsAt: String? }
