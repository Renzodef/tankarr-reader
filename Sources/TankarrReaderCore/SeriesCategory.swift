import Foundation

/// Kind of work, sent by the gateway as `category`. `all` is only the "no filter" choice.
public enum SeriesCategory: String, CaseIterable, Identifiable, Sendable {
    case all, manga, manhwa, manhua, webtoon, fumetto, comic, bd
    case lightNovel = "light_novel"
    case novel, book, unknown

    public var id: String { rawValue }

    /// Name of one series and of the filter entry.
    public var title: String {
        switch self {
        case .all: return L10n.text("Tutte le categorie")
        case .manga: return "Manga"
        case .manhwa: return "Manhwa"
        case .manhua: return "Manhua"
        case .webtoon: return "Webtoon"
        case .fumetto: return L10n.text("Fumetto")
        case .comic: return "Comic"
        case .bd: return L10n.text("Bande dessinée")
        case .lightNovel: return "Light novel"
        case .novel: return L10n.text("Romanzo")
        case .book: return L10n.text("Libro")
        case .unknown: return L10n.text("Altro")
        }
    }

    public func matches(_ series: LibrarySeries) -> Bool {
        self == .all || series.seriesCategory == self
    }

    /// All first, followed by the categories present in the current results.
    public static func available(in series: [LibrarySeries]) -> [SeriesCategory] {
        let present = Set(series.map(\.seriesCategory))
        return allCases.filter { $0 == .all || present.contains($0) }
    }

    public static func resolved(_ saved: String, in options: [SeriesCategory]) -> SeriesCategory {
        guard let category = Self(rawValue: saved), options.contains(category) else { return .all }
        return category
    }
}

public extension LibrarySeries {
    /// Older servers send no category: the series then counts as `unknown`.
    var seriesCategory: SeriesCategory {
        SeriesCategory(rawValue: (category ?? "").lowercased()).flatMap { $0 == .all ? nil : $0 } ?? .unknown
    }
}
