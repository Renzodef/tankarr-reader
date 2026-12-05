import Foundation

/// Durable intent, without URLs or credentials. URLSession owns network requests.
public struct BackgroundDownloadJob: Codable, Sendable {
    public let token: UUID
    public let series: LibrarySeries
    public let listing: LibraryBook
    /// nil = book metadata is still needed; [] = all pages are saved.
    public var remaining: [Int]?
    public init(series: LibrarySeries, listing: LibraryBook) {
        token = UUID(); self.series = series; self.listing = listing
    }
}

public struct BackgroundPage: Codable, Hashable, Sendable {
    public let account: String
    public let token: UUID
    public let book: String
    public let index: Int?
    public init(account: String, job: BackgroundDownloadJob, index: Int?) {
        self.account = account; token = job.token; book = job.listing.id; self.index = index
    }
    public var taskDescription: String { String(data: try! JSONEncoder().encode(self), encoding: .utf8)! }
    public init?(taskDescription: String?) {
        guard let taskDescription, let data = taskDescription.data(using: .utf8),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              (try? Endpoint.identifier(value.book)) != nil,
              value.index == nil || (0..<20_000).contains(value.index!) else { return nil }
        self = value
    }
}

/// Applies to every page and metadata request in this account. A completed
/// probe keeps the rest of this selection paced until the queue drains.
public struct DownloadRateLimit: Codable, Sendable {
    public let notBefore: Date
    public let consecutiveResponses: Int

    static func httpDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss 'GMT'", "EEEE, dd-MMM-yy HH:mm:ss 'GMT'", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    static func serverDelay(_ value: String?, serverDate: String?, now: Date) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.utf8.allSatisfy({ (48...57).contains($0) }) {
            return min(TimeInterval(value) ?? .infinity, Date.distantFuture.timeIntervalSince(now))
        }
        guard let date = httpDate(value) else { return nil }
        return date.timeIntervalSince(httpDate(serverDate) ?? now)
    }
}

public struct BackgroundDownloadQueue: Codable, Sendable {
    public let schema: Int
    public let account: String
    public var jobs: [BackgroundDownloadJob]
    public private(set) var rateLimit: DownloadRateLimit?

    @discardableResult
    public mutating func recordRateLimit(retryAfter: String?, serverDate: String?, superseded: Bool = false,
                                         now: Date = Date()) -> Bool {
        let delay = DownloadRateLimit.serverDelay(retryAfter, serverDate: serverDate, now: now)
        if superseded, let rateLimit {
            // Multiple responses from the same batch share one backoff. Honor
            // an explicitly longer window without incrementing the strike count.
            guard let delay, now.addingTimeInterval(delay) > rateLimit.notBefore else { return false }
            self.rateLimit = DownloadRateLimit(notBefore: now.addingTimeInterval(delay),
                                               consecutiveResponses: rateLimit.consecutiveResponses)
            return true
        }
        let count = min((rateLimit?.consecutiveResponses ?? 0) + 1, 7)
        let backoff = min(300, 5 * pow(2.0, Double(count - 1)))
        let interval = max(backoff, delay ?? 0)
        let deadline = max(rateLimit?.notBefore ?? now, now.addingTimeInterval(interval))
        rateLimit = DownloadRateLimit(notBefore: deadline, consecutiveResponses: count)
        return true
    }

    public mutating func recordSuccessfulRetry(now: Date = Date()) {
        guard let rateLimit, now >= rateLimit.notBefore else { return }
        self.rateLimit = DownloadRateLimit(notBefore: now.addingTimeInterval(1), consecutiveResponses: 0)
    }

    public mutating func finishRateLimitedSelection() {
        if jobs.isEmpty && rateLimit?.consecutiveResponses == 0 { rateLimit = nil }
    }

    public init(account: OfflineAccount) { schema = 1; self.account = account.key; jobs = [] }
    public func accepts(_ page: BackgroundPage) -> Bool {
        guard page.account == account, let job = jobs.first(where: { $0.token == page.token && $0.listing.id == page.book }) else { return false }
        if let index = page.index { return job.remaining?.contains(index) == true }
        return job.remaining == nil
    }
    /// Cancelled transfers may finish after a retry has replaced their task.
    /// Only a failure from the currently owned task may pause the queue.
    public func acceptsFailure(_ page: BackgroundPage, taskID: Int,
                               currentTaskID: Int?, paused: Bool) -> Bool {
        !paused && currentTaskID == taskID && accepts(page)
    }
    public func canResume(paused: Bool) -> Bool { paused && !jobs.isEmpty }
    /// Small batches prevent the background session from releasing a large
    /// burst if several scheduled start times pass while the radio is offline.
    public static let batchSize = 6

    public func earliestStart(after previous: Date?, now: Date = Date()) -> Date {
        // Leave capacity for interactive reading and other clients on the IP.
        let nextSlot = previous?.addingTimeInterval(0.2) ?? now
        return max(now, nextSlot, rateLimit?.notBefore ?? now)
    }

    public func next(excluding running: Set<BackgroundPage>, limit: Int = Self.batchSize) -> [BackgroundPage] {
        var result: [BackgroundPage] = []
        var slots = max(0, (rateLimit == nil ? limit : min(1, limit)) - running.count)
        for job in jobs {
            guard slots > 0 else { break }
            let indices: [Int?] = job.remaining.map { $0.map(Optional.some) } ?? [nil]
            for index in indices where slots > 0 {
                let page = BackgroundPage(account: account, job: job, index: index)
                if !running.contains(page) { result.append(page); slots -= 1 }
            }
        }
        return result
    }
    public func validate(for account: OfflineAccount) throws {
        guard schema == 1, self.account == account.key, jobs.count <= 20_000,
              Set(jobs.map(\.listing.id)).count == jobs.count,
              Set(jobs.map(\.token)).count == jobs.count else { throw OfflineError.invalidStorage }
        if let rateLimit {
            guard rateLimit.notBefore.timeIntervalSinceReferenceDate.isFinite,
                  (0...7).contains(rateLimit.consecutiveResponses) else { throw OfflineError.invalidStorage }
        }
        for job in jobs {
            _ = try Endpoint.identifier(job.series.id); _ = try Endpoint.identifier(job.listing.id)
            if let remaining = job.remaining {
                guard remaining.count <= 20_000, Set(remaining).count == remaining.count,
                      remaining.allSatisfy({ (0..<20_000).contains($0) }) else { throw OfflineError.invalidStorage }
            }
        }
    }
}
