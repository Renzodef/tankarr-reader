import Foundation

/// What automatic following remembers per account on this device.
public struct AutoFollowState: Codable, Equatable, Sendable {
    public var enabled = false
    /// Series the automation followed, so it may also unfollow them.
    public var autoFollowed: Set<String> = []
    /// Series the user unfollowed by hand while unfinished: never re-followed automatically,
    /// until their publication state changes.
    public var excluded: Set<String> = []
    /// Publication state seen at the previous pass, to detect a series becoming completed or resuming.
    public var lastStatus: [String: String] = [:]
    public init() {}
}

public struct AutoFollowPlan: Equatable, Sendable {
    public var follow: [String]
    public var unfollow: [String]
    public var state: AutoFollowState

    /// Unfinished series (ongoing, hiatus, cancelled or unknown) are followed; a series is
    /// unfollowed when it becomes completed, or when it is completed and was followed by the
    /// automation. A completed series the user follows by hand stays followed. A series that
    /// goes back from completed to running is followed again, even after a manual unfollow.
    public static func make(library: [LibrarySeries], followed: Set<String>, state: AutoFollowState) -> AutoFollowPlan {
        var next = state
        var follow: [String] = []
        var unfollow: [String] = []
        var statuses: [String: String] = [:]
        for series in library {
            let status = series.publicationStatus
            let completed = status == .completed
            let previous = state.lastStatus[series.id].flatMap(SeriesStatusFilter.init(rawValue:))
            statuses[series.id] = status.rawValue
            let becameCompleted = completed && previous != nil && previous != .completed
            let resumed = !completed && previous == .completed
            if becameCompleted || resumed { next.excluded.remove(series.id) }
            if completed {
                if followed.contains(series.id), becameCompleted || state.autoFollowed.contains(series.id) {
                    unfollow.append(series.id)
                }
                next.autoFollowed.remove(series.id)
            } else if !followed.contains(series.id), !next.excluded.contains(series.id) {
                follow.append(series.id)
                next.autoFollowed.insert(series.id)
            }
        }
        // Series that left the library are forgotten.
        let ids = Set(statuses.keys)
        next.autoFollowed.formIntersection(ids.union(followed))
        next.excluded.formIntersection(ids)
        next.lastStatus = statuses
        return AutoFollowPlan(follow: follow.sorted(), unfollow: unfollow.sorted(), state: next)
    }

    /// A manual change while automation is on: an unfollow of an unfinished series is remembered.
    public static func manualChange(_ state: AutoFollowState, series: String, following: Bool, completed: Bool) -> AutoFollowState {
        var next = state
        if following { next.excluded.remove(series) }
        else {
            next.autoFollowed.remove(series)
            if !completed { next.excluded.insert(series) }
        }
        return next
    }
}
