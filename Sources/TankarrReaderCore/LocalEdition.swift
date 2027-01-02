import Foundation

/// The work in the country chosen on the server for local editions, beside the title of the library.
/// `source` is "catalogue" when only the title is known: that does not prove a publisher printed it.
public struct LocalEdition: Codable, Hashable, Sendable {
    public let language: String
    public let title: String
    public var publisher: String? = nil
    public var volumes: Int? = nil
    public var status: String? = nil
    public var url: String? = nil
    public var source: String? = nil

    public init(language: String, title: String, publisher: String? = nil, volumes: Int? = nil,
                status: String? = nil, url: String? = nil, source: String? = nil) {
        self.language = language
        self.title = title
        self.publisher = publisher
        self.volumes = volumes
        self.status = status
        self.url = url
        self.source = source
    }

    public var isPrinted: Bool { source != "catalogue" }

    /// "Edizione in italiano", or "Titolo in italiano" when no printed edition is known.
    public var heading: String {
        var name = LibraryLanguage.name(of: language)
        if L10n.locale.identifier.hasPrefix("it") { name = name.lowercased() }
        return L10n.format(isPrinted ? "Edizione in %@" : "Titolo in %@", name)
    }

    public var publicationStatus: SeriesStatusFilter? {
        SeriesStatusFilter(rawValue: (status ?? "").lowercased()).flatMap { $0 == .all || $0 == .unknown ? nil : $0 }
    }

    /// An edition can be announced before its first volume is out: a state the library itself does not have.
    public var statusLabel: String? {
        status?.lowercased() == "announced" ? L10n.text("Annunciata") : publicationStatus?.seriesLabel
    }

    /// The server sends several publishers in one text, separated by commas.
    public var publisherHeading: String { L10n.text(publisher?.contains(", ") == true ? "Editori" : "Editore") }

    /// The name of a known catalogue, as in the linked catalogues; otherwise what the link does.
    public var linkLabel: String { isKnownCard ? "AnimeClick" : L10n.text("Apri la scheda dell’edizione") }

    public var isKnownCard: Bool { ["animeclick.it", "www.animeclick.it"].contains(link?.host?.lowercased() ?? "") }

    /// Only web addresses are opened.
    public var link: URL? {
        guard let url = url.flatMap(URL.init(string:)), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
}
