import Foundation

/// Facts shown in the series screen: publication state and what the library holds.
public struct SeriesOverview: Equatable, Sendable {
    public let volumeCount: Int
    public let chapterCount: Int
    /// Lowest and highest whole volume numbers in the library.
    public let volumeRange: ClosedRange<Int>?
    /// Whole volume numbers between the lowest and the highest that the library lacks.
    public let missingVolumes: [Int]
    public let startedCount: Int

    /// `started` tells whether a book has a saved reading position.
    public init(books: [LibraryBook], started: (String) -> Bool = { _ in false }) {
        var volumes = Set<Int>()
        var volumeBooks = 0
        var chapterBooks = 0
        for book in books {
            if book.chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                volumeBooks += 1
                if let number = Self.wholeNumber(book.volume) { volumes.insert(number) }
            } else {
                chapterBooks += 1
            }
        }
        volumeCount = volumeBooks
        chapterCount = chapterBooks
        if let low = volumes.min(), let high = volumes.max() {
            volumeRange = low...high
            missingVolumes = (low...high).filter { !volumes.contains($0) }
        } else {
            volumeRange = nil
            missingVolumes = []
        }
        startedCount = books.filter { started($0.id) }.count
    }

    /// Missing numbers grouped in runs, e.g. [7, 8, 9, 12] → "7–9, 12".
    public static func compactRanges(_ numbers: [Int]) -> String {
        var parts: [String] = []
        var index = 0
        let sorted = Array(Set(numbers)).sorted()
        while index < sorted.count {
            var end = index
            while end + 1 < sorted.count, sorted[end + 1] == sorted[end] + 1 { end += 1 }
            parts.append(end == index ? "\(sorted[index])" : "\(sorted[index])–\(sorted[end])")
            index = end + 1
        }
        return parts.joined(separator: ", ")
    }

    private static func wholeNumber(_ value: String) -> Int? {
        guard let number = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)),
              number.isFinite, number >= 0, number < 100_000, number.rounded() == number else { return nil }
        return Int(number)
    }
}

public extension LibraryBook {
    /// Lists show only "Volume 2" or "Chapter 140", without the edition subtitle.
    /// The title stays visible only when the book has no volume or chapter number.
    var listSubtitle: String? {
        let title = self.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let numbered = !volume.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return numbered || title.isEmpty || title == label ? nil : title
    }
}

public extension SeriesStatusFilter {
    /// Label for one series, as opposed to the plural filter title.
    var seriesLabel: String {
        switch self {
        case .all, .unknown: return L10n.text("Sconosciuto")
        case .ongoing: return L10n.text("In corso")
        case .completed: return L10n.text("Conclusa")
        case .hiatus: return L10n.text("In pausa")
        case .cancelled: return L10n.text("Interrotta")
        }
    }

    var systemImage: String {
        switch self {
        case .all, .unknown: return "questionmark.circle"
        case .ongoing: return "arrow.triangle.2.circlepath"
        case .completed: return "checkmark.seal"
        case .hiatus: return "pause.circle"
        case .cancelled: return "xmark.octagon"
        }
    }
}
