import XCTest
@testable import TankarrReaderCore

final class SeriesCategoryTests: XCTestCase {
    private func series(_ id: String, category: String?) -> LibrarySeries {
        LibrarySeries(id: id, title: id, description: "", authors: [], language: "en", booksCount: 1,
                      coverPath: "", status: "ongoing", category: category)
    }

    func testOnlyFiveCategoriesAreOffered() {
        let names = SeriesCategory.allCases.map(\.rawValue)
        XCTAssertEqual(names, ["all", "manga", "manhwa", "manhua", "comic", "novel", "unknown"])
    }

    func testRetiredCategoriesFromOlderServersAreMapped() {
        let expected: [String: SeriesCategory] = [
            "fumetto": .comic, "bd": .comic, "webtoon": .comic,
            "light_novel": .novel, "book": .novel, "Novel": .novel, "manhua": .manhua,
        ]
        for (value, category) in expected {
            XCTAssertEqual(series("a", category: value).seriesCategory, category, value)
        }
        XCTAssertEqual(series("b", category: nil).seriesCategory, .unknown)
        XCTAssertEqual(series("c", category: "all").seriesCategory, .unknown)
        XCTAssertEqual(series("d", category: "something else").seriesCategory, .unknown)
    }

    func testFilterOptionsFollowTheCategoriesPresent() {
        let library = [series("a", category: "book"), series("b", category: "manga"), series("c", category: "fumetto")]
        XCTAssertEqual(SeriesCategory.available(in: library), [.all, .manga, .comic, .novel])
    }

    func testSavedRetiredFilterMovesToItsCategory() {
        let options: [SeriesCategory] = [.all, .comic, .novel]
        XCTAssertEqual(SeriesCategory.resolved("fumetto", in: options), .comic)
        XCTAssertEqual(SeriesCategory.resolved("book", in: options), .novel)
        XCTAssertEqual(SeriesCategory.resolved("manga", in: options), .all)
        XCTAssertEqual(SeriesCategory.resolved("", in: options), .all)
    }
}
