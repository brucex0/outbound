import Foundation
import Testing
@testable import Outbound

struct SocialCheerUpdateTests {
    private let actor = SocialPersonDTO(id: "signed-in", username: "runner", displayName: "Runner", avatarUrl: "https://example.test/avatar.jpg")
    private let other = SocialPersonDTO(id: "friend", username: "friend", displayName: "Friend", avatarUrl: nil)
    private let legacy = SocialPersonDTO(id: "current-user", username: "you", displayName: "You", avatarUrl: nil)

    @Test func addUsesActualProfileAndAcknowledgementDoesNotDoubleCount() {
        let optimistic = SocialCheerUpdate.settingCheered(true, on: post(cheers: [other], cheered: false, count: 1), actor: actor)
        #expect(optimistic.cheers == [other, actor])
        #expect(optimistic.reactionCount == 2)
        #expect(optimistic.currentUserCheered)
        let acknowledged = SocialCheerUpdate.settingCheered(true, on: optimistic, actor: actor)
        #expect(acknowledged.cheers == optimistic.cheers)
        #expect(acknowledged.reactionCount == 2)
    }

    @Test func removeCleansBothRealAndLegacyIdentityAndPreservesOtherMembers() {
        let updated = SocialCheerUpdate.settingCheered(false, on: post(cheers: [other, actor, legacy], cheered: true, count: 2), actor: actor)
        #expect(updated.cheers == [other])
        #expect(updated.reactionCount == 1)
        #expect(!updated.currentUserCheered)
    }

    @Test func cachedLegacyIdentityIsReplacedWithoutChangingCount() {
        let cached = post(cheers: [other, legacy, actor], cheered: true, count: 2)
        let normalized = SocialCheerUpdate.normalizingLegacyActor(in: cached, actor: actor)
        #expect(normalized.cheers == [other, actor])
        #expect(normalized.reactionCount == 2)
        #expect(SocialCheerUpdate.normalizingLegacyActor(in: normalized, actor: actor) == normalized)
        let unknownActor = SocialCheerUpdate.normalizingLegacyActor(in: cached, actor: nil)
        #expect(unknownActor.cheers == [other, actor])
        #expect(unknownActor.reactionCount == 2)
    }

    @Test func authoritativeActorRefreshPreservesCountAndOtherPostContent() {
        let original = post(cheers: [other, actor], cheered: true, count: 2)
        let fresh = SocialPersonDTO(id: actor.id, username: "updated", displayName: "Updated", avatarUrl: nil)
        let updated = SocialCheerUpdate.settingCheered(true, on: original, actor: fresh)
        #expect(updated.cheers == [other, fresh])
        #expect(updated.reactionCount == 2)
        #expect(updated.caption == original.caption)
        #expect(updated.commentCount == original.commentCount)
        #expect(updated.comments == original.comments)
    }

    @Test func identityReconciliationPreservesOrderAndNeverInsertsOrResurrectsReaction() {
        let fresh = SocialPersonDTO(id: actor.id, username: "updated", displayName: "Updated", avatarUrl: nil)
        let first = post(cheers: [actor, other], cheered: true, count: 2)
        let second = post(cheers: [other, actor], cheered: true, count: 2)
        let updated = [first, second].map { SocialCheerUpdate.replacingActor(fresh, in: $0) }
        #expect(updated[0].cheers == [fresh, other])
        #expect(updated[1].cheers == [other, fresh])
        #expect(updated.allSatisfy { $0.reactionCount == 2 && $0.currentUserCheered })
        let absent = post(cheers: [other], cheered: true, count: 2)
        #expect(SocialCheerUpdate.replacingActor(fresh, in: absent) == absent)
        let removed = post(cheers: [other], cheered: false, count: 1)
        #expect(SocialCheerUpdate.replacingActor(fresh, in: removed) == removed)
    }

    @Test func staleSnapshotAlreadyUncheeredCannotProduceNegativeCount() {
        let updated = SocialCheerUpdate.settingCheered(false, on: post(cheers: [], cheered: false, count: 0), actor: actor)
        #expect(updated.reactionCount == 0)
        #expect(updated.cheers.isEmpty)
    }

    private func post(cheers: [SocialPersonDTO], cheered: Bool, count: Int) -> TogetherPostDTO {
        TogetherPostDTO(id: "post", caption: "Existing caption", createdAt: Date(timeIntervalSince1970: 0),
            isCurrentUser: false, user: TogetherPersonDTO(id: "author", displayName: "Author", avatarUrl: nil),
            activity: nil, reactionCount: count, cheers: cheers, currentUserCheered: cheered,
            commentCount: 3, comments: [])
    }
}
