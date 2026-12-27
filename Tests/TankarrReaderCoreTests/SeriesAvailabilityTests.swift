import XCTest
@testable import TankarrReaderCore

final class SeriesAvailabilityTests: XCTestCase {
    private func decode(_ extra: String) throws -> LibrarySeries {
        let json = """
        {"items":[{"id":"a","title":"A","description":"","authors":[],"language":"en","books_count":0,
        "cover_path":"/v1/series/a/cover","status":"ongoing"\(extra)}]}
        """
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try XCTUnwrap(decoder.decode(LibraryResponse.self, from: Data(json.utf8)).items.first)
    }

    func testGatewayFlagMarksASeriesWithoutFiles() throws {
        let series = try decode(",\"awaiting_completion\":true")
        XCTAssertTrue(series.waitsForCompletion)
        XCTAssertEqual(series.booksCount, 0)
        XCTAssertEqual(series.publicationStatus, .ongoing)
        XCTAssertFalse(try decode(",\"awaiting_completion\":false").waitsForCompletion)
    }

    func testOlderServersOmitTheFlag() throws {
        XCTAssertFalse(try decode("").waitsForCompletion)
    }

    func testFlagSurvivesTheLocalCopy() throws {
        let series = try decode(",\"awaiting_completion\":true")
        let copy = try JSONDecoder().decode(LibrarySeries.self, from: JSONEncoder().encode(series))
        XCTAssertTrue(copy.waitsForCompletion)
    }

    func testAutomaticFollowingKeepsTheCompletionAlert() throws {
        var state = AutoFollowState(); state.enabled = true
        let plan = AutoFollowPlan.make(library: [try decode(",\"awaiting_completion\":true")], followed: [], state: state)
        XCTAssertEqual(plan.follow, ["a"])
    }

    private func series(_ id: String, missing: Int?, unit: String = "volume", awaiting: Bool = false,
                        status: String = "completed", indexing: [String]? = nil) -> LibrarySeries {
        LibrarySeries(id: id, title: id, description: "", authors: [], language: "en", booksCount: 1, coverPath: "",
                      status: status, awaitingCompletion: awaiting, missingCount: missing, missingUnit: unit,
                      missingIndexingVolumes: indexing)
    }

    func testMissingBooksAreApartFromPublicationStatus() throws {
        let gap = try decode(",\"missing_count\":3,\"missing_unit\":\"chapter\"")
        XCTAssertEqual(gap.availability, .missing)
        XCTAssertEqual(gap.publicationStatus, .ongoing)
        XCTAssertEqual(gap.missingUnit, "chapter")
        XCTAssertEqual(series("a", missing: 3).publicationStatus, .completed)
        XCTAssertNotNil(series("a", missing: 3).availabilityLabel)
        XCTAssertNil(series("b", missing: 0).availabilityLabel)
        XCTAssertEqual(series("b", missing: 0).availability, .complete)
        XCTAssertEqual(try decode("").availability, .unknown)
        XCTAssertNil(try decode("").availabilityLabel)
    }

    func testBooksWithoutChapterIndexAreAStateOfTheirOwn() throws {
        let gap = try decode(",\"missing_count\":0,\"missing_indexing_volumes\":[\"3\",\"5\"]")
        XCTAssertEqual(gap.availability, .missingIndexing)
        XCTAssertEqual(gap.missingIndexingVolumes, ["3", "5"])
        XCTAssertEqual(gap.missingIndexingDescription, "3, 5")
        XCTAssertNotNil(gap.availabilityLabel)
        XCTAssertNil(gap.missingDescription)
        XCTAssertEqual(series("a", missing: 0, indexing: ["2"]).availability, .missingIndexing)
        XCTAssertEqual(series("a", missing: nil, indexing: ["2"]).availability, .missingIndexing)
        XCTAssertNil(series("a", missing: 0, indexing: []).availabilityLabel)
        XCTAssertNil(series("a", missing: 0).missingIndexingDescription)
    }

    func testMissingFilesAndMissingIndexCombine() throws {
        let both = try decode(",\"missing_count\":2,\"missing_indexing_volumes\":[\"3\"]")
        XCTAssertEqual(both.availability, .missingBoth)
        XCTAssertNotNil(both.missingDescription)
        XCTAssertEqual(both.missingIndexingDescription, "3")
        XCTAssertEqual(series("a", missing: 2, indexing: ["3"]).availability, .missingBoth)
        let waiting = series("a", missing: 2, awaiting: true, indexing: ["3"])
        XCTAssertEqual(waiting.availability, .awaiting)
    }

