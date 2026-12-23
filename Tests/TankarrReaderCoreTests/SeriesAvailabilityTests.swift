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
                        status: String = "completed") -> LibrarySeries {
        LibrarySeries(id: id, title: id, description: "", authors: [], language: "en", booksCount: 1, coverPath: "",
                      status: status, awaitingCompletion: awaiting, missingCount: missing, missingUnit: unit)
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

    func testWaitingForTheEndingIsNeverAGap() {
        let waiting = series("a", missing: 12, awaiting: true, status: "ongoing")
        XCTAssertEqual(waiting.availability, .awaiting)
        XCTAssertNil(waiting.missingDescription)
    }

    func testAvailabilityFilterFollowsTheResults() {
        let library = [series("a", missing: 2), series("b", missing: 0), series("c", missing: 0, awaiting: true)]
        let options = SeriesAvailability.available(in: library)
        XCTAssertEqual(options, [.all, .missing, .awaiting, .complete])
        XCTAssertEqual(library.filter(SeriesAvailability.missing.matches).map(\.id), ["a"])
        XCTAssertEqual(library.filter(SeriesAvailability.all.matches).count, 3)
        XCTAssertEqual(SeriesAvailability.resolved("missing", in: options), .missing)
        XCTAssertEqual(SeriesAvailability.resolved("unknown", in: options), .all)
        XCTAssertEqual(SeriesAvailability.resolved("", in: options), .all)
    }

    func testLabelsAreTranslated() {
        for key in ["In attesa del finale", "In attesa", "Disponibilità", "Tutte le serie", "Con mancanti", "In pari",
                    "Non verificate", "Manca 1", "Mancano %d", "Mancanti in Tankarr", "1 volume", "%d volumi",
                    "1 capitolo", "%d capitoli", "A serie conclusa", "Download in Tankarr",
                    "Tankarr segue questa serie e la scarica quando è conclusa.", "Nessuna serie in attesa del finale",
                    "Tankarr segue queste serie e le scarica quando sono concluse."] {
            XCTAssertNotNil(L10n.english[key], key)
        }
    }
}
