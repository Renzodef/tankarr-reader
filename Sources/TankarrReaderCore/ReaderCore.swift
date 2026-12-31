import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ReaderError: LocalizedError, Equatable {
    case invalidAddress, invalidIdentifier, invalidAccount, unauthorized, wrongServer, unavailable(Int)
    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return L10n.text("Usa un indirizzo HTTPS valido. HTTP è consentito solo per indirizzi della rete locale.")
        case .invalidIdentifier: return L10n.text("Identificativo della risorsa non valido.")
        case .invalidAccount: return L10n.text("Inserisci utente e password dell’account lettore.")
        case .unauthorized: return L10n.text("Utente o password del lettore non validi.")
        case .wrongServer: return L10n.text("Questo indirizzo non è il lettore Tankarr configurato.")
        case .unavailable(let status): return L10n.format("Risorsa non disponibile (%d). Riprova.", status)
        }
    }
}

public enum ConnectionMode: String, Codable, CaseIterable, Identifiable {
    case automatic, local, remote
    public var id: String { rawValue }
    public var label: String {
        switch self { case .automatic: return L10n.text("Automatico"); case .local: return L10n.text("Locale"); case .remote: return L10n.text("Remoto") }
    }
}

public struct ServerProfile: Codable, Equatable {
    public var localAddress: String
    public var remoteAddress: String
    public var username: String
    public var mode: ConnectionMode
    public var instanceID: String?
    public init(localAddress: String = "", remoteAddress: String = "", username: String = "", mode: ConnectionMode = .automatic, instanceID: String? = nil) {
        self.localAddress = localAddress; self.remoteAddress = remoteAddress
        self.username = username; self.mode = mode; self.instanceID = instanceID
    }
    public func candidates() throws -> [URL] {
        let raw: [String]
        switch mode {
        case .local: raw = [localAddress]
        case .remote: raw = [remoteAddress]
        case .automatic: raw = [localAddress, remoteAddress].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        var result: [URL] = []
        for value in raw {
            let endpoint = try Endpoint.validate(value)
            if !result.contains(endpoint) { result.append(endpoint) }
        }
        if result.isEmpty { throw ReaderError.invalidAddress }
        return result
    }
}

public enum Endpoint {
    public static func validate(_ input: String) throws -> URL {
        guard var parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(),
              !host.isEmpty, parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port == nil || (1...65535).contains(parts.port!),
              scheme == "https" || (scheme == "http" && localHost(host)),
              !parts.path.contains(".."), !parts.percentEncodedPath.lowercased().contains("%2f"),
              !parts.path.contains("\\") else { throw ReaderError.invalidAddress }
        parts.scheme = scheme
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard let url = parts.url else { throw ReaderError.invalidAddress }
        return url
    }
    private static func localHost(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" || host == "[::1]" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let numbers = parts.compactMap { part -> Int? in
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part), (0...255).contains(n), String(n) == part else { return nil }
            return n
        }
        guard numbers.count == 4 else { return false }
        return numbers[0] == 10 || numbers[0] == 127 ||
            (numbers[0] == 172 && (16...31).contains(numbers[1])) ||
            (numbers[0] == 192 && numbers[1] == 168)
    }
    private static let identifierPattern = "[A-Za-z0-9][A-Za-z0-9_.:-]{0,159}"

    public static func identifier(_ value: String) throws -> String {
        guard value.range(of: "^\(identifierPattern)$", options: .regularExpression) == value.startIndex..<value.endIndex else { throw ReaderError.invalidIdentifier }
        return value
    }
    public static func request(base: URL, path: String, username: String, password: String, timeout: TimeInterval = 35,
                               method: String = "GET", jsonBody: Data? = nil) throws -> URLRequest {
        _ = try validate(base.absoluteString)
        let id = identifierPattern
        let readable = path.range(of: "^/v1/(status|library|bookmarks|follows|series/\(id)(/(cover|catalogues))?|books/\(id)(/pages/[0-9]+)?)$", options: .regularExpression) != nil
        let bookmark = path.range(of: "^/v1/series/\(id)/bookmark$", options: .regularExpression) != nil
        let follow = path.range(of: "^/v1/series/\(id)/follow$", options: .regularExpression) != nil
        let device = path.range(of: "^/v1/notifications/devices/[0-9a-fA-F-]{36}$", options: .regularExpression) != nil
        let writable = bookmark || follow || device
        guard (method == "GET" && readable && jsonBody == nil) ||
              (method == "PUT" && writable && jsonBody != nil) ||
              (method == "DELETE" && writable && jsonBody == nil) else { throw ReaderError.invalidIdentifier }
        guard !username.isEmpty, !password.isEmpty, !username.contains(":"), !username.contains("\n"), !username.contains("\r") else { throw ReaderError.invalidAccount }
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw ReaderError.invalidAddress }
        parts.path = parts.path + path
        guard let url = parts.url else { throw ReaderError.invalidAddress }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = jsonBody
        if jsonBody != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if method == "PUT" || method == "DELETE" {
            request.setValue("1", forHTTPHeaderField: "X-Tankarr-Reader")
        }
        let credential = Data("\(username):\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        return request
    }
}

