import Foundation

public enum LibrarySort: String, CaseIterable, Identifiable, Sendable {
    case titleAscending, titleDescending, addedDescending, addedAscending
    case updatedDescending, updatedAscending
    case authorAscending, authorDescending, yearDescending, yearAscending

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .titleAscending: L10n.text("Titolo A–Z")
        case .titleDescending: L10n.text("Titolo Z–A")
        case .updatedDescending: L10n.text("Ultime aggiornate")
        case .updatedAscending: L10n.text("Aggiornate meno di recente")
        case .addedDescending: L10n.text("Ultime aggiunte")
        case .addedAscending: L10n.text("Prime aggiunte")
        case .authorAscending: L10n.text("Autore A–Z")
        case .authorDescending: L10n.text("Autore Z–A")
        case .yearDescending: L10n.text("Anno decrescente")
        case .yearAscending: L10n.text("Anno crescente")
        }
    }

    private var descending: Bool {
        switch self {
        case .titleDescending, .addedDescending, .updatedDescending, .authorDescending, .yearDescending: true
        default: false
        }
    }

    public func arrange(_ items: [LibrarySeries]) -> [LibrarySeries] {
        let locale = Locale.current
        let first: ComparisonResult = descending ? .orderedDescending : .orderedAscending
        func compare(_ a: String, _ b: String) -> ComparisonResult {
            a.compare(b, options: [.numeric, .caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
        }
        func titleFirst(_ a: LibrarySeries, _ b: LibrarySeries) -> Bool {
            let order = compare(a.title, b.title)
            return order == .orderedSame ? a.id < b.id : order == first
        }
        func sorted<Key>(_ key: (LibrarySeries) -> Key?, by compareKeys: (Key, Key) -> ComparisonResult) -> [LibrarySeries] {
            items.map { ($0, key($0)) }.sorted { lhs, rhs in
                switch (lhs.1, rhs.1) {
                case let (a?, b?):
                    let order = compareKeys(a, b)
                    if order != .orderedSame { return order == first }
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil): break
                }
                return titleFirst(lhs.0, rhs.0)
            }.map(\.0)
        }
        func numeric<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
            a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        }
        switch self {
        case .titleAscending, .titleDescending: return items.sorted(by: titleFirst)
        case .authorAscending, .authorDescending: return sorted({ $0.sortAuthor ?? $0.authorNames.first }, by: compare)
        case .updatedAscending, .updatedDescending: return sorted(\.lastUpdateMicros, by: numeric)
        case .addedAscending, .addedDescending: return sorted(\.addedAtMicros, by: numeric)
        case .yearAscending, .yearDescending: return sorted(\.sortYear, by: numeric)
        }
    }
}
