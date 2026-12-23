import Foundation
import UserNotifications

@MainActor
extension AppModel {
    var canFollowSeries: Bool { isDemo || (!offlineMode && followingWritable && api != nil) }
    private var followsCacheKey: String? {
        if isDemo { return "reader.follows.demo.v1" }
        guard let instance = profile.instanceID else { return nil }
        return "reader.follows.v1." + OfflineAccount(instance: instance, username: profile.username).key
    }
    func restoreFollows() {
        followedSeries = followsCacheKey.flatMap { UserDefaults.standard.stringArray(forKey: $0) }.map(Set.init) ?? []
        followingBusy = []; followingError = nil
        autoFollowEnabled = autoFollowState.enabled; autoFollowNotice = nil
    }
    private func cacheFollows() {
        if let key = followsCacheKey { UserDefaults.standard.set(followedSeries.sorted(), forKey: key) }
    }
    func clearFollowSnapshot() {
        if let key = followsCacheKey { UserDefaults.standard.removeObject(forKey: key) }
        followedSeries = []
    }
    func refreshFollows() async {
        guard !isDemo, !offlineMode, followingWritable, let client = api else { return }
        do {
            let items = try await client.follows()
            guard client === api, !isDemo, !offlineMode else { return }
            followedSeries = Set(items.map(\.seriesId)); cacheFollows(); followingError = nil
            await reconcileAutoFollow()
        } catch {
            if client === api, !Task.isCancelled, !ReaderCancellation.isCancellation(error) {
                followingError = L10n.text("Impossibile aggiornare le serie seguite. Riprova.")
            }
        }
    }
    func toggleFollowing(_ series: String) async {
        guard canFollowSeries, !followingBusy.contains(series) else { return }
        followingBusy.insert(series); followingError = nil
        defer { followingBusy.remove(series) }
        let following = !followedSeries.contains(series)
        if isDemo {
            if following { followedSeries.insert(series) } else { followedSeries.remove(series) }
            cacheFollows(); return
        }
        guard let client = api else { return }
        do {
            let items = try await client.setFollowing(following, series: series)
            guard client === api, !isDemo else { return }
            followedSeries = Set(items.map(\.seriesId)); cacheFollows()
            if autoFollowEnabled {
                let status = library.first { $0.id == series }?.publicationStatus
                let autoFollowable = status == .ongoing || status == .hiatus
                autoFollowState = AutoFollowPlan.manualChange(autoFollowState, series: series, following: following, autoFollowable: autoFollowable)
            }
            if following { await ReaderPush.shared.requestPermission() }
        } catch { if client === api { followingError = L10n.text("Impossibile modificare le serie seguite. Riprova.") } }
    }

    // MARK: Automatic following

    private var autoFollowKey: String? {
        guard !isDemo, let instance = profile.instanceID else { return nil }
        return "reader.autofollow.v1." + OfflineAccount(instance: instance, username: profile.username).key
    }
    var autoFollowState: AutoFollowState {
        get {
            guard let key = autoFollowKey, let data = UserDefaults.standard.data(forKey: key),
                  let state = try? JSONDecoder().decode(AutoFollowState.self, from: data) else { return AutoFollowState() }
            return state
        }
        set {
            guard let key = autoFollowKey, let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
    }
    var canAutoFollow: Bool { !isDemo && followingWritable && pushNotificationsAvailable && profile.instanceID != nil }

    func setAutoFollow(_ enabled: Bool) async {
        guard canAutoFollow || !enabled else { return }
        var state = autoFollowState
        state.enabled = enabled
        if !enabled { state = AutoFollowState() }
        autoFollowState = state
        autoFollowEnabled = enabled; autoFollowNotice = nil
        guard enabled else { return }
        await ReaderPush.shared.requestPermission()
        await reconcileAutoFollow()
    }

    private func notificationsAllowed() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
    }

    /// Follows ongoing and hiatus series only, and unfollows the auto-followed ones that
    /// leave those states, only while notifications are allowed on this device.
    /// Manual unfollows are respected.
    func reconcileAutoFollow() async {
        guard autoFollowEnabled, canAutoFollow, !offlineMode, !library.isEmpty,
              !autoFollowRunning, let client = api else { return }
        guard await notificationsAllowed() else {
            autoFollowNotice = L10n.text("Segui in automatico è in pausa: attiva le notifiche per Tankarr Reader.")
            return
        }
        autoFollowRunning = true
        defer { autoFollowRunning = false }
        autoFollowNotice = nil
        let plan = AutoFollowPlan.make(library: library, followed: followedSeries, state: autoFollowState)
        var state = plan.state
        var failed = false
        for (id, following) in plan.unfollow.map({ ($0, false) }) + plan.follow.map({ ($0, true) }) {
            guard !Task.isCancelled, client === api, autoFollowEnabled else { return }
            do {
                let items = try await client.setFollowing(following, series: id)
                guard client === api else { return }
                followedSeries = Set(items.map(\.seriesId)); cacheFollows()
            } catch {
                if following { state.autoFollowed.remove(id) }
                failed = true
                break
            }
        }
        if failed {
            // Forget statuses so the next pass retries the transitions that did not complete.
            state.lastStatus = autoFollowState.lastStatus
            autoFollowNotice = L10n.text("Segui in automatico non ha aggiornato tutte le serie. Riprova più tardi.")
        }
        if autoFollowEnabled { autoFollowState = state }
    }

    func mergeFollowedSeries(_ series: [String]) async {
        guard canFollowSeries, !isDemo, let client = api else { return }
        let available = Set(library.map(\.id))
        for id in Set(series).intersection(available).subtracting(followedSeries).sorted() {
            guard !Task.isCancelled, client === api else { return }
            do {
                let items = try await client.setFollowing(true, series: id)
                guard client === api else { return }
                followedSeries = Set(items.map(\.seriesId)); cacheFollows()
            } catch {
                if !Task.isCancelled { followingError = L10n.text("Impossibile ripristinare tutte le serie seguite. Reimporta la configurazione per riprovare.") }
                return
            }
        }
        // iOS notification permission belongs to this device and is never imported.
        await ReaderPush.shared.synchronize()
    }
}
