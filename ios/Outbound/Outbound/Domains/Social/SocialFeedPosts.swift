import Foundation

nonisolated struct SocialFeedPageRequest: Hashable {
    let cursor: String
    let revision: Int
}

nonisolated enum SocialFeedPosts {
    static func matches(_ post: TogetherPostDTO, userID: String, activityID: String) -> Bool {
        post.isCurrentUser && post.user.id == userID && post.activity?.id == activityID
    }

    static func start(of post: TogetherPostDTO) -> Date {
        post.activity?.startedAt ?? post.createdAt
    }

    static func inserting(_ post: TogetherPostDTO, into posts: [TogetherPostDTO], nextCursor: String?) -> [TogetherPostDTO] {
        let remaining = posts.filter { existing in
            existing.id != post.id && (post.activity == nil || existing.activity?.id != post.activity?.id)
        }
        if remaining.count == posts.count, nextCursor != nil,
           let last = posts.last, precedes(last, post) {
            // Leave the row for the next authorized page to keep the loaded
            // window contiguous, even for workouts uploaded long after recording.
            return posts
        }
        var result = remaining
        let index = result.firstIndex { precedes(post, $0) } ?? result.endIndex
        result.insert(post, at: index)
        return result
    }

    private static func precedes(_ lhs: TogetherPostDTO, _ rhs: TogetherPostDTO) -> Bool {
        let lhsStart = start(of: lhs)
        let rhsStart = start(of: rhs)
        return lhsStart == rhsStart ? lhs.id > rhs.id : lhsStart > rhsStart
    }
}
