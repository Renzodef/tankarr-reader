import Foundation

/// What Tankarr holds of a series, apart from its publication state and category.
/// `all` is only the "no filter" choice.
public enum SeriesAvailability: String, CaseIterable, Identifiable, Sendable {
    case all, missing, awaiting, complete, unknown

    public var id: String { rawValue }

    /// Name of the filter entry.
    public var title: String {
        switch self {
        case .all: return L10n.text("Tutte le serie")
        case .missing: return L10n.text("Con mancanti")
        case .awaiting: return L10n.text("In attesa del finale")
        case .complete: return L10n.text("In pari")
        case .unknown: return L10n.text("Non verificate")
        }
    }

    public func matches(_ series: LibrarySeries) -> Bool {
        self == .all || series.availability == self
    }

    /// All first, followed by the states present in the current results.
    public static func available(in series: [LibrarySeries]) -> [SeriesAvailability] {
        let present = Set(series.map(\.availability))
        return allCases.filter { $0 == .all || present.contains($0) }
    }

    public static func resolved(_ saved: String, in options: [SeriesAvailability]) -> SeriesAvailability {
        guard let state = Self(rawValue: saved), options.contains(state) else { return .all }
        return state
    }
}

public extension LibrarySeries {
    var availability: SeriesAvailability {
        if waitsForCompletion { return .awaiting }
        guard let missingCount else { return .unknown }
        return missingCount > 0 ? .missing : .complete
    }

    /// Short label for the cover. Only gaps and series waiting for their ending are marked.
    var availabilityLabel: String? {
        switch availability {
        case .missing:
            let count = missingCount ?? 0
            return count == 1 ? L10n.text("Manca 1") : L10n.format("Mancano %d", count)
        case .awaiting: return L10n.text("In attesa")
        case .all, .complete, .unknown: return nil
        }
    }

    /// "3 volumes", "1 chapter": what is missing, for the series page.
    var missingDescription: String? {
        guard availability == .missing, let count = missingCount else { return nil }
        if missingUnit == "chapter" {
            return count == 1 ? L10n.text("1 capitolo") : L10n.format("%d capitoli", count)
        }
        return count == 1 ? L10n.text("1 volume") : L10n.format("%d volumi", count)
    }
}
