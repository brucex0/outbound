import Foundation

/// Identity and count rules shared by feed and profile/detail projections.
enum SocialCheerUpdate {
    static let legacyActorID = "current-user"

    static func settingCheered(_ cheered: Bool, on post: TogetherPostDTO, actor: SocialPersonDTO) -> TogetherPostDTO {
        let others = post.cheers.filter { $0.id != actor.id && $0.id != legacyActorID }
        let delta = post.currentUserCheered == cheered ? 0 : (cheered ? 1 : -1)
        return replacingEngagement(in: post, reactionCount: max(0, post.reactionCount + delta),
            cheers: cheered ? others + [actor] : others, currentUserCheered: cheered)
    }

    static func replacingActor(_ actor: SocialPersonDTO, in post: TogetherPostDTO) -> TogetherPostDTO {
        guard post.currentUserCheered else { return post }
        return replacingEngagement(in: post, reactionCount: post.reactionCount,
            cheers: post.cheers.map { $0.id == actor.id ? actor : $0 },
            currentUserCheered: post.currentUserCheered)
    }

    static func normalizingLegacyActor(in post: TogetherPostDTO, actor: SocialPersonDTO?) -> TogetherPostDTO {
        guard post.cheers.contains(where: { $0.id == legacyActorID }) else { return post }
        if let actor { return settingCheered(post.currentUserCheered, on: post, actor: actor) }
        // A saved placeholder is not another member. Preserve the server count until
        // an authenticated identity or fresh feed provides its real representation.
        return replacingEngagement(in: post, reactionCount: post.reactionCount,
            cheers: post.cheers.filter { $0.id != legacyActorID }, currentUserCheered: post.currentUserCheered)
    }

    static func replacingEngagement(in post: TogetherPostDTO, reactionCount: Int,
                                   cheers: [SocialPersonDTO], currentUserCheered: Bool) -> TogetherPostDTO {
        TogetherPostDTO(id: post.id, caption: post.caption, createdAt: post.createdAt,
            isCurrentUser: post.isCurrentUser, user: post.user, activity: post.activity,
            reactionCount: reactionCount, cheers: cheers, currentUserCheered: currentUserCheered,
            commentCount: post.commentCount, comments: post.comments, hideRouteEndpoints: post.hideRouteEndpoints)
    }
}
