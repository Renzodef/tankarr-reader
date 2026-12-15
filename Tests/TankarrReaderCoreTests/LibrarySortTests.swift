import XCTest
@testable import TankarrReaderCore

final class LibrarySortTests: XCTestCase {
    private func series(_ id: String, _ title: String, _ authors: [String] = [],
                        added: Int64? = nil, year: Int? = nil, author: String? = nil) -> LibrarySeries {
        LibrarySeries(id: id, title: title, description: "", authors: authors, language: "it",
                      booksCount: 1, coverPath: "", addedAtMicros: added, sortYear: year, sortAuthor: author)
    }

    func testLibrarySortingUsesNaturalTitlesAndTankarrMetadataInBothDirections() {
        var items = [
            series("a", "Écho 10", ["Zoo"], added: 200, year: 2000, author: "Alba"),
            series("b", "Echo 2", [" ", "Luna"], added: 201, year: 1990),
            series("c", "Atlas", ["  "])
        ]
        items[0].lastUpdateMicros = 400
        items[1].lastUpdateMicros = 300
        let expected: [LibrarySort: [String]] = [
            .updatedDescending: ["a", "b", "c"], .updatedAscending: ["b", "a", "c"],
            .titleAscending: ["c", "b", "a"], .titleDescending: ["a", "b", "c"],
            .authorAscending: ["a", "b", "c"], .authorDescending: ["b", "a", "c"],
            .yearAscending: ["b", "a", "c"], .yearDescending: ["a", "b", "c"],
            .addedAscending: ["a", "b", "c"], .addedDescending: ["b", "a", "c"]
        ]
        for sort in LibrarySort.allCases {
            XCTAssertEqual(sort.arrange(items).map(\.id), expected[sort], sort.rawValue)
        }
        XCTAssertEqual(items.map(\.id), ["a", "b", "c"])
    }

    func testBookArrivalDecodesFromGatewayAndSurvivesOfflineCache() throws {
        let data = #"""
        {"books":[
            {"id":"a","label":"Vol 1","title":"","volume":"1","chapter":null,"unit":"volume","language":"it",
             "library_added_at_micros":1781234567123456,"library_added_estimated":true},
            {"id":"b","label":"Ch 2","title":"","volume":"","chapter":"2","unit":"chapter","language":"it"}
        ]}
        """#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let books = try decoder.decode(BooksResponse.self, from: Data(data.utf8)).books
        XCTAssertEqual(books[0].libraryAddedAtMicros, 1781234567123456)
        XCTAssertEqual(books[0].libraryAddedEstimated, true)
        XCTAssertNil(books[1].libraryAddedAtMicros)
        XCTAssertEqual(try JSONDecoder().decode([LibraryBook].self, from: JSONEncoder().encode(books)), books)
    }

    func testSameDateUsesTitleThenStableIDAndOldCachesStillDecode() throws {
        let payload = #"""
        [{"id":"a","title":"A","authors":[],"language":"it","description":"","books_count":1,"cover_path":""},
         {"id":"b","title":"B","authors":[],"language":"en","description":"","books_count":2,"cover_path":"",
          "added_at_micros":1781234567123456,"last_update_micros":1781234567123999,"last_update_estimated":true,"sort_year":1999,"sort_author":"Creator"}]
        """#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let rows = try decoder.decode([LibrarySeries].self, from: Data(payload.utf8))
        XCTAssertNil(rows[0].addedAtMicros)
        XCTAssertEqual(rows[1].addedAtMicros, 1781234567123456)
        XCTAssertEqual(rows[1].lastUpdateMicros, 1781234567123999)
        XCTAssertEqual(rows[1].lastUpdateEstimated, true)
        XCTAssertEqual(rows[1].sortYear, 1999)
        XCTAssertEqual(rows[1].sortAuthor, "Creator")
        XCTAssertEqual(try JSONDecoder().decode([LibrarySeries].self, from: JSONEncoder().encode(rows)), rows)
        let tied = [series("z", "B", added: 1), series("a", "A", added: 1), series("b", "B", added: 1)]
        XCTAssertEqual(LibrarySort.addedDescending.arrange(tied).map(\.id), ["b", "z", "a"])
        XCTAssertEqual(LibrarySort.addedAscending.arrange(tied.reversed()).map(\.id), ["a", "b", "z"])
    }
}