public struct ReaderStatus: Decodable {
    public let name: String
    public let apiVersion: Int
    public let readOnly: Bool
    public let instanceId: String
    public let readingStateWritable: Bool?
    public let followingWritable: Bool?
    public let pushNotificationsAvailable: Bool?
}
public struct BookmarksResponse: Decodable { public let items: [ReaderBookmark] }
/// Tankarr stores one explicit reading bookmark per series, shared by its readers.
public struct ReaderBookmark: Codable, Identifiable, Hashable, Sendable {
    public let seriesId: String
    public let seriesTitle: String
    public let bookId: String
    public let label: String
    public let pageIndex: Int
    public let updatedAt: String
    public var id: String { seriesId }
    public init(seriesId: String, seriesTitle: String, bookId: String, label: String, pageIndex: Int, updatedAt: String) {
        self.seriesId = seriesId; self.seriesTitle = seriesTitle; self.bookId = bookId
        self.label = label; self.pageIndex = max(0, pageIndex); self.updatedAt = updatedAt
    }
}
public struct LibraryResponse: Decodable { public let items: [LibrarySeries] }
public struct LibrarySeries: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let description: String
    public let authors: [String]
    public let language: String
    public let booksCount: Int
    public let coverPath: String
    public var coverRevision: String? = nil
    public let catalogueLinks: [CatalogueLink]?
    /// Publication state sent by the gateway: ongoing, completed, hiatus, cancelled or unknown.
    /// Older servers omit it; the series then counts as unknown.
    public var status: String? = nil
    /// Other titles of the series (romanized, original, other markets), used only by search.
    /// Older servers omit them.
    public var aliases: [String]? = nil
    /// The edition of the reader's own country. Servers omit it when the setting is off or nothing is known.
    public var localEdition: LocalEdition? = nil
    /// Kind of work (manga, manhwa, manhua, comic, novel), see `SeriesCategory`. Older servers omit it.
    public var category: String? = nil
    public var addedAtMicros: Int64?
    public var lastUpdateMicros: Int64?
    public var lastUpdateEstimated: Bool?
    public var sortYear: Int?
    public var sortAuthor: String?
    /// Tankarr follows the series and downloads it only once it is completed. Older servers omit it.
    public var awaitingCompletion: Bool? = nil

    /// Volumes or chapters Tankarr still expects. Older servers omit it: the count is then unknown.
    public var missingCount: Int? = nil
    /// Unit of `missingCount`: volume or chapter.
    public var missingUnit: String? = nil

    /// Books in the library without a chapter index, by book number.
    /// Older servers omit it; Tankarr already leaves out books marked as
    /// having no chapters or excluded on purpose.
    public var missingIndexingVolumes: [String]? = nil

    /// A scheduled series is listed apart, in Followed series: the status, category, availability
    /// and language filters leave it out. Without a filter the library shows it with the others.
    public var waitsForCompletion: Bool { awaitingCompletion == true }

    /// The scheduled group of Followed series. It follows the search only: the filters are saved
    /// and never match a scheduled series, so any of them would hide the whole group.
    public static func scheduled(in library: [LibrarySeries], matching search: String) -> [LibrarySeries] {
        library.filter { $0.waitsForCompletion && $0.matchesLibrarySearch(search) }
    }

    public var publicationStatus: SeriesStatusFilter {
        SeriesStatusFilter(rawValue: (status ?? "").lowercased()).flatMap { $0 == .all ? nil : $0 } ?? .unknown
    }

    public var authorNames: [String] {
        var seen = Set<String>()
        return authors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public func matchesLibrarySearch(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || title.localizedStandardContains(query)
            || (aliases ?? []).contains { $0.localizedStandardContains(query) }
            || localEdition?.title.localizedStandardContains(query) == true
            || authorNames.contains { $0.localizedStandardContains(query) }
    }

    public func hasAuthor(_ author: String) -> Bool {
        let name = author.trimmingCharacters(in: .whitespacesAndNewlines)
        return authorNames.contains {
            $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) == .orderedSame
        }
    }

    public init(id: String, title: String, description: String, authors: [String], language: String,
                booksCount: Int, coverPath: String, catalogueLinks: [CatalogueLink]? = nil, status: String? = nil,
                aliases: [String]? = nil, category: String? = nil, addedAtMicros: Int64? = nil,
                sortYear: Int? = nil, sortAuthor: String? = nil, lastUpdateMicros: Int64? = nil,
                lastUpdateEstimated: Bool? = nil, awaitingCompletion: Bool? = nil,
                missingCount: Int? = nil, missingUnit: String? = nil,
                missingIndexingVolumes: [String]? = nil, localEdition: LocalEdition? = nil) {
        self.id = id
        self.title = title
        self.description = description
        self.authors = authors
        self.language = language
        self.booksCount = booksCount
        self.coverPath = coverPath
        self.catalogueLinks = catalogueLinks
        self.status = status
        self.aliases = aliases
        self.category = category
        self.addedAtMicros = addedAtMicros
        self.sortYear = sortYear
        self.sortAuthor = sortAuthor
        self.lastUpdateMicros = lastUpdateMicros
        self.lastUpdateEstimated = lastUpdateEstimated
        self.awaitingCompletion = awaitingCompletion
        self.missingCount = missingCount
        self.missingUnit = missingUnit
        self.missingIndexingVolumes = missingIndexingVolumes
        self.localEdition = localEdition
    }
}

