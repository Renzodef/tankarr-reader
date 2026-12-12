import Foundation

/// Order of the books in a series screen, chosen per publication state.
public enum SeriesBookOrder: String, CaseIterable, Identifiable, Sendable {
    case oldestFirst, newestFirst
    public static let storageKey = "reader.series-book-order.v1"
    public var id: String { rawValue }
    public var title: String {
        L10n.text(self == .oldestFirst ? "Dal primo all’ultimo" : "Dall’ultimo al primo")
    }
    public var toggled: SeriesBookOrder { self == .oldestFirst ? .newestFirst : .oldestFirst }

    /// Completed series read from the start; unfinished ones show the latest release first.
    public static func defaultOrder(for status: SeriesStatusFilter) -> SeriesBookOrder {
        status == .completed ? .oldestFirst : .newestFirst
    }

    /// States the user can configure, in the library filter order.
    public static let configurableStates: [SeriesStatusFilter] = [.ongoing, .completed, .hiatus, .cancelled, .unknown]

    /// The setting is stored as "completed=newestFirst,ongoing=oldestFirst"; only overrides are kept.
    public static func order(for status: SeriesStatusFilter, setting: String) -> SeriesBookOrder {
        let key = status == .all ? SeriesStatusFilter.unknown.rawValue : status.rawValue
        for pair in setting.split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, parts[0] == key, let value = SeriesBookOrder(rawValue: parts[1]) { return value }
        }
        return defaultOrder(for: status == .all ? .unknown : status)
    }

    public static func setting(_ setting: String, status: SeriesStatusFilter, order: SeriesBookOrder) -> String {
        var values: [String: SeriesBookOrder] = [:]
        for state in configurableStates where state != status {
            let value = self.order(for: state, setting: setting)
            if value != defaultOrder(for: state) { values[state.rawValue] = value }
        }
        if order != defaultOrder(for: status) { values[status.rawValue] = order }
        return values.keys.sorted().map { "\($0)=\(values[$0]!.rawValue)" }.joined(separator: ",")
    }

    /// The library returns books from the first to the last.
    public func arrange<T>(_ books: [T]) -> [T] { self == .oldestFirst ? books : books.reversed() }
}
