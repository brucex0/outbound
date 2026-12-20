package com.plainstride.outbound.feature.social

import javax.inject.Inject
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import com.plainstride.outbound.core.database.AccountCacheDao
import com.plainstride.outbound.core.database.AccountCacheEntity
import com.plainstride.outbound.core.network.*

sealed interface CachedSocialHome {
    data object Empty : CachedSocialHome
    data class Available(val value: SocialHome, val stale: Boolean) : CachedSocialHome
}

interface SocialRepository {
    fun observeHome(accountId: String, localeTag: String): Flow<CachedSocialHome>
    suspend fun removeCancelledEvent(accountId: String, localeTag: String, eventId: String)
    suspend fun refresh(accountId: String, localeTag: String, retainedConnections: SocialPage<SocialPerson> = SocialPage(emptyList())): Result<Unit>
    suspend fun refreshConnections(accountId: String, localeTag: String, retainedCount: Int): Result<SocialPage<SocialPerson>>
    suspend fun invitedLiveSessions(): Result<List<ActiveLiveSession>>
    suspend fun loadFeed(cursor: String?): Result<SocialPage<SocialPost>>
    suspend fun loadConnections(accountId: String, localeTag: String, cursor: String?): Result<SocialPage<SocialPerson>>
    suspend fun searchPeople(query: String): Result<List<SocialPerson>>
    suspend fun profile(accountId: String, id: String): Result<SocialPerson>
    fun observeProfile(accountId: String, id: String): Flow<SocialPerson?>
    suspend fun reconcileProfile(accountId: String, person: SocialPerson)
    suspend fun revokeProfile(accountId: String, personId: String, blocked: Boolean = false)
    suspend fun cacheProfilePreview(accountId: String, person: SocialPerson)
    suspend fun cachedProfilePreview(accountId: String, personId: String): SocialPerson?
    suspend fun cachePost(accountId: String, localeTag: String, post: SocialPost)
    suspend fun setCheer(postId: String, cheered: Boolean): Result<Unit>
    suspend fun loadPostPhotos(postId: String): Result<List<ActivityPhoto>>
    suspend fun downloadPostPhoto(photoId: String, thumbnail: Boolean = true): Result<ByteArray>
    suspend fun connect(personId: String): Result<ConnectionRequestResponse>
    suspend fun accept(connectionId: String): Result<Unit>
    suspend fun removeConnection(connectionId: String): Result<Unit>
    suspend fun setGroupMembership(groupId: String, joined: Boolean): Result<Unit>
    suspend fun reportPerson(personId: String, reason: ReportReason): Result<Unit>
    suspend fun reportComment(commentId: String): Result<Unit>
    suspend fun reportPost(postId: String, reason: ReportReason): Result<Unit>
    suspend fun setPostMapVisibility(postId: String, hideRouteEndpoints: Boolean): Result<SocialPost>
    suspend fun deletePost(postId: String): Result<Unit>
    suspend fun block(personId: String): Result<Unit>
    suspend fun blockedAccounts(): Result<List<BlockedAccount>>
    suspend fun unblock(personId: String): Result<Unit>
    suspend fun referralLink(): Result<ConnectionLink>
    suspend fun connectionLinkPreview(code: String): Result<ConnectionLinkPreview>
    suspend fun consumeConnectionLink(code: String): Result<ConnectionLinkResult>
    suspend fun groups(): Result<List<GroupSummary>>
    suspend fun discoverGroups(query: String?, cursor: String? = null): Result<GroupsResponse>
    suspend fun group(id: String, invitationId: String? = null): Result<GroupSummary>
    suspend fun acceptGroupInvitation(id: String): Result<GroupSummary>
    suspend fun createGroupNotice(groupId:String,title:String?,body:String,pinned:Boolean):Result<GroupSummary>
    suspend fun markGroupNoticesRead(groupId:String):Result<GroupSummary>
    suspend fun cheerGroup(id: String, recipientId: String, preset: String): Result<Unit>
    suspend fun renameGroup(id:String,name:String):Result<GroupSummary>
    suspend fun updateGroupDetails(id:String,name:String,city:String,memberActivityCreation:Boolean?=null):Result<GroupSummary>
    suspend fun updateGroupMembershipPolicy(id:String,joinPolicy:String,approvalRequired:Boolean,memberInvitesAllowed:Boolean):Result<GroupSummary>
    suspend fun reviewGroupMembership(id:String,requestId:String,approve:Boolean):Result<GroupSummary>
    suspend fun updateEvent(id:String,body:CreateEventBody):Result<SocialEvent>
    suspend fun cancelEvent(id:String,scope:String):Result<SocialEvent>
    suspend fun updateGroupCalendar(id:String,resetWeekday:Int,timeZone:String,apply:String):Result<GroupSummary>
    suspend fun updateGroupMemberRole(id:String,userId:String,role:String):Result<GroupSummary>
    suspend fun transferGroupOwnership(id:String,userId:String):Result<GroupSummary>
    suspend fun cancelGroupInvitation(id:String,invitationId:String):Result<GroupSummary>
    suspend fun setGroupCommitment(id:String,target:Int?,skipped:Boolean):Result<GroupSummary>
    suspend fun muteGroup(id:String,muted:Boolean):Result<GroupSummary>
    suspend fun leaveGroup(id:String):Result<Unit>
    suspend fun removeGroupMember(id:String,userId:String):Result<GroupSummary>
    suspend fun awards(): Result<List<RecognitionAward>>
    suspend fun comments(postId:String):Result<List<SocialComment>>
    suspend fun addComment(postId:String,body:String):Result<SocialComment>
    suspend fun deleteComment(commentId:String):Result<Unit>
    suspend fun setEventRsvp(accountId: String, eventId: String, going: Boolean, attendanceMode: String = "in_person"): Result<Unit>
    suspend fun setEventArrival(accountId: String, eventId: String, arrived: Boolean): Result<Unit>
    suspend fun setEventFinish(accountId: String, eventId: String, finished: Boolean): Result<Unit>
    suspend fun inviteToEvent(eventId:String,personId:String?):Result<EventInvitation>
    suspend fun uploadGroupImage(id:String,base64:String):Result<GroupSummary>
    suspend fun setupGroup(body:SetupGroupBody):Result<GroupSummary>
    suspend fun shareCommunity(id:String):Result<CommunityShareLink>
    suspend fun previewCommunity(token:String):Result<CommunityPreview>
    suspend fun joinCommunity(token:String):Result<CommunityJoinResult>
    suspend fun createGroup(template:String,name:String?,city:String?,memberIds:List<String>,timeZone:String?=null,idempotencyKey:String?=null,activityInterests:List<String> = emptyList()):Result<GroupSummary>
    suspend fun inviteToGroup(groupId:String,memberIds:List<String>,idempotencyKey:String):Result<GroupSummary>
    suspend fun consumeGroupInvite(token: String): Result<GroupSummary>
    suspend fun setGroupFocus(groupId: String, body: GroupFocusBody): Result<GroupSummary>
    suspend fun setGroupArchived(groupId:String,archived:Boolean):Result<GroupSummary>
    suspend fun setGuestLink(id:String, enabled:Boolean):Result<WeeklyRunGuests> = Result.failure(UnsupportedOperationException())
    suspend fun event(accountId: String, id: String): Result<SocialEvent>
    suspend fun createEvent(body:CreateEventBody):Result<SocialEvent>
    suspend fun eventResults(id:String):Result<ActivityEventResult>
    suspend fun linkActivity(eventId:String,activityId:String):Result<Unit>
    suspend fun markEventWithoutRecording(eventId:String):Result<Unit>
    suspend fun setWorkoutPresence(clientSessionId:String,active:Boolean):Result<Unit>
    suspend fun respondToInvitation(invitation:SocialInvitation,accept:Boolean):Result<Unit>
}