/// Library filter by publication state. `all` shows every series.
public enum SeriesStatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all, ongoing, completed, hiatus, cancelled, unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return L10n.text("Tutti gli stati")
        case .ongoing: return L10n.text("In corso")
        case .completed: return L10n.text("Concluse")
        case .hiatus: return L10n.text("In pausa")
        case .cancelled: return L10n.text("Interrotte")
        case .unknown: return L10n.text("Stato sconosciuto")
        }
    }

    public func matches(_ series: LibrarySeries) -> Bool {
        self == .all || (!series.waitsForCompletion && series.publicationStatus == self)
    }

    /// All first, followed by the publication states represented in the current results.
    public static func available(in series: [LibrarySeries], selected _: SeriesStatusFilter = .all) -> [SeriesStatusFilter] {
        let present = Set(series.filter { !$0.waitsForCompletion }.map(\.publicationStatus))
        return allCases.filter { $0 == .all || present.contains($0) }
    }

    /// A preference from a previous library or search can refer to a state with no matches.
    public static func resolved(_ saved: String, in options: [SeriesStatusFilter]) -> SeriesStatusFilter {
        guard let state = Self(rawValue: saved), options.contains(state) else { return .all }
        return state
    }

    public static func isUseful(for series: [LibrarySeries], selected _: SeriesStatusFilter = .all) -> Bool {
        available(in: series).count > 2
    }
}

/// One entry of the library language menu: `code` is empty for "all languages".
public struct LibraryLanguageOption: Identifiable, Hashable, Sendable {
    public let code: String
    public let count: Int
    public var id: String { code }
    public var title: String { code.isEmpty ? L10n.text("Tutte le lingue") : LibraryLanguage.name(of: code) }
}

