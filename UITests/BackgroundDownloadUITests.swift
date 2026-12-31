import XCTest
import Network
import UIKit

/// Real HTTP + real background URLSession; no URLProtocol, fake timers, or
/// production server. The server belongs to the test runner, not the reader.
private final class BackgroundReaderServer: @unchecked Sendable {
    let instance = "background-" + UUID().uuidString
    private let listener: NWListener
    private let queue = DispatchQueue(label: "background-reader-fixture")
    private let lock = NSLock()
    private var received: [(String, Date)] = []
    private var sent: [String] = []
    private var reloadPaths: [String] = []
    private var savedBookmark: [String: Any]?
    private var rejectWrites = false
    private var rejectConnections = false
    private var libraryDelaySeconds: Double = 0
    let pages: Int
    private let chapters: Int
    private(set) var port: UInt16 = 0
    private let png: Data
    private let extraSeries: Int
    private let bookLabels: [String]
    private let bookLanguage: String
    /// Title of the last book, which then has no number: lists show it as a subtitle.
    private let lastSubtitle: String?
    var delay: Double = 5

    init(extraSeries: Int = 0, pages: Int = 8, chapters: Int = 0, bookLabels: [String] = ["Capitolo 1", "Capitolo 2"],
         bookLanguage: String = "it", lastSubtitle: String? = nil) throws {
        self.extraSeries = extraSeries
        self.bookLabels = bookLabels
        self.bookLanguage = bookLanguage
        self.lastSubtitle = lastSubtitle
        self.pages = pages
        self.chapters = chapters
        png = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 360)).pngData { context in
            UIColor.systemBlue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 240, height: 360))
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
            if case .failed = state { ready.signal() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue); self.receive(connection, buffered: Data())
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port else { throw URLError(.cannotConnectToHost) }
        self.port = port.rawValue
    }
    var address: String { "http://127.0.0.1:\(port)" }
    var requests: [(String, Date)] { lock.lock(); defer { lock.unlock() }; return received }
    var delivered: [String] { lock.lock(); defer { lock.unlock() }; return sent }
    var libraryReloads: Int { lock.lock(); defer { lock.unlock() }; return reloadPaths.filter { $0 == "/v1/library" }.count }
    var libraryDelay: Double {
        get { lock.lock(); defer { lock.unlock() }; return libraryDelaySeconds }
        set { lock.lock(); defer { lock.unlock() }; libraryDelaySeconds = newValue }
    }
    var bookmarkPage: Int? { lock.lock(); defer { lock.unlock() }; return savedBookmark?["page_index"] as? Int }
    var failBookmarkWrites: Bool {
        get { lock.lock(); defer { lock.unlock() }; return rejectWrites }
        set { lock.lock(); defer { lock.unlock() }; rejectWrites = newValue }
    }
    var failConnections: Bool {
        get { lock.lock(); defer { lock.unlock() }; return rejectConnections }
        set { lock.lock(); defer { lock.unlock() }; rejectConnections = newValue }
    }
    func stop() { listener.cancel() }
    private func receive(_ connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, complete, error in
            guard let self, let data, error == nil else { connection.cancel(); return }
            var buffer = buffered; buffer.append(data)
            if let separator = buffer.range(of: Data("\r\n\r\n".utf8)),
               let text = String(data: buffer[..<separator.lowerBound], encoding: .utf8) {
                let lengthLine = text.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                let length = lengthLine.flatMap { Int($0.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                guard length >= 0, length < 16384 else { connection.cancel(); return }
                if buffer.count - separator.upperBound < length {
                    if !complete { self.receive(connection, buffered: buffer) } else { connection.cancel() }
                    return
                }
                let parts = text.components(separatedBy: "\r\n")[0].split(separator: " ")
                guard parts.count >= 2 else { connection.cancel(); return }
                let method = String(parts[0]), path = String(parts[1])
                self.lock.lock(); self.received.append((path, Date())); self.lock.unlock()
                if text.lowercased().contains("cache-control: no-cache") {
                    self.lock.lock(); self.reloadPaths.append(path); self.lock.unlock()
                }
                if self.failConnections { connection.cancel(); return }
                let payload = buffer.subdata(in: separator.upperBound..<(separator.upperBound + length))
                let (status, body) = self.response(method, path: path, payload: payload)
                let isPage = path.contains("/pages/")
                let delay = isPage ? self.delay : (path == "/v1/library" ? self.libraryDelay : 0)
                self.queue.asyncAfter(deadline: .now() + delay) {
                    let header = "HTTP/1.1 \(status)\r\nContent-Type: \(isPage || path.hasSuffix("/cover") ? "image/png" : "application/json")\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { error in
                        if error == nil, isPage { self.lock.lock(); self.sent.append(path); self.lock.unlock() }
                        connection.cancel()
                    })
                }
            } else if !complete && buffer.count < 16384 { self.receive(connection, buffered: buffer) }
            else { connection.cancel() }
        }
    }
    private func response(_ method: String, path: String, payload: Data) -> (String, Data) {
        if path.contains("/pages/") || path.hasSuffix("/cover") { return ("200 OK", png) }
        if path == "/v1/series/background-series/bookmark" {
            lock.lock(); defer { lock.unlock() }
            if rejectWrites { return ("503 Service Unavailable", Data("{}".utf8)) }
            if method == "PUT", let input = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
               let book = input["book_id"] as? String, let page = input["page_index"] as? Int {
                savedBookmark = ["series_id": "background-series", "series_title": "Background download fixture",
                    "book_id": book, "label": "Fixture", "page_index": page, "updated_at": "2026-11-01T08:00:00Z"]
                return ("200 OK", try! JSONSerialization.data(withJSONObject: savedBookmark!))
            }
            if method == "DELETE" { savedBookmark = nil; return ("200 OK", Data("{}".utf8)) }
            return ("400 Bad Request", Data("{}".utf8))
        }
        let value: [String: Any]
        let series: [String: Any] = ["id": "background-series", "title": "Background download fixture",
            "description": "Original test images", "authors": [], "language": "it", "books_count": 2,
            "cover_path": "/v1/series/background-series/cover"]
        switch path {
        case "/v1/status": value = ["name": "Tankarr Reader", "api_version": 1, "read_only": true,
            "reading_state_writable": true, "instance_id": instance]
        case "/v1/bookmarks":
            lock.lock(); let items = savedBookmark.map { [$0] } ?? []; lock.unlock()
            value = ["items": items]
        case "/v1/library":
            let additional = (0..<extraSeries).map { index in
                let id = "cover-fixture-\(index)"
                var item = series
                item["id"] = id
                item["title"] = "Cover fixture \(index)"
                item["cover_path"] = "/v1/series/\(id)/cover"
                return item
            }
            value = ["items": [series] + additional]
        case "/v1/series/background-series":
            value = ["books": bookLabels.enumerated().map { index, label in
                let subtitle = index == bookLabels.count - 1 ? lastSubtitle : nil
                return ["id": "bg-book-\(index + 1)", "label": label, "title": subtitle ?? "Fixture \(index + 1)",
                 "volume": "", "chapter": subtitle == nil ? String(index + 1) : "", "unit": "chapter", "language": bookLanguage,
                 "library_added_at_micros": 1_798_711_740_000_000, "library_added_estimated": index == 1] as [String: Any] }]
        case "/v1/books/bg-book-1", "/v1/books/bg-book-2":
            let first = path.hasSuffix("-1")
            value = ["id": path.components(separatedBy: "/").last!, "series_id": "background-series",
                "series_title": "Background download fixture", "title": first ? "Fixture 1" : "Fixture 2",
                "page_count": pages, "direction": "ltr", "mode": "paged",
                "chapter_markers": (0..<chapters).map { ["number": String($0 + 1), "page_index": $0 * 2] as [String: Any] },
                "previous_id": first ? NSNull() : "bg-book-1", "next_id": first ? "bg-book-2" : NSNull()]
        default: value = ["items": []]
        }
        return ("200 OK", try! JSONSerialization.data(withJSONObject: value))
    }
}

