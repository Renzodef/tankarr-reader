import Foundation
import XCTest
@testable import TankarrReaderCore

final class ReaderNavigationTests: XCTestCase {
    private func book(previous: String? = "first", next: String? = "third") -> ReaderBook {
        ReaderBook(id: "second", seriesTitle: "Series", title: "Chapter 2", pageCount: 8,
                   direction: "rtl", mode: "manga", previousId: previous, nextId: next, seriesId: "series")
    }
    func testVolumeChapterMarkersSurviveOfflineRoundTrip() throws {
        let data = Data(#"{"id":"a","series_title":"Series","title":"Volume 2","direction":"rtl","mode":"manga","page_count":40,"chapter_markers":[{"number":"7","page_index":2},{"number":"8.5","page_index":21}]}"#.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var item = try decoder.decode(ReaderBook.self, from: data)
        XCTAssertNil(item.chapter(at: 0))
        XCTAssertEqual(item.chapter(at: 20)?.number, "7")
        XCTAssertEqual(item.chapter(at: 21)?.number, "8.5")
        let saved = try JSONDecoder().decode(ReaderBook.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(saved.sections, item.sections)
        item.chapterMarkers = [ChapterMarker(number: "9", pageIndex: 40)]
        XCTAssertTrue(item.sections.isEmpty)
        XCTAssertTrue(book().sections.isEmpty)
    }

    func testCrossingChapterStartsNextAtFirstAndPreviousAtLast() {
        XCTAssertEqual(ReaderNavigation.step(book: book(), page: 7, forward: true, offline: false, downloaded: []),
                       .chapter("third", lastPage: false))
        XCTAssertEqual(ReaderNavigation.step(book: book(), page: 0, forward: false, offline: false, downloaded: []),
                       .chapter("first", lastPage: true))
        XCTAssertEqual(ReaderNavigation.step(book: book(), page: 6, forward: true, offline: true, downloaded: []), .page(7))
    }
    func testOfflineNeverSkipsAnUndownloadedNeighbour() {
        XCTAssertEqual(ReaderNavigation.step(book: book(), page: 7, forward: true, offline: true, downloaded: ["fourth"]),
                       .unavailable(.nextNotDownloaded))
        XCTAssertEqual(ReaderNavigation.step(book: book(), page: 0, forward: false, offline: true, downloaded: ["third"]),
                       .unavailable(.previousNotDownloaded))
        XCTAssertEqual(ReaderNavigation.step(book: book(), page: 7, forward: true, offline: true, downloaded: ["third"]),
                       .chapter("third", lastPage: false))
    }
    func testFirstAndLastChapterAndInvalidNeighbours() {
        XCTAssertEqual(ReaderNavigation.step(book: book(previous: nil), page: 0, forward: false, offline: false, downloaded: []),
                       .unavailable(.beginning))
        for next in [nil, "second", "../elsewhere", ""] {
            XCTAssertEqual(ReaderNavigation.step(book: book(next: next), page: 7, forward: true, offline: false, downloaded: []),
                           .unavailable(.end))
        }
    }
    func testAutomaticOfflineOnlyForReachabilityErrors() {
        for code: URLError.Code in [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost] {
            XCTAssertTrue(OfflineConnectivity.isReachabilityFailure(URLError(code)))
        }
        for error: Error in [URLError(.cancelled), URLError(.serverCertificateUntrusted),
                             ReaderError.unauthorized, ReaderError.wrongServer, ReaderError.unavailable(503)] {
            XCTAssertFalse(OfflineConnectivity.isReachabilityFailure(error))
        }
    }

    func testOldDownloadedNeighboursCannotWrapFromTheLastChapterToAPrologueOrFirstChapter() {
        func metadata(_ id: String, _ title: String) -> ReaderBook {
            ReaderBook(id: id, seriesTitle: "Series", title: title, pageCount: 3,
                direction: "rtl", mode: "manga", previousId: nil, nextId: nil, seriesId: "series")
        }
        let last = metadata("last", "Chapter 300")
        XCTAssertFalse(ReaderNavigation.allowsTransition(from: last, to: metadata("first", "Capitolo 1"), forward: true))
        XCTAssertFalse(ReaderNavigation.allowsTransition(from: last, to: metadata("prologue", "Prologue 1"), forward: true))
        let listing = LibraryBook(id: "prologue", label: "Libro", title: "Prologue 1", volume: "1", chapter: "", unit: "chapter", language: "en")
        XCTAssertFalse(ReaderNavigation.allowsTransition(from: last, to: metadata("prologue", "Volume 1"), forward: true, candidate: listing),
                       "Old cached book titles may hide that a file is a prologue")
        XCTAssertTrue(ReaderNavigation.allowsTransition(from: metadata("two", "Chapter 2"), to: last, forward: true))
        XCTAssertTrue(ReaderNavigation.allowsTransition(from: last, to: metadata("two", "Chapter 2"), forward: false))
        XCTAssertTrue(ReaderNavigation.allowsTransition(from: metadata("prologue", "Prologue 1"), to: metadata("first", "Chapter 1"), forward: true))
    }
}
