import XCTest
@testable import TankarrReaderCore

final class SeriesOverviewTests: XCTestCase {
    private func book(_ id: String, volume: String, chapter: String = "") -> LibraryBook {
        LibraryBook(id: id, label: id, title: "", volume: volume, chapter: chapter, unit: chapter.isEmpty ? "volume" : "chapter", language: "en")
    }

    func testCountsVolumesChaptersAndMissingVolumeNumbers() {
        let books = [book("v1", volume: "1"), book("v2", volume: "2"), book("v6", volume: "6"),
                     book("v13", volume: "13"), book("c140", volume: "", chapter: "140"), book("v2b", volume: "2")]
        let overview = SeriesOverview(books: books) { $0 == "v2" || $0 == "c140" }
        XCTAssertEqual(overview.volumeCount, 5)
        XCTAssertEqual(overview.chapterCount, 1)
        XCTAssertEqual(overview.volumeRange, 1...13)
        XCTAssertEqual(overview.missingVolumes, [3, 4, 5, 7, 8, 9, 10, 11, 12])
        XCTAssertEqual(overview.startedCount, 2)
        XCTAssertEqual(SeriesOverview.compactRanges(overview.missingVolumes), "3–5, 7–12")
    }

    func testIgnoresFractionalAndInvalidVolumeNumbers() {
        let overview = SeriesOverview(books: [book("a", volume: "1"), book("b", volume: "1.5"), book("c", volume: "x"), book("d", volume: "3")])
        XCTAssertEqual(overview.volumeCount, 4)
        XCTAssertEqual(overview.volumeRange, 1...3)
        XCTAssertEqual(overview.missingVolumes, [2])
    }

    func testEmptyLibraryHasNoRange() {
        let overview = SeriesOverview(books: [])
        XCTAssertNil(overview.volumeRange)
        XCTAssertEqual(overview.missingVolumes, [])
        XCTAssertEqual(SeriesOverview.compactRanges([]), "")
        XCTAssertEqual(SeriesOverview.compactRanges([4, 1, 2, 2]), "1–2, 4")
    }

    func testSeriesStatusLabelsAreSingularAndTranslated() {
        L10n.language = .italian
        XCTAssertEqual(SeriesStatusFilter.completed.seriesLabel, "Conclusa")
        XCTAssertEqual(SeriesStatusFilter.hiatus.seriesLabel, "In pausa")
        L10n.language = .english
        XCTAssertEqual(SeriesStatusFilter.cancelled.seriesLabel, "Cancelled")
        XCTAssertEqual(SeriesStatusFilter.unknown.seriesLabel, "Unknown")
        L10n.language = .system
    }

    func testListsHideSubtitlesOfNumberedBooks() {
        let volume = LibraryBook(id: "v2", label: "Volume 2", title: "Diario di un’invasione", volume: "2", chapter: "", unit: "volume", language: "it")
        let chapter = LibraryBook(id: "c5", label: "Capitolo 5", title: "The Pass", volume: "", chapter: "5", unit: "chapter", language: "en")
        let unnumbered = LibraryBook(id: "x", label: "Libro", title: "One-shot", volume: "", chapter: "", unit: "chapter", language: "en")
        XCTAssertNil(volume.listSubtitle)
        XCTAssertNil(chapter.listSubtitle)
        XCTAssertEqual(unnumbered.listSubtitle, "One-shot")
    }
}