final class BackgroundDownloadUITests: XCTestCase {
    private var app: XCUIApplication!
    private var server: BackgroundReaderServer!
    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try BackgroundReaderServer()
        app = XCUIApplication()
        app.launchArguments = ["--background-download-test", server.address, "-AppleLanguages", "(it)", "-AppleLocale", "it_IT",
                               "-app.language.v2", "english"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Background download fixture"].firstMatch.waitForExistence(timeout: 15))
    }
    override func tearDownWithError() throws { app?.terminate(); server?.stop() }
    private func tapLibraryAction(_ identifier: String) {
        app.buttons["library-actions"].tap()
        let action = app.buttons[identifier]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
    }

    private func queueBooks() {
        app.staticTexts["Background download fixture"].firstMatch.tap()
        app.buttons["series-downloads"].tap()
        app.buttons["download-series"].tap()
        waitUntil({ self.app.buttons["pause-download-bg-book-1"].exists ||
                    self.app.buttons["remove-download-bg-book-1"].exists }, seconds: 15)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["downloads"].tap()
    }
    private func waitUntil(_ condition: @escaping () -> Bool, seconds: TimeInterval = 100,
                           file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: seconds), .completed, file: file, line: line)
    }
    private func assertComplete() {
        XCTAssertTrue(app.buttons["remove-download-bg-book-1"].waitForExistence(timeout: 120))
        XCTAssertTrue(app.buttons["remove-download-bg-book-2"].waitForExistence(timeout: 120))
    }
    private func backgroundReader() {
        XCUIDevice.shared.press(.home)
        // Home can leave an iPad window foregrounded. Activate another app
        // so these tests prove a real background/foreground transition.
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        waitUntil({ self.app.state != .runningForeground }, seconds: 15)
    }
    private func readyPage(_ counter: String) {
        XCTAssertTrue(app.staticTexts[counter].waitForExistence(timeout: 15))
        waitUntil({ self.app.buttons["Bookmark"].isEnabled }, seconds: 15)
    }
    private func lastPage() {
        // Chapter navigation is tested independently of XCTest's normalized
        // slider gesture, which is not reliable on the wide iPad slider.
        // Physical slider direction has its own drag test on both devices.
        for _ in 0..<7 {
            if app.staticTexts["8 / 8"].exists { break }
            waitUntil({ self.app.buttons["Bookmark"].isEnabled }, seconds: 15)
            app.buttons["Next page"].tap()
        }
        readyPage("8 / 8")
    }

    func testPullAndSettingsRefreshKeepTheSessionAndExposeSafeConfigurationExport() {
        let handshakes = server.requests.filter { $0.0 == "/v1/status" }.count
        let initialReloads = server.libraryReloads
        let library = app.scrollViews.firstMatch
        library.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(forDuration: 0.1,
            thenDragTo: library.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        waitUntil({ self.server.libraryReloads > initialReloads }, seconds: 15)
        XCTAssertFalse(app.staticTexts["Connection failed"].exists)
        XCTAssertTrue(app.staticTexts["Background download fixture"].exists)
        tapLibraryAction("connection-settings")
        let refresh = app.buttons["refresh-tankarr"]
        let form = app.collectionViews.firstMatch
        for _ in 0..<5 {
            if refresh.isHittable { break }
            form.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(refresh.isHittable)
        let reloads = server.libraryReloads
        refresh.tap()
        waitUntil({ self.server.libraryReloads > reloads }, seconds: 15)
        for _ in 0..<3 {
            if app.staticTexts["refresh-result"].exists { break }
            form.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(app.staticTexts["refresh-result"].waitForExistence(timeout: 10),
                      "Refresh feedback: \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
        XCTAssertEqual(app.staticTexts["refresh-result"].label, "Tankarr refreshed")
        XCTAssertEqual(server.requests.filter { $0.0 == "/v1/status" }.count, handshakes,
                       "Refreshing does not reconnect or replace a healthy session")
        let export = app.buttons["export-configuration"]
        for _ in 0..<3 { if export.isHittable { break }; form.swipeUp(velocity: .slow) }
        XCTAssertTrue(export.isHittable)
        XCTAssertFalse(app.staticTexts["Connection failed"].exists)
    }

    func testLibrarySyncRevalidatesOnLaunchAndShowsProgressUntilItFinishes() {
        let previousReloads = server.libraryReloads
        app.terminate()
        server.libraryDelay = 4
        app.launchArguments = ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-app.language.v2", "english"]
        app.launch()

        let progress = app.descendants(matching: .any).matching(identifier: "library-sync-progress").firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        waitUntil({ self.server.libraryReloads > previousReloads }, seconds: 5)
        waitUntil({ !progress.exists }, seconds: 15)
        XCTAssertTrue(app.staticTexts["Background download fixture"].exists)
        let refresh = app.buttons["library-refresh"]
        XCTAssertTrue(refresh.isHittable)
        let reloads = server.libraryReloads
        refresh.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        waitUntil({ self.server.libraryReloads > reloads && !progress.exists }, seconds: 15)
    }

    func testChapterBoundariesAndSeriesBookmarkRespectOfflineAvailability() {
        server.delay = 0.1
        app.staticTexts["Background download fixture"].firstMatch.tap()
        app.staticTexts["Capitolo 1"].tap(); readyPage("1 / 8")
        lastPage()
        app.buttons["Next page"].tap(); readyPage("1 / 8")
        XCTAssertEqual(app.staticTexts["reader-book-title"].label, "Fixture 2")
        app.buttons["Bookmark"].tap(); app.buttons["Save bookmark"].tap()
        XCTAssertTrue(app.staticTexts["Segnalibro a pagina 1"].waitForExistence(timeout: 10))
        app.buttons["Previous page"].tap(); readyPage("8 / 8")
        XCTAssertEqual(app.staticTexts["reader-book-title"].label, "Fixture 1")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways; add(screenshot)
        XCTAssertTrue(app.buttons["Back to series"].isHittable, app.debugDescription)
        app.buttons["Back to series"].tap()
        XCTAssertTrue(app.buttons["series-resume-bookmark"].waitForExistence(timeout: 10))
        app.buttons["series-resume-bookmark"].tap(); readyPage("1 / 8")
        app.buttons["Next page"].tap(); readyPage("2 / 8")
        app.buttons["Close book"].tap()
        app.buttons["series-resume-bookmark"].tap(); readyPage("1 / 8")
        app.buttons["Close book"].tap()

        app.buttons["download-bg-book-1"].tap()
        XCTAssertTrue(app.buttons["remove-download-bg-book-1"].waitForExistence(timeout: 45))
        app.navigationBars.buttons.firstMatch.tap(); tapLibraryAction("offline-mode")
        app.staticTexts["Background download fixture"].firstMatch.tap()
        let requests = server.requests.count
        app.buttons["series-resume-bookmark"].tap()
        XCTAssertTrue(app.alerts["Bookmark unavailable offline"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()
        app.staticTexts["Capitolo 1"].tap(); readyPage("8 / 8")
        app.buttons["Next page"].tap()
        XCTAssertTrue(app.alerts.staticTexts["The next chapter is not downloaded. Go online to read it."].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()
        XCTAssertEqual(app.staticTexts["reader-book-title"].label, "Fixture 1")
        XCTAssertEqual(server.requests.count, requests, "Offline boundary/resume must not fetch missing chapters")
    }

    func testDownloadedNeighboursAndAutomaticOfflineRecovery() {
        server.delay = 1
        queueBooks(); assertComplete(); app.buttons["Close"].tap()
        server.failConnections = true
        // A real socket failure switches to cached library/chapters, without
        // changing the user's explicit offline preference.
        app.staticTexts["Background download fixture"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Capitolo 1"].waitForExistence(timeout: 30))
        app.staticTexts["Capitolo 1"].tap(); readyPage("1 / 8"); lastPage()
        app.images["reader-page"].firstMatch.swipeLeft(); readyPage("1 / 8")
        XCTAssertEqual(app.staticTexts["reader-book-title"].label, "Fixture 2")
        app.images["reader-page"].firstMatch.swipeRight(); readyPage("8 / 8")
        XCTAssertEqual(app.staticTexts["reader-book-title"].label, "Fixture 1")
        app.buttons["Close book"].tap(); app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Automatically offline"].waitForExistence(timeout: 10))
        server.failConnections = false
        backgroundReader()
        app.activate()
        XCTAssertTrue(app.staticTexts["Read-only library"].waitForExistence(timeout: 20),
            "Requests: \(server.requests.map(\.0))")
        // Manual Offline remains selected even with working network and a new foreground.
        tapLibraryAction("offline-mode")
        XCTAssertTrue(app.staticTexts["Offline reading"].waitForExistence(timeout: 10))
        backgroundReader()
        app.activate()
        XCTAssertTrue(app.staticTexts["Offline reading"].waitForExistence(timeout: 10))
        app.buttons["return-online"].tap()
        XCTAssertTrue(app.staticTexts["Read-only library"].waitForExistence(timeout: 20))
    }

    func testDownloadsContinueWhileReaderIsInBackground() {
        queueBooks()
        backgroundReader()
        let backgrounded = Date()
        waitUntil({ Set(self.server.delivered).count == self.server.pages * 2 })
        XCTAssertNotEqual(app.state, .runningForeground)
        XCTAssertTrue(server.requests.contains { $0.0.contains("/pages/") && $0.1.timeIntervalSince(backgrounded) > 15 },
            "Network transfers must continue beyond the app's short foreground grace period")
        app.activate()
        assertComplete()
        app.buttons["use-offline"].tap()
        app.buttons["offline-book-bg-book-2"].tap()
        XCTAssertTrue(app.images["reader-page"].firstMatch.waitForExistence(timeout: 10))
    }

    func testClosingAndReopeningResumesWholeQueueWithoutReselectingChapters() {
        queueBooks()
        let progress = app.progressIndicators["download-progress-bg-book-1"]
        waitUntil({ (Int(progress.value as? String ?? "0") ?? 0) >= 2 }, seconds: 45)
        let firstPage = "/v1/books/bg-book-1/pages/0"
        let firstPageRequests = server.requests.filter { $0.0 == firstPage }.count
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["downloads"].waitForExistence(timeout: 20))
        app.buttons["downloads"].tap()
        assertComplete()
        XCTAssertEqual(server.requests.filter { $0.0 == firstPage }.count, firstPageRequests,
            "A page committed before process termination must not be downloaded again")
    }

    func testRemovingActiveQueueDoesNotReturnAfterRelaunch() {
        queueBooks()
        app.buttons["remove-all-downloads"].tap()
        app.buttons["confirm-remove-all-downloads"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 15))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["downloads"].waitForExistence(timeout: 20))
        app.buttons["downloads"].tap()
        XCTAssertTrue(app.staticTexts["No downloads"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["offline-book-bg-book-1"].exists)
        XCTAssertFalse(app.buttons["offline-book-bg-book-2"].exists)
        XCTAssertFalse(app.buttons["remove-all-downloads"].exists)
    }

    func testSeriesSharesLiveProgressPauseResumeAndRemovalWithDownloads() {
        app.staticTexts["Background download fixture"].firstMatch.tap()
        app.buttons["series-downloads"].tap()
        app.buttons["download-series"].tap()
        let progress = app.progressIndicators["download-progress-bg-book-1"]
        waitUntil({ (Int(progress.value as? String ?? "0") ?? 0) >= 1 }, seconds: 45)
        XCTAssertTrue(app.staticTexts["download-pages-bg-book-1"].exists)
        XCTAssertTrue(app.staticTexts["series-download-summary"].label.contains("2 in coda"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "series-live-download-progress"; screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["pause-download-bg-book-1"].tap()
        XCTAssertTrue(app.buttons["download-bg-book-1"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["download-bg-book-1"].label, "Resume download")
        XCTAssertTrue(app.staticTexts["download-state-bg-book-1"].label.contains("In pausa"))
        let savedPages = progress.value as? String
        XCTAssertNotNil(savedPages)

        // Both screens must use the same saved count and state, not independent
        // timers that appear to restart a download when navigating between them.
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["downloads"].tap()
        XCTAssertEqual(app.progressIndicators["download-progress-bg-book-1"].value as? String, savedPages)
        XCTAssertTrue(app.buttons["download-bg-book-1"].exists)
        app.buttons["Close"].tap()
        app.staticTexts["Background download fixture"].firstMatch.tap()
        XCTAssertEqual(progress.value as? String, savedPages)
        app.buttons["download-bg-book-1"].tap()
        XCTAssertTrue(app.buttons["pause-download-bg-book-1"].waitForExistence(timeout: 10))
        assertComplete()
        XCTAssertTrue(app.staticTexts["series-download-summary"].label.contains("2 libri scaricati"))
        XCTAssertFalse(progress.exists)

        app.buttons["remove-download-bg-book-1"].tap()
        app.buttons["Remove download"].firstMatch.tap()
        XCTAssertTrue(app.buttons["download-bg-book-1"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["remove-download-bg-book-1"].exists)
        XCTAssertTrue(app.buttons["remove-download-bg-book-2"].exists)
        XCTAssertFalse(app.staticTexts["download-pages-bg-book-1"].exists)
    }

    func testOfflineBookmarkSurvivesRelaunchRetriesFailureAndSyncsRemoval() {
        server.delay = 1
        queueBooks(); assertComplete()
        app.buttons["use-offline"].tap()
        app.buttons["offline-book-bg-book-1"].tap()
        XCTAssertTrue(app.images["reader-page"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Next page"].tap()
        waitUntil({ self.app.buttons["Bookmark"].isEnabled }, seconds: 10)
        app.buttons["Bookmark"].tap(); app.buttons["Save bookmark"].tap()
        XCTAssertTrue(app.staticTexts["Segnalibro a pagina 2"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["bookmark-sync-pending"].exists || app.staticTexts["bookmark-sync-pending"].exists)
        XCTAssertNil(server.bookmarkPage, "Offline editing must not contact the server")

        // Use normal production restore, not the fixture's connect-on-launch shortcut.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-app.language.v2", "english"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Offline reading"].firstMatch.waitForExistence(timeout: 15))
        tapLibraryAction("Bookmarks")
        XCTAssertTrue(app.buttons["bookmark-background-series"].waitForExistence(timeout: 10))
        app.buttons["bookmark-background-series"].tap()
        XCTAssertTrue(app.staticTexts["Segnalibro a pagina 2"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["bookmark-sync-pending"].exists || app.staticTexts["bookmark-sync-pending"].exists)
        app.buttons["Close book"].tap(); app.buttons["Close"].tap()

        server.failBookmarkWrites = true
        tapLibraryAction("offline-mode")
        waitUntil({ !self.app.buttons["return-online"].exists }, seconds: 15)
        tapLibraryAction("Bookmarks")
        XCTAssertTrue(app.buttons["Refresh bookmarks"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["bookmark-background-series"].exists)
        XCTAssertNil(server.bookmarkPage, "A failed request must keep the local edit for retry")
        server.failBookmarkWrites = false
        // Reopening online must retry without asking the reader to save again.
        app.terminate(); app.launch()
        waitUntil({ self.server.bookmarkPage == 1 }, seconds: 15)
        tapLibraryAction("Bookmarks")
        waitUntil({ !self.app.otherElements["bookmark-sync-pending"].exists && !self.app.staticTexts["bookmark-sync-pending"].exists }, seconds: 10)
        app.buttons["Close"].tap()

        tapLibraryAction("offline-mode")
        waitUntil({ self.app.buttons["return-online"].exists }, seconds: 10)
        tapLibraryAction("Bookmarks"); app.buttons["bookmark-background-series"].tap()
        waitUntil({ self.app.buttons["Bookmark"].isEnabled }, seconds: 10)
        app.buttons["Bookmark"].tap(); app.buttons["Remove bookmark"].tap()
        waitUntil({ !self.app.staticTexts["Segnalibro a pagina 2"].exists }, seconds: 10)
        XCTAssertEqual(server.bookmarkPage, 1)
        app.buttons["Close book"].tap(); app.buttons["Close"].tap()
        tapLibraryAction("offline-mode")
        waitUntil({ self.server.bookmarkPage == nil }, seconds: 15)
        tapLibraryAction("Bookmarks")
        XCTAssertTrue(app.staticTexts["No bookmarks"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["bookmark-background-series"].exists)
    }
}


final class StartupCoverUITests: XCTestCase {
    func testLaunchFetchesCoversBelowTheFoldWithoutScrolling() throws {
        let server = try BackgroundReaderServer(extraSeries: 80)
        defer { server.stop() }
        let app = XCUIApplication()
        app.launchArguments = ["--background-download-test", server.address]
        app.launch()
        defer { app.terminate() }

        XCTAssertTrue(app.staticTexts["Background download fixture"].firstMatch.waitForExistence(timeout: 15))
        let lastCover = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            server.requests.contains { $0.0 == "/v1/series/cover-fixture-79/cover" }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [lastCover], timeout: 30), .completed)
    }
}

final class SeriesRowUITests: XCTestCase {
    func testLongBookLabelsAndDatesStayOnOneLine() throws {
        continueAfterFailure = false
        let labels = ["Volume 1", "Volume 33 · No chapters", "Volume 34 · No chapters", "Volume 100 · No chapters", "Extra"]
        let subtitle = "Side stories and illustrations from the magazine"
        let server = try BackgroundReaderServer(bookLabels: labels, bookLanguage: "en", lastSubtitle: subtitle)
        defer { server.stop() }
        let app = XCUIApplication()
        app.launchArguments = ["--background-download-test", server.address, "-AppleLanguages", "(it)", "-AppleLocale", "it_IT",
                               "-app.language.v2", "english"]
        app.launch()
        defer { app.terminate() }
        let series = app.staticTexts["Background download fixture"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 15))
        series.tap()
        let oneLine = app.staticTexts["Volume 1"]
        for _ in 0..<4 where !(oneLine.exists && app.staticTexts[labels[4]].exists) { app.swipeUp() }
        XCTAssertTrue(oneLine.waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "righe-volumi"
        attachment.lifetime = .keepAlways
        add(attachment)

        continueAfterFailure = true
        for label in labels.dropFirst() {
            XCTAssertLessThan(app.staticTexts[label].frame.height, oneLine.frame.height * 1.5, "\(label) wraps")
        }
        let dates = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Added '")).allElementsBoundByIndex.map(\.frame.height)
        XCTAssertEqual(dates.count, labels.count)
        XCTAssertLessThan(dates.max() ?? 0, (dates.min() ?? 0) * 1.5, "An added date wraps")
        XCTAssertLessThan(app.staticTexts[subtitle].frame.height, (dates.min() ?? 0) * 1.5, "The subtitle wraps")
    }
}

final class ChapterListUITests: XCTestCase {
    func testLongChapterListReachesTheFirstAndTheLastChapter() throws {
        continueAfterFailure = false
        let server = try BackgroundReaderServer(pages: 120, chapters: 60)
        server.delay = 0.05
        defer { server.stop() }
        let app = XCUIApplication()
        app.launchArguments = ["--background-download-test", server.address, "-AppleLanguages", "(it)", "-AppleLocale", "it_IT",
                               "-app.language.v2", "english"]
        app.launch()
        defer { app.terminate() }
        let series = app.staticTexts["Background download fixture"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 15))
        series.tap()
        app.staticTexts["Capitolo 1"].tap()
        XCTAssertTrue(app.staticTexts["reader-page-counter"].waitForExistence(timeout: 15))

        // Start deep in the book: the chapters before the current one are the ones to reach.
        app.sliders["reader-page-slider"].adjust(toNormalizedSliderPosition: 0.6)
        let chapters = app.buttons["reader-chapter-menu"]
        chapters.tap()
        capture("lista-aperta", app)
        XCTAssertTrue(app.buttons["reader-chapter-72"].waitForExistence(timeout: 5), "The list opens at the current chapter")
        let first = app.buttons["reader-chapter-0"]
        reach(first, in: app, by: { $0.swipeDown(velocity: .fast) })
        capture("lista-inizio", app)
        first.tap()
        XCTAssertTrue(app.staticTexts["1 / 120"].waitForExistence(timeout: 10))

        chapters.tap()
        let last = app.buttons["reader-chapter-118"]
        reach(last, in: app, by: { $0.swipeUp(velocity: .fast) })
        last.tap()
        XCTAssertTrue(app.staticTexts["119 / 120"].waitForExistence(timeout: 10))
    }

    private func reach(_ row: XCUIElement, in app: XCUIApplication, by swipe: (XCUIElement) -> Void) {
        let list = app.collectionViews["reader-chapter-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        for _ in 0..<20 {
            if row.exists && row.isHittable { return }
            swipe(list)
        }
        capture("non-raggiunto", app)
        XCTFail("\(row) cannot be reached by scrolling the chapter list")
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