/// Library filter by reading language, from the `language` the gateway sends for each series.
/// A series without a language is only listed under "all languages".
public enum LibraryLanguage {
    /// Base language code of a series: lower case, region and script dropped ("en-US" is "en").
    public static func code(of series: LibrarySeries) -> String {
        let base = series.language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init)
        return (base ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Name of a language in the interface language, with a capital initial ("Inglese", "English").
    public static func name(of code: String) -> String {
        guard let name = L10n.locale.localizedString(forLanguageCode: code), !name.isEmpty else { return code.uppercased() }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    public static func matches(_ selected: String, _ series: LibrarySeries) -> Bool {
        selected.isEmpty || (!series.waitsForCompletion && code(of: series) == selected)
    }

    /// "All languages" first, then the languages present, most series first (ties by code). The current
    /// choice stays listed so the picker never points at nothing.
    public static func available(in series: [LibrarySeries], selected: String = "") -> [LibraryLanguageOption] {
        var counts: [String: Int] = [:]
        for item in series where !item.waitsForCompletion {
            let code = code(of: item)
            if !code.isEmpty { counts[code, default: 0] += 1 }
        }
        if !selected.isEmpty && counts[selected] == nil { counts[selected] = 0 }
        let rows = counts.map { LibraryLanguageOption(code: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.code < $1.code }
        return [LibraryLanguageOption(code: "", count: series.count)] + rows
    }

    /// The filter is useless until the library holds at least two languages.
    public static func isUseful(for series: [LibrarySeries], selected: String = "") -> Bool {
        !selected.isEmpty || Set(series.filter { !$0.waitsForCompletion }.map(code(of:)).filter { !$0.isEmpty }).count > 1
    }
}

public struct CatalogueLinksResponse: Decodable {
    public let items: [CatalogueLink]
}

public struct CatalogueLink: Codable, Hashable, Identifiable, Sendable {
    public let source: String
    public let label: String
    public let url: String
    public var id: String { source }

    public var destination: URL? {
        guard let hosts = Self.hosts[source],
              let components = URLComponents(string: url),
              components.scheme == "https",
              let host = components.host?.lowercased(),
              hosts.contains(host),
              components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil else { return nil }
        return components.url
    }

    private static let hosts: [String: Set<String>] = [
        "mangabaka": ["mangabaka.org"],
        "myanimelist": ["myanimelist.net", "www.myanimelist.net"],
        "anilist": ["anilist.co"],
        "mangaupdates": ["mangaupdates.com", "www.mangaupdates.com"],
        "kitsu": ["kitsu.app", "kitsu.io"],
        "animeplanet": ["anime-planet.com", "www.anime-planet.com"],
        "anime_news_network": ["animenewsnetwork.com", "www.animenewsnetwork.com"]
    ]
}
public struct BooksResponse: Decodable { public let books: [LibraryBook] }
public struct LibraryBook: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let title: String
    public let volume: String
    public let chapter: String
    public let unit: String
    public let language: String
    public var libraryAddedAtMicros: Int64?
    public var libraryAddedEstimated: Bool?

    public init(id: String, label: String, title: String, volume: String, chapter: String, unit: String, language: String,
                libraryAddedAtMicros: Int64? = nil, libraryAddedEstimated: Bool? = nil) {
        self.id = id; self.label = label; self.title = title; self.volume = volume
        self.chapter = chapter; self.unit = unit; self.language = language
        self.libraryAddedAtMicros = libraryAddedAtMicros
        self.libraryAddedEstimated = libraryAddedEstimated
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, title, volume, chapter, unit, language, libraryAddedAtMicros, libraryAddedEstimated
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        label = try values.decode(String.self, forKey: .label)
        title = try values.decode(String.self, forKey: .title)
        volume = try values.decode(String.self, forKey: .volume)
        // Volume releases may send chapter as null. Keep the stored value a
        // string so list order and navigation stay the same as an empty chapter.
        chapter = try values.decodeIfPresent(String.self, forKey: .chapter) ?? ""
        unit = try values.decode(String.self, forKey: .unit)
        language = try values.decode(String.self, forKey: .language)
        libraryAddedAtMicros = try values.decodeIfPresent(Int64.self, forKey: .libraryAddedAtMicros)
        libraryAddedEstimated = try values.decodeIfPresent(Bool.self, forKey: .libraryAddedEstimated)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(label, forKey: .label)
        try container.encode(title, forKey: .title)
        try container.encode(volume, forKey: .volume)
        try container.encode(chapter, forKey: .chapter)
        try container.encode(unit, forKey: .unit)
        try container.encode(language, forKey: .language)
        try container.encodeIfPresent(libraryAddedAtMicros, forKey: .libraryAddedAtMicros)
        try container.encodeIfPresent(libraryAddedEstimated, forKey: .libraryAddedEstimated)
    }
}
public struct ChapterMarker: Codable, Sendable, Equatable {
    public let number: String
    public let pageIndex: Int
}

public struct ReaderBook: Codable, Sendable {
    public var chapterMarkers: [ChapterMarker]? = nil
    public var sections: [ChapterMarker] {
        guard let markers = chapterMarkers, markers.count <= min(pageCount, 10000) else { return [] }
        var previous = -1
        for marker in markers {
            guard marker.pageIndex > previous, marker.pageIndex < pageCount,
                  !marker.number.isEmpty, marker.number.count <= 32 else { return [] }
            previous = marker.pageIndex
        }
        return markers
    }
    public func chapter(at page: Int) -> ChapterMarker? {
        sections.last { $0.pageIndex <= page }
    }

    public let id: String
    public let seriesTitle: String
    public let title: String
    public let pageCount: Int
    public let direction: String
    public let mode: String
    public let previousId: String?
    public let nextId: String?
    public let seriesId: String?
    public let pageIndex: Int?
    public let bookmarked: Bool?
    public let bookmarkPageIndex: Int?
    public var contentRevision: String? = nil
    public init(id: String, seriesTitle: String, title: String, pageCount: Int, direction: String, mode: String,
                previousId: String?, nextId: String?, seriesId: String? = nil, pageIndex: Int? = nil,
                bookmarked: Bool? = nil, bookmarkPageIndex: Int? = nil) {
        self.id = id; self.seriesTitle = seriesTitle; self.title = title; self.pageCount = pageCount
        self.direction = direction; self.mode = mode; self.previousId = previousId; self.nextId = nextId
        self.seriesId = seriesId; self.pageIndex = pageIndex; self.bookmarked = bookmarked; self.bookmarkPageIndex = bookmarkPageIndex
    }
}

public final class RefuseRedirects: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil) // Never carry the reader password to another endpoint.
    }
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                           totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > OfflineStore.maxPageBytes || totalBytesExpectedToWrite > OfflineStore.maxPageBytes {
            downloadTask.cancel()
        }
    }
}