    func testWaitingForTheEndingIsNeverAGap() {
        let waiting = series("a", missing: 12, awaiting: true, status: "ongoing")
        XCTAssertEqual(waiting.availability, .awaiting)
        XCTAssertNil(waiting.missingDescription)
    }

    func testAvailabilityFilterFollowsTheResults() {
        let library = [series("a", missing: 2), series("b", missing: 0), series("c", missing: 0, awaiting: true)]
        let options = SeriesAvailability.available(in: library)
        XCTAssertEqual(options, [.all, .missing, .complete], "Scheduled series have their own place in Followed series")
        XCTAssertEqual(library.filter(SeriesAvailability.missing.matches).map(\.id), ["a"])
        XCTAssertEqual(library.filter(SeriesAvailability.all.matches).count, 3)
        XCTAssertEqual(SeriesAvailability.resolved("missing", in: options), .missing)
        XCTAssertEqual(SeriesAvailability.resolved("unknown", in: options), .all)
        XCTAssertEqual(SeriesAvailability.resolved("", in: options), .all)
    }

    func testScheduledSeriesStayOutOfTheOtherMenus() {
        func entry(_ id: String, _ status: String, _ category: String, _ language: String, scheduled: Bool) -> LibrarySeries {
            LibrarySeries(id: id, title: id, description: "", authors: [], language: language, booksCount: 0, coverPath: "",
                          status: status, category: category, awaitingCompletion: scheduled)
        }
        let library = [entry("a", "completed", "manga", "en", scheduled: false), entry("b", "ongoing", "manga", "en", scheduled: false),
                       entry("c", "ongoing", "manhwa", "en", scheduled: true), entry("d", "hiatus", "manga", "it", scheduled: true)]

        XCTAssertEqual(SeriesStatusFilter.available(in: library), [.all, .ongoing, .completed], "No hiatus entry for a scheduled series")
        XCTAssertEqual(library.filter(SeriesStatusFilter.ongoing.matches).map(\.id), ["b"])
        XCTAssertEqual(library.filter(SeriesStatusFilter.hiatus.matches).map(\.id), [])
        XCTAssertEqual(SeriesCategory.available(in: library), [.all, .manga])
        XCTAssertEqual(library.filter(SeriesCategory.manga.matches).map(\.id), ["a", "b"])
        XCTAssertEqual(LibraryLanguage.available(in: library).dropFirst().map { "\($0.code) \($0.count)" }, ["en 2"])
        XCTAssertFalse(LibraryLanguage.isUseful(for: library))
        XCTAssertEqual(library.filter { LibraryLanguage.matches("en", $0) }.map(\.id), ["a", "b"])

        XCTAssertEqual(library.filter(SeriesStatusFilter.all.matches).count, 4, "The whole library still shows them")
        XCTAssertEqual(library.filter(SeriesCategory.all.matches).count, 4)
        XCTAssertEqual(library.filter { LibraryLanguage.matches("", $0) }.count, 4)
        XCTAssertEqual(library[2].publicationStatus, .ongoing, "The series keeps its real state")

        XCTAssertEqual(LibrarySeries.scheduled(in: library, matching: "").map(\.id), ["c", "d"], "Whatever filter is saved")
        XCTAssertEqual(LibrarySeries.scheduled(in: library, matching: "D").map(\.id), ["d"])
        XCTAssertEqual(LibrarySeries.scheduled(in: library, matching: "a").map(\.id), [])
    }

    func testLabelsAreTranslated() {
        for key in ["In attesa del finale", "A scadenza", "Disponibilità", "Tutte le serie", "Con mancanti", "In pari",
                    "Non verificate", "Manca 1", "Mancano %d", "Mancanti in Tankarr", "1 volume", "%d volumi",
                    "1 capitolo", "%d capitoli", "A serie conclusa", "Download in Tankarr",
                    "Mancanti e senza indice", "Senza indice", "Senza indice dei capitoli",
                    "Tankarr segue questa serie e la scarica quando è conclusa."] {
            XCTAssertNotNil(L10n.english[key], key)
        }
    }
}
