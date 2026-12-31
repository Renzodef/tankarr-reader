import XCTest
@testable import TankarrReaderCore

final class LocalEditionTests: XCTestCase {
    private var previous = AppLanguage.system
    override func setUp() { previous = L10n.language }
    override func tearDown() { L10n.language = previous }

    private func decode(_ fields: String) throws -> LibrarySeries {
        let json = #"{"items":[{"id":"a","title":"The Work","description":"","authors":[],"language":"en","books_count":1,"cover_path":"/a""# + fields + "}]}"
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(LibraryResponse.self, from: Data(json.utf8)).items[0]
    }

    func testPrintedEditionShowsItsDetailsAndIsFoundBySearch() throws {
        let series = try decode(#","local_edition":{"language":"it","title":"L’opera","publisher":"Editore","volumes":2,"status":"completed","url":"https://example.com/a","source":"manual"}"#)
        let edition = try XCTUnwrap(series.localEdition)
        XCTAssertTrue(edition.isPrinted)
        XCTAssertEqual(edition.volumes, 2)
        XCTAssertEqual(edition.publicationStatus, .completed)
        XCTAssertEqual(edition.link?.host, "example.com")
        XCTAssertTrue(series.matchesLibrarySearch("opera"))
        L10n.language = .italian
        XCTAssertEqual(edition.heading, "Edizione in italiano")
        L10n.language = .english
        XCTAssertEqual(edition.heading, "Edition in Italian")
    }

    func testCatalogueTitleIsNotCalledAnEdition() throws {
        let edition = try XCTUnwrap(try decode(#","local_edition":{"language":"it","title":"L’opera","source":"catalogue"}"#).localEdition)
        L10n.language = .italian
        XCTAssertEqual(edition.heading, "Titolo in italiano")
        XCTAssertNil(edition.publicationStatus)
        XCTAssertNil(edition.link)
    }

    func testAnnouncedEditionHasItsOwnLabel() {
        L10n.language = .italian
        XCTAssertEqual(LocalEdition(language: "it", title: "L’opera", status: "announced").statusLabel, "Annunciata")
        XCTAssertEqual(LocalEdition(language: "it", title: "L’opera", status: "completed").statusLabel, "Conclusa")
        XCTAssertNil(LocalEdition(language: "it", title: "L’opera").statusLabel)
    }

    func testOlderServersAndUnsafeLinks() throws {
        XCTAssertNil(try decode("").localEdition)
        XCTAssertNil(LocalEdition(language: "it", title: "L’opera", url: "javascript:alert(1)").link)
    }
}