public final class ReaderAPI: @unchecked Sendable {
    public let base: URL
    private let username: String
    private let password: String
    private let session: URLSession
    private let coverSession: URLSession
    private let coverGate = ReaderRequestGate(limit: 2)
    public init(base: URL, username: String, password: String) {
        self.base = base; self.username = username; self.password = password
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: config, delegate: RefuseRedirects(), delegateQueue: nil)
        config.httpMaximumConnectionsPerHost = 2
        coverSession = URLSession(configuration: config, delegate: RefuseRedirects(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel(); coverSession.invalidateAndCancel() }

    public func cover(_ id: String, reload: Bool = false, preloading: Bool = false) async throws -> Data {
        let path = "/v1/series/\(try Endpoint.identifier(id))/cover"
        let attempts = preloading ? 1 : 3
        for attempt in 0..<attempts {
            try await coverGate.acquire()
            do {
                try Task.checkCancellation()
                var request = try Endpoint.request(base: base, path: path, username: username,
                                                   password: password, timeout: preloading ? 8 : 20)
                if reload { request.setValue("no-cache", forHTTPHeaderField: "Cache-Control") }
                let (data, response) = try await coverSession.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
                if http.statusCode == 401 { throw ReaderError.unauthorized }
                guard http.statusCode == 200 else { throw ReaderError.unavailable(http.statusCode) }
                await coverGate.release()
                return data
            } catch {
                await coverGate.release()
                try Task.checkCancellation()
                let transient = [ReaderError.unavailable(429), .unavailable(502), .unavailable(503), .unavailable(504)]
                let retryable = transient.contains(where: { $0 == error as? ReaderError })
                    || (error as? URLError)?.code == .timedOut
                guard attempt + 1 < attempts, retryable else { throw error }
                try await Task.sleep(for: .milliseconds(300 * (attempt + 1)))
            }
        }
        throw ReaderError.unavailable(503)
    }
    public func data(_ path: String, timeout: TimeInterval = 35, method: String = "GET", jsonBody: Data? = nil, reload: Bool = false) async throws -> Data {
        var request = try Endpoint.request(base: base, path: path, username: username, password: password,
                                           timeout: timeout, method: method, jsonBody: jsonBody)
        if reload { request.setValue("no-cache", forHTTPHeaderField: "Cache-Control") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
        if http.statusCode == 401 { throw ReaderError.unauthorized }
        guard http.statusCode == 200 else { throw ReaderError.unavailable(http.statusCode) }
        return data
    }
    public func get<T: Decodable>(_ path: String, as type: T.Type = T.self, timeout: TimeInterval = 35, reload: Bool = false) async throws -> T {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: await data(path, timeout: timeout, reload: reload))
    }
    public func backgroundRequest(book: String, page: Int?) throws -> URLRequest {
        if let page, page < 0 { throw ReaderError.invalidIdentifier }
        let path = "/v1/books/\(try Endpoint.identifier(book))" + (page.map { "/pages/\($0)" } ?? "")
        var request = try Endpoint.request(base: base, path: path, username: username, password: password, timeout: 120)
        request.httpShouldHandleCookies = false
        return request
    }
    /// Download one page to a temporary file first; never buffer a whole volume.
    /// The same authenticated session refuses redirects and verifies TLS.
    public func downloadPage(book: String, index: Int) async throws -> Data {
        guard index >= 0 else { throw ReaderError.invalidIdentifier }
        let request = try Endpoint.request(base: base,
            path: "/v1/books/\(try Endpoint.identifier(book))/pages/\(index)",
            username: username, password: password, timeout: 90)
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw ReaderError.unavailable(0) }
        if http.statusCode == 401 { throw ReaderError.unauthorized }
        guard http.statusCode == 200 else { throw ReaderError.unavailable(http.statusCode) }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= OfflineStore.maxPageBytes else { throw OfflineError.invalidPage }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }
    public func saveBookmark(series: String, book: String, page: Int) async throws -> ReaderBookmark {
        guard page >= 0 else { throw ReaderError.invalidIdentifier }
        struct Body: Encodable { let book_id: String; let page_index: Int }
        let body = try JSONEncoder().encode(Body(book_id: try Endpoint.identifier(book), page_index: page))
        let responseData = try await data("/v1/series/\(try Endpoint.identifier(series))/bookmark", method: "PUT", jsonBody: body)
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(ReaderBookmark.self, from: responseData)
    }
    public func removeBookmark(series: String) async throws {
        _ = try await data("/v1/series/\(try Endpoint.identifier(series))/bookmark", method: "DELETE")
    }
    public static func connect(profile: ServerProfile, password: String) async throws -> (ReaderAPI, ReaderStatus) {
        let candidates = try profile.candidates()
        var last: Error = ReaderError.invalidAddress
        for (offset, base) in candidates.enumerated() {
            try Task.checkCancellation()
            let api = ReaderAPI(base: base, username: profile.username, password: password)
            do {
                let status: ReaderStatus = try await api.get("/v1/status", timeout: offset < candidates.count - 1 ? 4 : 15)
                guard status.name == "Tankarr Reader", status.apiVersion == 1, status.readOnly,
                      profile.instanceID == nil || profile.instanceID == status.instanceId else { throw ReaderError.wrongServer }
                return (api, status)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if error as? ReaderError == .unauthorized || error as? ReaderError == .wrongServer { throw error }
                last = error
            }
        }
        throw last
    }
}
