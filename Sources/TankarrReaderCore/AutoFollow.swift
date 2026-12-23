import Foundation

/// What automatic following remembers per account on this device.
public struct AutoFollowState: Codable, Equatable, Sendable {
    public var enabled = false
    /// Series the automation followed, so it may also unfollow them.
    public var autoFollowed: Set<String> = []
    /// Series the user unfollowed by hand while followable: never re-followed automatically,
    /// until their publication state changes.
    public var excluded: Set<String> = []
    /// Publication state seen at the previous pass, to detect a series leaving or
    /// re-entering the followable states.
    public var lastStatus: [String: String] = [:]
    public init() {}
}

public struct AutoFollowPlan: Equatable, Sendable {
    public var follow: [String]
    public var unfollow: [String]
    public var state: AutoFollowState

    /// Only ongoing and hiatus series are followed automatically. A series is unfollowed
    /// when it leaves those states (completed, cancelled, unknown or any other state) and
    /// it was followed by the automation, or it leaves them while followed. A series the
    /// user follows by hand stays followed, whatever its state. A series that returns to
    /// ongoing or hiatus is followed again, even after a manual unfollow.
    public static func make(library: [LibrarySeries], followed: Set<String>, state: AutoFollowState) -> AutoFollowPlan {
        var next = state
        var follow: [String] = []
        var unfollow: [String] = []
        var statuses: [String: String] = [:]
        for series in library {
            let status = series.publicationStatus
            let followable = status == .ongoing || status == .hiatus
            let previous = state.lastStatus[series.id].flatMap(SeriesStatusFilter.init(rawValue:))
            let wasFollowable = previous == .ongoing || previous == .hiatus
            statuses[series.id] = status.rawValue
            let leftFollowable = !followable && previous != nil && wasFollowable
            let enteredFollowable = followable && previous != nil && !wasFollowable
            if leftFollowable || enteredFollowable { next.excluded.remove(series.id) }
            if followable {
                if !followed.contains(series.id), !next.excluded.contains(series.id) {
                    follow.append(series.id)
                    next.autoFollowed.insert(series.id)
                }
            } else {
                if followed.contains(series.id), leftFollowable || state.autoFollowed.contains(series.id) {
                    unfollow.append(series.id)
                }
                next.autoFollowed.remove(series.id)
            }
        }
        // Series that left the library are forgotten.
        let ids = Set(statuses.keys)
        next.autoFollowed.formIntersection(ids.union(followed))
        next.excluded.formIntersection(ids)
        next.lastStatus = statuses
        return AutoFollowPlan(follow: follow.sorted(), unfollow: unfollow.sorted(), state: next)
    }

    /// A manual change while automation is on: an unfollow of a followable series is remembered.
    public static func manualChange(_ state: AutoFollowState, series: String, following: Bool, autoFollowable: Bool) -> AutoFollowState {
        var next = state
        if following { next.excluded.remove(series) }
        else {
            next.autoFollowed.remove(series)
            if autoFollowable { next.excluded.insert(series) }
        }
        return next
    }
}