class OfflineFirstSocialRepository @Inject constructor(
    private val api: SocialApiService,
    private val tokens: AccessTokenProvider,
    private val cache: AccountCacheDao,
    private val photos: com.plainstride.outbound.core.data.ActivityPhotoRepository,
) : SocialRepository {
    private val mutex = Mutex()
    private val profileSnapshots = MutableStateFlow<Map<Pair<String, String>, SocialPerson>>(emptyMap())

    override fun observeHome(accountId: String, localeTag: String) = cache.observe(accountId, NAMESPACE, HOME, localeTag).map { entity ->
        val value = entity?.payloadJson?.let { runCatching { PlainstrideJson.decodeFromString<SocialHome>(it) }.getOrNull() }
        if (value == null) CachedSocialHome.Empty else CachedSocialHome.Available(value, entity.expiresAtEpochMs?.let { it <= System.currentTimeMillis() } == true)
    }

    override suspend fun removeCancelledEvent(accountId: String, localeTag: String, eventId: String) = mutex.withLock {
        val row = cache.get(accountId, NAMESPACE, HOME, localeTag) ?: return@withLock
        val home = PlainstrideJson.decodeFromString<SocialHome>(row.payloadJson)
        val updated = home.copy(
            upcomingRuns = home.upcomingRuns.filterNot { it.id == eventId },
            groups = home.groups.map { group -> group.copy(upcomingActivities = group.upcomingActivities.filterNot { it.id == eventId }) },
        )
        cache.upsert(row.copy(payloadJson = PlainstrideJson.encodeToString(updated), updatedAtEpochMs = System.currentTimeMillis()))
    }

    override suspend fun refresh(accountId: String, localeTag: String, retainedConnections: SocialPage<SocialPerson>) = mutex.withLock {
        val stored = (observeHome(accountId, localeTag).first() as? CachedSocialHome.Available)?.value
        val retained = stored?.let { SocialPage(it.connections, it.connectionNextCursor) } ?: retainedConnections
        authenticated { auth -> coroutineScope {
            val home = async { apiCall { api.home(auth) } }
            val connections = async { fetchConnections(auth, maxOf(retained.items.size, retainedConnections.items.size)) }
            val groups = async { apiCall { api.groups(auth) } }
            val awards = async { apiCall { api.awards(auth) } }
            val groupInvitations = async { apiCall { api.groupInvitations(auth) } }
            when (val core = home.await()) {
                is ApiResult.Failure -> core
                is ApiResult.Success -> {
                    val groupResult = groups.await()
                    when (groupResult) {
                        is ApiResult.Failure -> groupResult
                        is ApiResult.Success -> {
                            val connectionResult = connections.await()
                            val connectionPage = when (connectionResult) {
                                is ApiResult.Success -> SocialPage(connectionResult.value.connections.map { it.toPerson() }, connectionResult.value.nextCursor)
                                is ApiResult.Failure -> {
                                    kotlinx.coroutines.currentCoroutineContext().ensureActive()
                                    android.util.Log.w("PlainstrideSocial", "connections_refresh failed category=${connectionResult.error.code} status=${connectionResult.error.httpStatus}")
                                    // Connection availability must not prevent refreshing the feed.
                                    retained
                                }
                            }
                            if (connectionResult is ApiResult.Success) reconcileProfileConnections(accountId, connectionPage.items, connectionPage.nextCursor == null)
                            ApiResult.Success(core.value.copy(
                                connections = connectionPage.items,
                                connectionNextCursor = connectionPage.nextCursor,
                                invitations = (core.value.invitations + (groupInvitations.await() as? ApiResult.Success)?.value?.invitations.orEmpty().map { SocialInvitation(it.id,"group",it.group.name,it.sender,it.group.id,it.status) }).distinctBy(SocialInvitation::id),
                                recognitions = (awards.await() as? ApiResult.Success)?.value?.awards.orEmpty(),
                                groups = groupResult.value.groups,
                            ))
                        }
                    }
                }
            }
        } }.onSuccess { home ->
            val now = System.currentTimeMillis()
            cache.upsert(AccountCacheEntity(accountId, NAMESPACE, HOME, localeTag, PlainstrideJson.encodeToString(home), null, now, now + CACHE_TTL))
        }.map { Unit }
    }

    override suspend fun invitedLiveSessions() = authenticated { apiCall { api.invitedLiveSessions(it) } }.map { it.sessions }

    override suspend fun refreshConnections(accountId: String, localeTag: String, retainedCount: Int) = mutex.withLock {
        val cachedCount = (observeHome(accountId, localeTag).first() as? CachedSocialHome.Available)?.value?.connections?.size ?: 0
        authenticated { fetchConnections(it, maxOf(retainedCount, cachedCount)) }
            .map { response -> SocialPage(response.connections.map { it.toPerson() }, response.nextCursor) }
            .mapCatching { page -> storeConnections(accountId, localeTag, page, append = false); page }
            .onFailure { if (it is CancellationException) throw it }
    }

    /** Publish every roster response to the same Room snapshot observed by Social, Me and pickers. */
    private suspend fun storeConnections(accountId: String, localeTag: String, page: SocialPage<SocialPerson>, append: Boolean) {
        val cached = (observeHome(accountId, localeTag).first() as? CachedSocialHome.Available)?.value ?: SocialHome()
        val home = cached.copy(
            connections = if (append) (cached.connections + page.items).distinctBy { it.connectionId ?: it.id } else page.items,
            connectionNextCursor = page.nextCursor,
        )
        val row = cache.get(accountId, NAMESPACE, HOME, localeTag)
        val now = System.currentTimeMillis()
        // A roster-only refresh must not mark unrelated feed/group data fresh.
        cache.upsert(AccountCacheEntity(accountId, NAMESPACE, HOME, localeTag, PlainstrideJson.encodeToString(home), row?.etag, now, if (row == null) now else row.expiresAtEpochMs))
        // Revoke after publishing the roster, so its older feed snapshot cannot restore removed posts.
        reconcileProfileConnections(accountId, home.connections, home.connectionNextCursor == null)
    }

    private suspend fun fetchConnections(auth: String, retainedCount: Int): ApiResult<ConnectionsResponse> {
        val connections = mutableListOf<ConnectionDto>()
        var cursor: String? = null
        do {
            when (val response = apiCall { api.connections(auth, cursor) }) {
                is ApiResult.Failure -> return response
                is ApiResult.Success -> {
                    connections += response.value.connections
                    cursor = response.value.nextCursor
                }
            }
            kotlinx.coroutines.currentCoroutineContext().ensureActive()
        } while (connections.size < retainedCount && cursor != null)
        return ApiResult.Success(ConnectionsResponse(connections.distinctBy { it.id }, cursor))
    }

    private fun ConnectionDto.toPerson() = person.copy(
        relationshipDetails = SocialRelationship(id, status, direction), relationship = status,
        isActive = isInActiveWorkout, connectionId = id, connectionDirection = direction,
    )

    override suspend fun loadFeed(cursor: String?) = authenticated { apiCall { api.feed(it, cursor) } }.map { SocialPage(it.posts, it.nextCursor) }
    override suspend fun loadConnections(accountId: String, localeTag: String, cursor: String?) = mutex.withLock {
        authenticated { apiCall { api.connections(it, cursor) } }
            .map { response -> SocialPage(response.connections.map { it.toPerson() }, response.nextCursor) }
            .mapCatching { page -> storeConnections(accountId, localeTag, page, append = cursor != null); page }
            .onFailure { if (it is CancellationException) throw it }
    }
    override suspend fun searchPeople(query: String) = authenticated { apiCall { api.search(it, query.trim()) } }.map { it.people }
    override suspend fun profile(accountId: String, id: String) = mutex.withLock {
        authenticated { apiCall { api.profile(it, id) } }
            .map { it.person.copy(recognitions = it.recognitions).withRelationship() }
            .onSuccess { person ->
                storeProfile(accountId, person)
                if (person.id != accountId && person.relationship !in setOf("accepted", "connected")) {
                    clearProfileContentLocked(accountId, person.id, removeConnection = person.relationship == "none")
                }
            }
            .onFailure { error ->
                if (error is CancellationException) throw error
                if ((error as? SocialException)?.reason in setOf(SocialError.NOT_FOUND, SocialError.FORBIDDEN)) {
                    revokeProfileLocked(accountId, id, blocked = true)
                }
            }
    }
    override fun observeProfile(accountId: String, id: String) = combine(cache.observe(accountId, PROFILE, id, "und"), profileSnapshots) { row, snapshots ->
        snapshots[accountId to id] ?: row?.let { PlainstrideJson.decodeFromString<SocialPerson>(it.payloadJson) }
    }
    private suspend fun reconcileProfileConnections(accountId: String, connections: List<SocialPerson>, complete: Boolean) {
        cache.entries(accountId, PROFILE).forEach { row ->
            val person = PlainstrideJson.decodeFromString<SocialPerson>(row.payloadJson)
            if (person.id == accountId || person.relationship == "blocked") return@forEach
            val connection = connections.firstOrNull { it.id == person.id }
            if (connection != null) {
                val updated = person.withRelationship(connection.relationshipDetails)
                storeProfile(accountId, updated.copy(recognitions = if (updated.relationship in setOf("accepted", "connected")) person.recognitions else emptyList()))
            } else if (complete && person.relationship != "none") {
                revokeProfileLocked(accountId, person.id, blocked = false)
            }
        }
    }
    private suspend fun storeProfile(accountId: String, person: SocialPerson) {
        profileSnapshots.update { it + ((accountId to person.id) to person) }
        try {
            cache.upsert(AccountCacheEntity(accountId, PROFILE, person.id, "und", PlainstrideJson.encodeToString(person), null, System.currentTimeMillis(), null))
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            android.util.Log.w("PlainstrideSocial", "profile_store failed type=${error.javaClass.simpleName}")
        }
    }
    override suspend fun reconcileProfile(accountId: String, person: SocialPerson) = mutex.withLock { storeProfile(accountId, person) }
    override suspend fun revokeProfile(accountId: String, personId: String, blocked: Boolean) = mutex.withLock {
        revokeProfileLocked(accountId, personId, blocked)
    }
    private suspend fun revokeProfileLocked(accountId: String, personId: String, blocked: Boolean) {
        // Persist a tombstone for blocked/missing identities so retained profile flows close immediately.
        val person = profileSnapshots.value[accountId to personId] ?: try {
            cache.get(accountId, PROFILE, personId, "und")?.let { PlainstrideJson.decodeFromString<SocialPerson>(it.payloadJson) }
                ?: cache.get(accountId, "social.profile-preview", personId, "und")?.let { PlainstrideJson.decodeFromString<SocialPerson>(it.payloadJson) }
                ?: cache.entries(accountId, NAMESPACE).firstNotNullOfOrNull { row ->
                    val home = PlainstrideJson.decodeFromString<SocialHome>(row.payloadJson)
                    home.connections.firstOrNull { it.id == personId } ?: home.posts.firstOrNull { it.author.id == personId }?.author
                }
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            android.util.Log.w("PlainstrideSocial", "profile_revoke_identity_read failed type=${error.javaClass.simpleName}")
            null
        }
        storeProfile(accountId, (person ?: SocialPerson(personId, "")).withRelationship().copy(
            relationship = if (blocked) "blocked" else "none", recognitions = emptyList(),
            relationshipDetails = if (blocked) SocialRelationship("", "blocked", "") else null,
            connectionId = null, connectionDirection = null,
        ))
        clearProfileContentLocked(accountId, personId)
    }
    private suspend fun clearProfileContentLocked(accountId: String, personId: String, removeConnection: Boolean = true) {
        try {
            cache.delete(accountId, "social.profile-preview", personId, "und")
            cache.entries(accountId, NAMESPACE).forEach { row ->
                val home = PlainstrideJson.decodeFromString<SocialHome>(row.payloadJson)
                cache.upsert(row.copy(payloadJson = PlainstrideJson.encodeToString(home.copy(
                    connections = if (removeConnection) home.connections.filterNot { it.id == personId } else home.connections,
                    posts = home.posts.filterNot { it.author.id == personId },
                ))))
            }
            listOf("social.detail.post", "social.detail.connection").forEach { namespace ->
                cache.entries(accountId, namespace).forEach { row ->
                    val matches = if (namespace == "social.detail.post") PlainstrideJson.decodeFromString<SocialPost>(row.payloadJson).author.id == personId
                        else PlainstrideJson.decodeFromString<ConnectionLinkPreview>(row.payloadJson).person.id == personId
                    if (matches) cache.delete(accountId, namespace, row.cacheKey, row.localeTag)
                }
            }
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            android.util.Log.w("PlainstrideSocial", "profile_revoke_cache failed type=${error.javaClass.simpleName}")
        }
    }
    override suspend fun cacheProfilePreview(accountId: String, person: SocialPerson) {
        cache.upsert(AccountCacheEntity(accountId, "social.profile-preview", person.id, "und",
            PlainstrideJson.encodeToString(person), null, System.currentTimeMillis(), null))
    }
    override suspend fun cachedProfilePreview(accountId: String, personId: String): SocialPerson? {
        val row = cache.get(accountId, "social.profile-preview", personId, "und") ?: return null
        return try { PlainstrideJson.decodeFromString<SocialPerson>(row.payloadJson) }
        catch (error: kotlinx.serialization.SerializationException) {
            android.util.Log.w("PlainstrideSocial", "profile_preview_decode failed type=${error.javaClass.simpleName}")
            null
        }
    }
    override suspend fun cachePost(accountId: String, localeTag: String, post: SocialPost) = mutex.withLock {
        val row = cache.get(accountId, NAMESPACE, HOME, localeTag) ?: return@withLock
        val home = PlainstrideJson.decodeFromString<SocialHome>(row.payloadJson)
        cache.upsert(row.copy(payloadJson = PlainstrideJson.encodeToString(home.copy(
            posts = home.posts.map { if (it.id == post.id) post else it },
        ))))
    }

    override suspend fun setCheer(postId: String, cheered: Boolean) = authenticated { auth -> apiCall { if (cheered) api.cheer(auth, postId) else api.removeCheer(auth, postId) } }
    override suspend fun loadPostPhotos(postId: String) = authenticated { apiCall { api.postPhotos(it, postId) } }.map { it.photos }
    override suspend fun downloadPostPhoto(photoId: String, thumbnail: Boolean): Result<ByteArray> =
        photos.load(photoId, thumbnail).recoverCatching { error ->
            if (error is CancellationException) throw error
            val failure = (error as? com.plainstride.outbound.core.data.ActivityPhotoException)?.failure
            throw if (failure != null) SocialException(failure.toSocialError(), failure.httpStatus) else error
        }
    override suspend fun connect(personId: String) = authenticated { apiCall { api.connect(it, IdBody(personId)) } }
    override suspend fun accept(connectionId: String) = authenticated { apiCall { api.accept(it, connectionId) } }
    override suspend fun removeConnection(connectionId: String) = authenticated { apiCall { api.removeConnection(it, connectionId) } }
    override suspend fun updateGroupMembershipPolicy(id:String,joinPolicy:String,approvalRequired:Boolean,memberInvitesAllowed:Boolean)=authenticated{apiCall{api.groupMembershipPolicy(it,id,GroupMembershipPolicyBody(joinPolicy,approvalRequired,memberInvitesAllowed))}}
    override suspend fun reviewGroupMembership(id:String,requestId:String,approve:Boolean)=authenticated{apiCall{api.reviewGroupMembership(it,id,requestId,if(approve) "approve" else "deny")}}.map{it.group}
    override suspend fun updateEvent(id:String,body:CreateEventBody)=authenticated{apiCall{api.updateEvent(it,id,body)}}
    override suspend fun cancelEvent(id:String,scope:String)=authenticated{apiCall{api.cancelEvent(it,id,scope)}}
    override suspend fun setGroupMembership(groupId: String, joined: Boolean) = authenticated { auth -> apiCall { if (joined) api.joinGroup(auth, groupId) else api.leaveGroup(auth, groupId) } }
    override suspend fun reportPerson(personId: String, reason: ReportReason) = authenticated { apiCall { api.reportPost(it, ReportBody("user", personId, reason.wireValue)) } }
    override suspend fun reportComment(commentId: String) = authenticated { apiCall { api.reportPost(it, ReportBody("comment", commentId, "other")) } }
    override suspend fun reportPost(postId: String, reason: ReportReason) = authenticated { apiCall { api.reportPost(it, ReportBody("post", postId, reason.wireValue)) } }
    override suspend fun setPostMapVisibility(postId: String, hideRouteEndpoints: Boolean) = authenticated {
        apiCall { api.setPostMapVisibility(it, postId, PostMapVisibilityBody(hideRouteEndpoints)) }
    }

    override suspend fun deletePost(postId: String) = authenticated { apiCall { api.deletePost(it, postId) } }
    override suspend fun block(personId: String) = authenticated { apiCall { api.block(it, personId) } }
    override suspend fun blockedAccounts() = authenticated { apiCall { api.blocks(it) } }.map { it.blocks }
    override suspend fun unblock(personId: String) = authenticated { apiCall { api.unblock(it, personId) } }
    override suspend fun referralLink() = authenticated { apiCall { api.referralLink(it) } }
    override suspend fun connectionLinkPreview(code: String) = authenticated { apiCall { api.connectionLinkPreview(it, code) } }
        .map { preview -> preview.copy(person = preview.person.withRelationship()) }
    override suspend fun consumeConnectionLink(code: String) = authenticated { apiCall { api.consumeConnectionLink(it, code) } }
        .map { response -> response.copy(person = response.person.withRelationship(response.relationship)) }
    override suspend fun groups() = authenticated { apiCall { api.groups(it) } }.map { it.groups }
    override suspend fun discoverGroups(query: String?, cursor: String?) = authenticated { apiCall { api.groups(it, scope = "discover", query = query?.trim()?.takeIf(String::isNotEmpty), cursor = cursor) } }
    override suspend fun group(id: String, invitationId: String?) = authenticated { apiCall { api.group(it, id, invitationId) } }
    override suspend fun createGroupNotice(groupId:String,title:String?,body:String,pinned:Boolean)=authenticated{apiCall{api.createGroupNotice(it,groupId,GroupNoticeBody(title?.trim()?.takeIf(String::isNotEmpty),body.trim(),pinned=pinned))}}.map{it.group}
    override suspend fun markGroupNoticesRead(groupId:String)=authenticated{apiCall{api.markGroupNoticesRead(it,groupId)}}.map{it.group}
    override suspend fun cheerGroup(id: String, recipientId: String, preset: String) = authenticated { apiCall { api.groupCheer(it, id, CheerBody(recipientId, preset)) } }
    override suspend fun renameGroup(id:String,name:String)=authenticated{apiCall{api.renameGroup(it,id,RenameGroupBody(name=name.trim()))}}
    override suspend fun updateGroupDetails(id:String,name:String,city:String,memberActivityCreation:Boolean?)=authenticated{apiCall{api.renameGroup(it,id,RenameGroupBody(name=name.trim().ifEmpty{null},city=city.trim(),memberActivityCreation=memberActivityCreation))}}
    override suspend fun updateGroupCalendar(id:String,resetWeekday:Int,timeZone:String,apply:String)=authenticated{apiCall{api.updateGroupCalendar(it,id,GroupCalendarBody(resetWeekday,timeZone,apply))}}
    override suspend fun updateGroupMemberRole(id:String,userId:String,role:String)=authenticated{apiCall{api.updateGroupMemberRole(it,id,userId,GroupRoleBody(role))}}
    override suspend fun transferGroupOwnership(id:String,userId:String)=authenticated{apiCall{api.transferGroupOwnership(it,id,GroupTransferBody(userId))}}
    override suspend fun cancelGroupInvitation(id:String,invitationId:String)=authenticated{apiCall{api.cancelGroupInvitation(it,id,invitationId)}}.map{it.group}
    override suspend fun setGroupCommitment(id:String,target:Int?,skipped:Boolean)=authenticated{apiCall{api.groupCommitment(it,id,GroupCommitmentBody(target,skipped,clear=target == null && !skipped))}}
    override suspend fun muteGroup(id:String,muted:Boolean)=authenticated{apiCall{api.muteGroup(it,id,GroupMuteBody(muted))}}
    override suspend fun leaveGroup(id:String)=authenticated{apiCall{api.leaveGroup(it,id)}}
    override suspend fun removeGroupMember(id:String,userId:String)=authenticated{apiCall{api.removeGroupMember(it,id,userId)}}
    override suspend fun awards() = authenticated { apiCall { api.awards(it) } }.map { it.awards }
    override suspend fun comments(postId:String)=authenticated{apiCall{api.comments(it,postId)}}.map{it.comments}
    override suspend fun addComment(postId:String,body:String):Result<SocialComment>{val clean=body.trim();if(clean.isEmpty()||clean.length>500)return Result.failure(SocialException(SocialError.INVALID_RESPONSE));return authenticated{apiCall{api.comment(it,postId,CommentBody(clean))}}}
    override suspend fun deleteComment(commentId:String)=authenticated{apiCall{api.deleteComment(it,commentId)}}
    override suspend fun setEventRsvp(accountId: String, eventId: String, going: Boolean, attendanceMode: String) =
        authenticated(accountId) { auth ->
            apiCall {
                if (going) api.rsvp(auth, eventId, AttendanceBody(attendanceMode)) else api.leaveEvent(auth, eventId)
            }
        }
    override suspend fun setEventArrival(accountId: String, eventId: String, arrived: Boolean) =
        authenticated(accountId) { auth -> apiCall { api.setEventArrival(auth, eventId, EventArrivalBody(arrived)) } }
    override suspend fun setEventFinish(accountId: String, eventId: String, finished: Boolean) =
        authenticated(accountId) { auth -> apiCall { api.setEventFinish(auth, eventId, EventFinishBody(finished)) } }
    override suspend fun setGuestLink(id:String,enabled:Boolean)=authenticated{auth->apiCall{if(enabled)api.enableGuestLink(auth,id)else api.revokeGuestLink(auth,id)}}
    override suspend fun event(accountId: String, id: String) = authenticated(accountId) { apiCall { api.event(it, id) } }
    override suspend fun inviteToEvent(eventId:String,personId:String?)=authenticated{apiCall{api.inviteEvent(it,eventId,EventInviteBody(personId))}}
    override suspend fun uploadGroupImage(id:String,base64:String)=authenticated{apiCall{api.uploadGroupImage(it,id,GroupImageBody(base64))}}
    override suspend fun setupGroup(body:SetupGroupBody)=authenticated{apiCall{api.setupGroup(it,body)}}
    override suspend fun shareCommunity(id:String)=authenticated{apiCall{api.shareCommunity(it,id)}}
    override suspend fun previewCommunity(token:String)=authenticated{apiCall{api.previewCommunity(it,token)}}
    override suspend fun joinCommunity(token:String)=authenticated{apiCall{api.joinCommunity(it,token)}}
    override suspend fun createGroup(template:String,name:String?,city:String?,memberIds:List<String>,timeZone:String?,idempotencyKey:String?,activityInterests:List<String>)=authenticated{apiCall{api.createGroup(it,CreateGroupBody(template=template,name=name?.trim()?.takeIf(String::isNotEmpty),city=city?.trim()?.takeIf(String::isNotEmpty),memberUserIds=memberIds.distinct(),activityInterests=activityInterests.distinct(),timeZone=timeZone,idempotencyKey=idempotencyKey))}}
    override suspend fun inviteToGroup(groupId:String,memberIds:List<String>,idempotencyKey:String)=authenticated{apiCall{api.inviteGroup(it,groupId,GroupInviteBody(memberIds.distinct(),idempotencyKey))}}.map{it.group}
    override suspend fun consumeGroupInvite(token: String)=authenticated{apiCall{api.consumeGroupInvite(it,token)}}
    override suspend fun setGroupFocus(groupId: String, body: GroupFocusBody) = authenticated { apiCall { api.focusGroup(it, groupId, body) } }
    override suspend fun setGroupArchived(groupId:String,archived:Boolean)=authenticated{auth->apiCall{if(archived)api.archiveGroup(auth,groupId)else api.reactivateGroup(auth,groupId)}}
    override suspend fun createEvent(body:CreateEventBody)=authenticated{apiCall{api.createEvent(it,body)}}
    override suspend fun eventResults(id:String)=authenticated{apiCall{api.eventResults(it,id)}}
    override suspend fun linkActivity(eventId:String,activityId:String)=authenticated{apiCall{api.linkActivity(it,eventId,LinkActivityBody(activityId))}}
    override suspend fun markEventWithoutRecording(eventId:String)=authenticated{apiCall{api.noRecording(it,eventId)}}
    override suspend fun setWorkoutPresence(clientSessionId:String,active:Boolean)=authenticated{auth->apiCall{if(active)api.setPresence(auth,PresenceBody(clientSessionId))else api.clearPresence(auth,clientSessionId)}}
    override suspend fun acceptGroupInvitation(id: String) = authenticated { auth -> apiCall { api.acceptGroupInvitation(auth, id) } }
    override suspend fun respondToInvitation(invitation:SocialInvitation,accept:Boolean)=authenticated{auth->when{
        invitation.kind=="group"&&accept->apiCall{api.acceptGroupInvitation(auth,invitation.id)}.map{Unit}
        invitation.kind=="group"->apiCall{api.declineGroupInvitation(auth,invitation.id)}
        accept->apiCall{api.acceptEventInvitation(auth,invitation.id)}
        else->apiCall{api.declineEventInvitation(auth,invitation.id)}
    }}

    private suspend fun <T : Any> authenticated(
        accountId: String? = null,
        call: suspend (String) -> ApiResult<T>,
    ): Result<T> {
        val context = accountId?.let { tokens.captureAccount(it) ?: throw CancellationException("social_account_changed") }
        val token = if (context == null) tokens.validAccessToken() else tokens.validAccessToken(context)
        if (context != null && !tokens.isCurrent(context)) throw CancellationException("social_account_changed")
        if (token == null) return Result.failure(SocialException(SocialError.SIGNED_OUT))
        val response = call("Bearer $token")
        if (context != null && !tokens.isCurrent(context)) throw CancellationException("social_account_changed")
        return when (response) {
            is ApiResult.Success -> Result.success(response.value)
            is ApiResult.Failure -> Result.failure(SocialException(if (response.error.httpStatus == 410) SocialError.NOT_FOUND else response.error.toSocialError(), response.error.httpStatus))
        }
    }

    private fun SocialPerson.withRelationship(value: SocialRelationship? = relationshipDetails) = copy(
        relationshipDetails = value,
        relationship = value?.status ?: "none",
        connectionId = value?.id,
        connectionDirection = value?.direction,
    )

    private companion object { const val PROFILE = "social.profile"; const val NAMESPACE = "social.home.groups_v3"; const val HOME = "current"; const val CACHE_TTL = 5 * 60_000L }
}

private fun ApiFailure.toSocialError() = when (code) {
    ApiErrorCode.Unauthenticated -> SocialError.SIGNED_OUT
    ApiErrorCode.NetworkUnavailable -> SocialError.OFFLINE
    ApiErrorCode.Forbidden -> SocialError.FORBIDDEN
    ApiErrorCode.NotFound -> SocialError.NOT_FOUND
    ApiErrorCode.Conflict -> SocialError.CONFLICT
    ApiErrorCode.RateLimited -> SocialError.RATE_LIMITED
    ApiErrorCode.ServerUnavailable -> SocialError.SERVER
    ApiErrorCode.DailyAvailabilityConflict, ApiErrorCode.RunningScheduleConflict, ApiErrorCode.ProgrammeTimelineConflict, ApiErrorCode.ProgrammeConstraintsConflict, ApiErrorCode.GoalTimelineUnrealistic, ApiErrorCode.RunningBenchmarkInvalid, ApiErrorCode.InvalidRequest, ApiErrorCode.InvalidResponse -> SocialError.INVALID_RESPONSE
    ApiErrorCode.Cancelled, ApiErrorCode.Unknown -> SocialError.UNEXPECTED
}
