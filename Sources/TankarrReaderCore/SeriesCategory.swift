import Foundation

/// Kind of work, sent by the gateway as `category`. `all` is only the "no filter" choice.
/// A work is a manga, manhwa, manhua, comic or novel; anything else is `unknown`.
public enum SeriesCategory: String, CaseIterable, Identifiable, Sendable {
    case all, manga, manhwa, manhua, comic, novel, unknown

    /// Categories retired by the library; older gateways may still send them.
    private static let retired: [String: SeriesCategory] = [
        "fumetto": .comic, "bd": .comic, "webtoon": .comic,
        "light_novel": .novel, "book": .novel,
    ]

    /// Maps a value sent by the gateway (or saved on the device) to one of the five categories.
    /// Returns nil when the value is not a category.
    public init?(serverValue: String) {
        let value = serverValue.trimmingCharacters(in: .whitespaces).lowercased()
        guard let category = Self(rawValue: value) ?? Self.retired[value] else { return nil }
        self = category
    }

    public var id: String { rawValue }

    /// Name of one series and of the filter entry.
    public var title: String {
        switch self {
        case .all: return L10n.text("Tutte le categorie")
        case .manga: return "Manga"
        case .manhwa: return "Manhwa"
        case .manhua: return "Manhua"
        case .comic: return "Comic"
        case .novel: return L10n.text("Romanzo")
        case .unknown: return L10n.text("Altro")
        }
    }

    public func matches(_ series: LibrarySeries) -> Bool {
        self == .all || (!series.waitsForCompletion && series.seriesCategory == self)
    }

    /// All first, followed by the categories present in the current results.
    public static func available(in series: [LibrarySeries]) -> [SeriesCategory] {
        let present = Set(series.filter { !$0.waitsForCompletion }.map(\.seriesCategory))
        return allCases.filter { $0 == .all || present.contains($0) }
    }

    public static func resolved(_ saved: String, in options: [SeriesCategory]) -> SeriesCategory {
        guard let category = Self(serverValue: saved), options.contains(category) else { return .all }
        return category
    }
}

public extension LibrarySeries {
    /// Older servers send no category: the series then counts as `unknown`.
    var seriesCategory: SeriesCategory {
        SeriesCategory(serverValue: category ?? "").flatMap { $0 == .all ? nil : $0 } ?? .unknown
    }
}
