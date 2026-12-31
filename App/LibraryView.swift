import SwiftUI
import UniformTypeIdentifiers

private enum LibraryDestination: Hashable {
    case series(LibrarySeries)
    case author(String)
}

struct LibraryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var showBookmarks = false
    @State private var showDownloads = false
    @State private var path: [LibraryDestination] = []
    @State private var pendingSeries: String?
    @State private var showFollowed = false
    @State private var linkedBook: LinkedBook?
    private struct LinkedBook: Identifiable {
        let id: String
        let page: Int?
    }
    @AppStorage("librarySort") private var librarySort: LibrarySort = .titleAscending
    @AppStorage("libraryStatusFilter") private var statusFilterValue = SeriesStatusFilter.all.rawValue
    @AppStorage("libraryLanguageFilter") private var languageFilter = ""
    @AppStorage("libraryCategoryFilter") private var categoryFilterValue = SeriesCategory.all.rawValue
    @AppStorage("libraryAvailabilityFilter") private var availabilityFilterValue = SeriesAvailability.all.rawValue
    private var languageOptions: [LibraryLanguageOption] { LibraryLanguage.available(in: model.visibleLibrary, selected: languageFilter) }
    private var showsLanguageFilter: Bool { LibraryLanguage.isUseful(for: model.visibleLibrary, selected: languageFilter) }
    private var categoryCandidates: [LibrarySeries] {
        if showFollowed && model.offlineMode { return [] }
        return model.visibleLibrary.filter {
            (!showFollowed || (!$0.waitsForCompletion && model.followedSeries.contains($0.id)))
                && $0.matchesLibrarySearch(search) && LibraryLanguage.matches(languageFilter, $0)
        }
    }
    private var scheduledSeries: [LibrarySeries] {
        guard showFollowed, !model.offlineMode else { return [] }
        return LibrarySeries.scheduled(in: model.visibleLibrary, matching: search)
    }
    var body: some View {
        let availabilityBase = categoryCandidates
        let availabilityOptions = SeriesAvailability.available(in: availabilityBase)
        let availabilityFilter = SeriesAvailability.resolved(availabilityFilterValue, in: availabilityOptions)
        let categoryBase = availabilityBase.filter(availabilityFilter.matches)
        let categoryOptions = SeriesCategory.available(in: categoryBase)
        let categoryFilter = SeriesCategory.resolved(categoryFilterValue, in: categoryOptions)
        let candidates = categoryBase.filter(categoryFilter.matches)
        let statusOptions = SeriesStatusFilter.available(in: candidates)
        let statusFilter = SeriesStatusFilter.resolved(statusFilterValue, in: statusOptions)
        let filtered = librarySort.arrange(candidates.filter(statusFilter.matches))
        let scheduled = librarySort.arrange(scheduledSeries)
        let staleStatus = model.canBrowse && !model.isLibrarySyncing && statusFilter.rawValue != statusFilterValue
        let staleAvailability = model.canBrowse && !model.isLibrarySyncing && availabilityFilter.rawValue != availabilityFilterValue
        let staleCategory = model.canBrowse && !model.isLibrarySyncing && categoryFilter.rawValue != categoryFilterValue
        NavigationStack(path: $path) {
            ScrollView {
                if let error = model.error {
                    ContentUnavailableView(L10n.text("Connessione non riuscita"), systemImage: "wifi.exclamationmark", description: Text(error))
                    Button(L10n.text("Riprova")) { Task { await model.reconnect() } }.buttonStyle(.bordered)
                }
                if model.isLibrarySyncing && model.library.isEmpty {
                    Text(L10n.text("Apro la libreria…")).foregroundStyle(.secondary).padding(48)
                }
                else if !model.canBrowse {
                    ContentUnavailableView(L10n.text("La tua libreria, con te"), systemImage: "books.vertical", description: Text(L10n.text("Collega il lettore al tuo server Tankarr.")))
                    Button(L10n.text("Configura connessione")) { model.showConnection = true }.buttonStyle(.borderedProminent)
                    Button(L10n.text("Esplora la demo")) { Task { await model.startDemo() } }.padding(.top, 8)
                } else {
                    if scheduled.isEmpty {
                        LibrarySeriesGrid(series: filtered)
                    } else {
                        if !filtered.isEmpty {
                            LibraryGroupTitle(title: L10n.text("Serie seguite"), count: filtered.count)
                                .accessibilityIdentifier("followed-group")
                            LibrarySeriesGrid(series: filtered)
                        }
                        LibraryGroupTitle(title: SeriesAvailability.awaiting.title, count: scheduled.count)
                            .accessibilityIdentifier("scheduled-group")
                        LibrarySeriesGrid(series: scheduled)
                    }
                    if filtered.isEmpty && scheduled.isEmpty {
                        if showFollowed && model.offlineMode {
                            ContentUnavailableView(L10n.text("Serie seguite non disponibili offline"), systemImage: "bell.slash",
                                description: Text(L10n.text("Torna online per vedere le serie seguite e gestire le notifiche.")))
                        } else if categoryFilter != .all && search.isEmpty {
                            ContentUnavailableView(L10n.text("Nessuna serie in questa categoria"), systemImage: "square.stack",
                                description: Text(L10n.text("Scegli un’altra categoria o mostra tutte le serie.")))
                            Button(L10n.text("Mostra tutte")) { categoryFilterValue = SeriesCategory.all.rawValue }
                                .buttonStyle(.bordered).accessibilityIdentifier("category-filter-reset")
                        } else if !languageFilter.isEmpty && search.isEmpty {
                            ContentUnavailableView(L10n.text("Nessuna serie in questa lingua"), systemImage: "globe",
                                description: Text(L10n.text("Scegli un’altra lingua o mostra tutte le serie.")))
                            Button(L10n.text("Mostra tutte")) { languageFilter = "" }
                                .buttonStyle(.bordered).accessibilityIdentifier("language-filter-reset")
                        } else if showFollowed && search.isEmpty {
                            ContentUnavailableView(L10n.text("Nessuna serie seguita"), systemImage: "bell",
                                description: Text(L10n.text("Apri una serie e tocca Segui per ricevere gli avvisi dei nuovi capitoli.")))
                        } else if model.offlineMode && search.isEmpty {
                            ContentUnavailableView(L10n.text("Nessun download"), systemImage: "arrow.down.circle",
                                description: Text(L10n.text("Disattiva Offline per scegliere i libri da scaricare.")))
                        } else { ContentUnavailableView.search(text: search) }
                    }
                }
            }
            .id(librarySort)
            .navigationTitle("Tankarr")
            .modifier(LibrarySearch(text: $search))
            .scrollBounceBehavior(.always, axes: .vertical)
            .refreshable { await model.refresh() }
            .navigationDestination(for: LibraryDestination.self) { destination in
                switch destination {
                case .series(let series): SeriesView(series: series)
                case .author(let name): AuthorSeriesView(author: name)
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if model.isLibrarySyncing {
                        ProgressView()
                            .accessibilityLabel(L10n.text("Sincronizzazione con Tankarr…"))
                            .accessibilityIdentifier("library-sync-progress")
                    } else if model.canBrowse {
                        Button { Task { await model.refreshFromControls() } } label: {
                            Label(L10n.text("Aggiorna Tankarr"), systemImage: "arrow.clockwise")
                        }.accessibilityIdentifier("library-refresh")
                    }
                    if model.canViewBookmarks {
                        Button { showBookmarks = true } label: {
                            Label(L10n.text("Segnalibri"), systemImage: "bookmark")
                        }.accessibilityIdentifier("bookmarks")
                    }
                    Button { showDownloads = true } label: {
                        Label(L10n.text("Download"), systemImage: "arrow.down.circle")
                    }.accessibilityIdentifier("downloads")
                    libraryActions(statusOptions: statusOptions, statusFilter: statusFilter,
                                   categoryOptions: categoryOptions, categoryFilter: categoryFilter,
                                   availabilityOptions: availabilityOptions, availabilityFilter: availabilityFilter)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    if model.offlineMode {
                        Button { Task { await model.reconnect() } } label: {
                            Label(L10n.text("Torna online"), systemImage: "wifi")
                        }.font(.caption).disabled(model.busy).accessibilityIdentifier("return-online")
                    } else {
                        Image(systemName: "lock.shield")
                        Text(L10n.text("Libreria in sola lettura")).font(.caption).singleLine()
                    }
                    Spacer()
                    Text(model.endpointLabel).font(.caption2).singleLine()
                }.foregroundStyle(.secondary).padding(.horizontal).padding(.vertical, 8).background(.bar)
            }
        }
        .sheet(isPresented: $model.showConnection) {
            ConnectionView()
                .environmentObject(model)
                .environmentObject(model.downloads)
        }
        .onChange(of: staleStatus, initial: true) { _, stale in
            if stale { statusFilterValue = SeriesStatusFilter.all.rawValue }
        }
        .onChange(of: staleAvailability, initial: true) { _, stale in
            if stale { availabilityFilterValue = SeriesAvailability.all.rawValue }
        }
        .onChange(of: staleCategory, initial: true) { _, stale in
            if stale { categoryFilterValue = SeriesCategory.all.rawValue }
        }
        .onChange(of: model.pendingPushSeriesID) { _, _ in openPushSeries() }
        .onChange(of: model.library.map(\.id)) { _, _ in openPushSeries(); openReaderLink() }
        .onChange(of: model.busy) { _, busy in if !busy { openPushSeries(); openReaderLink() } }
        .onChange(of: model.pendingLink) { _, _ in openReaderLink() }
        .onChange(of: model.offlineMode) { _, _ in openReaderLink() }
        .onAppear { openReaderLink() }
        .fullScreenCover(item: $linkedBook) { book in
            ReaderView(bookID: book.id, openingPage: book.page)
                .environmentObject(model)
        }
        .sheet(isPresented: $showBookmarks, onDismiss: openPendingSeries) {
            BookmarksView { pendingSeries = $0; showBookmarks = false }
                .environmentObject(model)
                .environmentObject(model.downloads)
        }
        .sheet(isPresented: $showDownloads, onDismiss: openPendingSeries) {
            DownloadsView { pendingSeries = $0; showDownloads = false }
                .environmentObject(model)
                .environmentObject(model.downloads)
        }
    }
    private func libraryActions(statusOptions: [SeriesStatusFilter], statusFilter: SeriesStatusFilter,
                                categoryOptions: [SeriesCategory], categoryFilter: SeriesCategory,
                                availabilityOptions: [SeriesAvailability], availabilityFilter: SeriesAvailability) -> some View {
        Menu {
            if model.canBrowse {
                Menu {
                    Picker(L10n.text("Ordina per"), selection: $librarySort) {
                        ForEach(LibrarySort.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                } label: {
                    Label(L10n.text("Ordina per"), systemImage: "arrow.up.arrow.down")
                }.accessibilityValue(librarySort.title).accessibilityIdentifier("library-sort")
            }
            if model.canBrowse && categoryOptions.count > 2 {
                Menu {
                    Picker(L10n.text("Categoria della serie"), selection: Binding(
                        get: { categoryFilter }, set: { categoryFilterValue = $0.rawValue }
                    )) {
                        ForEach(categoryOptions) { option in Text(option.title).tag(option) }
                    }
                } label: {
                    Label(L10n.text("Categoria della serie"), systemImage: "square.stack")
                }.accessibilityValue(categoryFilter.title).accessibilityIdentifier("category-filter")
            }
            if model.canBrowse && statusOptions.count > 2 {
                Menu {
                    Picker(L10n.text("Stato della serie"), selection: Binding(
                        get: { statusFilter }, set: { statusFilterValue = $0.rawValue }
                    )) {
                        ForEach(statusOptions) { option in Text(option.title).tag(option) }
                    }
                } label: {
                    Label(L10n.text("Stato della serie"), systemImage: "line.3.horizontal.decrease.circle")
                }.accessibilityValue(statusFilter.title).accessibilityIdentifier("status-filter")
            }
            if model.canBrowse && availabilityOptions.count > 2 {
                Menu {
                    Picker(L10n.text("Disponibilità"), selection: Binding(
                        get: { availabilityFilter }, set: { availabilityFilterValue = $0.rawValue }
                    )) {
                        ForEach(availabilityOptions) { option in Text(option.title).tag(option) }
                    }
                } label: {
                    Label(L10n.text("Disponibilità"), systemImage: "puzzlepiece")
                }.accessibilityValue(availabilityFilter.title).accessibilityIdentifier("availability-filter")
            }
            if model.canBrowse && showsLanguageFilter {
                Menu {
                    Picker(L10n.text("Lingua della serie"), selection: $languageFilter) {
                        ForEach(languageOptions) { option in
                            Text(option.code.isEmpty ? option.title : "\(option.title) (\(option.count))").tag(option.code)
                        }
                    }
                } label: {
                    Label(L10n.text("Lingua della serie"), systemImage: "globe")
                }.accessibilityValue(languageFilter.isEmpty ? L10n.text("Tutte le lingue") : LibraryLanguage.name(of: languageFilter))
                    .accessibilityIdentifier("language-filter")
            }
            if model.followingWritable || model.isDemo || !model.followedSeries.isEmpty {
                Button { showFollowed.toggle() } label: {
                    Label(L10n.text("Serie seguite"), systemImage: showFollowed ? "checkmark" : "bell")
                }.accessibilityValue(L10n.text(showFollowed ? "Attiva" : "Disattiva"))
                    .accessibilityIdentifier("followed-series-filter")
            }
            if model.canBrowse {
                Button {
                    Task { if model.offlineMode { await model.reconnect() } else { await model.useOffline() } }
                } label: {
                    Label(L10n.text(model.offlineMode ? "Torna online" : "Modalità offline"),
                          systemImage: model.offlineMode ? "wifi" : "wifi.slash")
                }.disabled(model.busy).accessibilityIdentifier("offline-mode")
            }
            Button { model.showConnection = true } label: {
                Label(L10n.text("Connessione"), systemImage: "network")
            }.accessibilityIdentifier("connection-settings")
        } label: {
            Label(L10n.text("Opzioni libreria"), systemImage: "ellipsis.circle")
        }.accessibilityIdentifier("library-actions")
    }

    private func openPendingSeries() {
        guard let id = pendingSeries else { return }; pendingSeries = nil
        if let series = model.series(id) { path = [.series(series)] }
    }
    private func openReaderLink() {
        // Wait for connection or offline mode before resolving the incoming link.
        guard !model.busy, model.canBrowse, model.api != nil || model.offlineMode || model.isDemo,
              let link = model.pendingLink else { return }
        model.pendingLink = nil
        switch link {
        case .series(let id):
            guard let series = model.series(id) else { return }
            linkedBook = nil
            showBookmarks = false
            showDownloads = false
            model.showConnection = false
            path = [.series(series)]
        case .book(let id, let pageIndex):
            let book = LinkedBook(id: id, page: pageIndex)
            let sheetOpen = showBookmarks || showDownloads || model.showConnection
            showBookmarks = false
            showDownloads = false
            model.showConnection = false
            linkedBook = nil
            // The full-screen reader must wait for the sheet to dismiss.
            if sheetOpen {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { linkedBook = book }
            } else {
                linkedBook = book
            }
        }
    }
    private func openPushSeries() {
        guard !model.busy, model.canBrowse, let id = model.pendingPushSeriesID, let series = model.series(id) else { return }
        model.pendingPushSeriesID = nil
        showBookmarks = false; showDownloads = false; model.showConnection = false
        path = [.series(series)]
    }
}

private struct LibrarySearch: ViewModifier {
    @Binding var text: String

    func body(content: Content) -> some View {
        if ProcessInfo.processInfo.isiOSAppOnMac {
            // UIKit's navigation search presentation can trap during window focus on Mac.
            content.safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField(L10n.text("Cerca per titolo o autore"), text: $text)
                        .textFieldStyle(.plain)
                        .accessibilityIdentifier("library-search-field")
                    if !text.isEmpty {
                        Button { text = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.text("Cancella ricerca"))
                    }
                }
                .padding(9)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
        } else {
            content.searchable(text: $text, prompt: L10n.text("Cerca per titolo o autore"))
        }
    }
}

/// One line that shrinks a little before it truncates, so the rows of a list keep the same height.
/// Accessibility text sizes keep wrapping: cutting the text there would hide it.
private struct SingleLine: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let wraps = dynamicTypeSize.isAccessibilitySize
        content.lineLimit(wraps ? nil : 1).minimumScaleFactor(wraps ? 1 : 0.6)
    }
}

extension View {
    func singleLine() -> some View { modifier(SingleLine()) }
}

private struct LibraryDate: View {
    let micros: Int64?
    var estimated: Bool? = nil
    var update = false

    private var label: String {
        guard let micros else {
            return L10n.text(update ? "Data di aggiornamento non disponibile" : "Data di ingresso non disponibile")
        }
        let date = Date(timeIntervalSince1970: Double(micros) / 1_000_000)
        let stamp = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale))
        let text = L10n.format(update ? "Aggiornamento del %@" : "In libreria dal %@", stamp)
        return estimated == true ? L10n.format("%@ (stima)", text) : text
    }

    var body: some View {
        Text(label).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.leading).singleLine()
    }
}

private struct CoverBadge: View {
    let text: String
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
            Text(text)
        }
        .font(.caption2.weight(.semibold)).foregroundStyle(color).singleLine()
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

private struct LibraryGroupTitle: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.title3.bold())
            Text("\(count)").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal).padding(.top)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

private struct LibrarySeriesGrid: View {
    @AppStorage("librarySort") private var librarySort: LibrarySort = .titleAscending
    let series: [LibrarySeries]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var downloads: DownloadManager
    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 16, alignment: .top)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
            ForEach(series) { entry in
                NavigationLink(value: LibraryDestination.series(entry)) {
                    VStack(alignment: .leading, spacing: 8) {
                        CoverView(series: entry)
                            .overlay(alignment: .topLeading) {
                                if entry.seriesCategory != .unknown {
                                    Text(entry.seriesCategory.title).font(.caption2.weight(.semibold)).singleLine()
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(.ultraThinMaterial, in: Capsule()).padding(6)
                                        .accessibilityIdentifier("category-\(entry.id)")
                                }
                            }
                            .overlay(alignment: .bottomLeading) {
                                // Stacked, not side by side: two capsules do not fit on the narrowest cover.
                                VStack(alignment: .leading, spacing: 4) {
                                    if let label = entry.availabilityLabel {
                                        CoverBadge(text: label, systemImage: entry.availability.systemImage,
                                                   color: entry.availability.color)
                                            .accessibilityIdentifier("availability-\(entry.id)")
                                    }
                                    let status = entry.publicationStatus
                                    if status != .unknown {
                                        CoverBadge(text: status.seriesLabel, systemImage: status.systemImage, color: status.color)
                                            .accessibilityIdentifier("status-\(entry.id)")
                                    }
                                }.padding(6)
                            }
                        Text(entry.title).font(.headline).lineLimit(2, reservesSpace: true).foregroundStyle(.primary)
                        if librarySort == .updatedAscending || librarySort == .updatedDescending {
                            LibraryDate(micros: entry.lastUpdateMicros, estimated: entry.lastUpdateEstimated, update: true)
                        } else if librarySort == .addedAscending || librarySort == .addedDescending {
                            LibraryDate(micros: entry.addedAtMicros)
                        }
                        if entry.waitsForCompletion && entry.booksCount == 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "hourglass")
                                Text(L10n.text("In attesa del finale"))
                            }.font(.caption).foregroundStyle(.secondary).singleLine()
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("awaiting-\(entry.id)")
                        } else {
                            Text(L10n.format(model.offlineMode ? "%d file scaricati" : "%d file disponibili",
                                model.offlineMode ? downloads.completedCounts[entry.id, default: 0] : entry.booksCount))
                                .font(.caption).foregroundStyle(.secondary).singleLine()
                        }
                    }.frame(maxWidth: .infinity, alignment: .topLeading)
                }.buttonStyle(.plain)
            }
        }.padding()
    }
}

private struct AuthorSeriesView: View {
    let author: String
    @AppStorage("librarySort") private var librarySort: LibrarySort = .titleAscending
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let series = librarySort.arrange(model.visibleLibrary.filter { $0.hasAuthor(author) })
        ScrollView {
            if series.isEmpty {
                ContentUnavailableView(L10n.text("Nessuna serie di questo autore"), systemImage: "books.vertical")
            } else {
                LibrarySeriesGrid(series: series)
            }
        }
        .navigationTitle(author)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BookmarksView: View {
    var onShowSeries: (String) -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss
    @State private var selected: ReaderBookmark?
    @State private var pendingSeries: String?
    @AppStorage("reader.bookmarks.sort.v1") private var sorting: ReaderListSort = .recent
    private var orderedBookmarks: [ReaderBookmark] {
        ReaderListOrdering.bookmarks(model.visibleBookmarks, sort: sorting)
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(L10n.text(model.isDemo ? "I segnalibri della demo restano su questo dispositivo." : model.offlineMode ? "Segnalibri delle serie scaricate. Le modifiche restano sul dispositivo e si sincronizzano quando torni online." :
                        "Un segnalibro per serie, condiviso con Tankarr e gli altri dispositivi. Salvalo dal lettore per scegliere dove riprendere."))
                        .font(.callout).foregroundStyle(.secondary)
                    Text(L10n.text("Apri un capitolo e tocca l’icona Segnalibro in alto, poi Salva segnalibro."))
                        .font(.callout).foregroundStyle(.secondary)
                    Picker(L10n.text("Ordina per"), selection: $sorting) {
                        ForEach(ReaderListSort.allCases) { option in Text(option.title).tag(option) }
                    }.accessibilityIdentifier("bookmarks-sort")
                }
                if !model.pendingBookmarkSeries.isEmpty {
                    Section {
                        Label(L10n.format("%d modifiche in attesa di sincronizzazione", model.pendingBookmarkSeries.count),
                              systemImage: "arrow.triangle.2.circlepath")
                            .font(.callout).foregroundStyle(.secondary)
                            .accessibilityIdentifier("bookmark-sync-pending")
                    }
                }
                if let error = model.bookmarkError {
                    Section { Text(error).foregroundStyle(.orange); Button(L10n.text("Aggiorna segnalibri")) { Task { await model.refreshBookmarks() } } }
                }
                if model.bookmarksLoading { ProgressView(L10n.text("Carico i segnalibri…")) }
                if model.visibleBookmarks.isEmpty && !model.bookmarksLoading {
                    ContentUnavailableView(L10n.text("Nessun segnalibro"), systemImage: "bookmark", description: Text(L10n.text("Apri un libro e usa Segnalibro per salvare una pagina.")))
                }
                ForEach(orderedBookmarks) { bookmark in
                    let available = !model.offlineMode || downloads.item(bookmark.bookId)?.complete == true
                    Button {
                        if available { selected = bookmark } else { onShowSeries(bookmark.seriesId) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bookmark.seriesTitle).font(.headline).foregroundStyle(.primary)
                            Text(L10n.format("%@ · Pagina %d", bookmark.label, bookmark.pageIndex + 1)).font(.subheadline).foregroundStyle(.secondary).singleLine()
                            if available { Label(L10n.text("Riprendi lettura"), systemImage: "book.pages").font(.caption).singleLine() }
                            else {
                                Text(L10n.text("Non scaricato · Apri la serie"))
                                    .font(.caption).foregroundStyle(.secondary).singleLine()
                            }
                        }.padding(.vertical, 4)
                    }.accessibilityIdentifier("bookmark-\(bookmark.seriesId)")
                        .swipeActions {
                            if model.canUseBookmarks {
                                Button(L10n.text("Rimuovi"), role: .destructive) { Task { await model.removeBookmark(bookmark) } }
                            }
                        }.disabled(model.bookmarkBusy || model.bookmarksLoading)
                }
                if model.bookmarkBusy { ProgressView(L10n.text("Aggiorno i segnalibri…")) }
            }.navigationTitle(L10n.text("Segnalibri"))
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Chiudi")) { dismiss() } } }
                .task { await model.refreshBookmarks() }
                .refreshable { await model.refreshBookmarks() }
                .fullScreenCover(item: $selected, onDismiss: {
                    if let id = pendingSeries { pendingSeries = nil; onShowSeries(id) }
                }) { bookmark in
                    ReaderView(bookID: bookmark.bookId, openingPage: bookmark.pageIndex,
                        onShowSeries: { pendingSeries = $0; selected = nil })
                        .environmentObject(model)
                }
        }
    }
}

struct CoverView: View {
    let series: LibrarySeries
    @EnvironmentObject private var model: AppModel
    @State private var image: UIImage?
    var body: some View {
        Rectangle().fill(Color.secondary.opacity(0.12))
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    } else {
                        Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .ignore).accessibilityLabel(series.title)
            .accessibilityIdentifier("cover-\(series.id)")
            .onChange(of: model.imageSession) { _, _ in image = nil }
            .task(id: "\(series.id)-\(model.coverRevision)") {
                let loaded = await model.cover(series.id)
                if !Task.isCancelled { image = loaded }
            }
    }
}

struct SeriesView: View {
    private struct Opening: Identifiable {
        let id: String
        var page: Int? = nil
    }
    let series: LibrarySeries
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var downloads: DownloadManager
    @ObservedObject private var push = ReaderPush.shared
    @State private var books: [LibraryBook] = []
    @State private var loadedCatalogueLinks: [CatalogueLink]?
    @State private var loading = true
    @State private var error: String?
    @State private var selected: Opening?
    @State private var bookmarkUnavailable = false
    @State private var showDownloadRange = false
    @State private var confirmRemoveSeries = false
    @State private var removeBookID: String?
    @AppStorage(SeriesBookOrder.storageKey) private var orderSetting = ""
    private var bookOrder: SeriesBookOrder { SeriesBookOrder.order(for: series.publicationStatus, setting: orderSetting) }
    private var bookmarkDownloads: [LibraryBook] {
        DownloadSelection.fromBookmark(model.bookmarks.first { $0.seriesId == series.id }, seriesID: series.id, books: books)
    }
    private var bookmark: ReaderBookmark? { model.bookmarks.first { $0.seriesId == series.id } }
    var body: some View {
        List {
            // The navigation bar cuts a long title: here it is always whole.
            Section {
                Text(series.title).font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("series-full-title")
            }
            infoSection
            localEditionSection
            let authors = series.authorNames
            if !authors.isEmpty {
                Section(L10n.text("Autori")) {
                    ForEach(authors, id: \.self) { author in
                        NavigationLink(value: LibraryDestination.author(author)) {
                            Label(author, systemImage: "person.crop.circle")
                        }
                    }
                }
            }
            if model.followingWritable || model.isDemo || model.followedSeries.contains(series.id) {
                Section {
                    Button { Task { await model.toggleFollowing(series.id) } } label: {
                        HStack {
                            Label(L10n.text(model.followedSeries.contains(series.id) ? "Serie seguita" : "Segui la serie"),
                                  systemImage: model.followedSeries.contains(series.id) ? "bell.fill" : "bell.badge")
                            Spacer()
                            if model.followingBusy.contains(series.id) { ProgressView() }
                        }
                    }.disabled(!model.canFollowSeries || model.followingBusy.contains(series.id))
                        .accessibilityIdentifier("series-follow")
                        .accessibilityValue(L10n.text(model.followedSeries.contains(series.id) ? "Attiva" : "Disattiva"))
                    Text(L10n.text("Ricevi un avviso quando un nuovo capitolo è disponibile nella tua libreria."))
                        .font(.caption).foregroundStyle(.secondary).singleLine()
                    if !model.isDemo, model.followedSeries.contains(series.id) {
                        if !model.pushNotificationsAvailable {
                            Text(L10n.text("Le notifiche push non sono ancora configurate su questo server."))
                                .font(.caption).foregroundStyle(.orange).singleLine()
                        } else {
                            if push.registered {
                                Label(L10n.text(push.quiet ? "Notifiche silenziose su questo dispositivo" : "Notifiche attive su questo dispositivo"),
                                      systemImage: push.quiet ? "bell.slash" : "bell.fill")
                                    .font(.caption).singleLine()
                            }
                            if push.permission == .denied || (push.registered && push.quiet) {
                                Button(L10n.text("Apri impostazioni notifiche")) {
                                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                                }.accessibilityIdentifier("notification-settings")
                            } else if !push.registered {
                                if push.permission == nil || push.permission == .notDetermined {
                                    Button(L10n.text("Attiva notifiche")) { Task { await push.requestPermission() } }
                                        .accessibilityIdentifier("enable-push-notifications")
                                } else {
                                    Button(L10n.text("Riprova registrazione notifiche")) { Task { await push.synchronize() } }
                                        .accessibilityIdentifier("retry-push-registration")
                                }
                            }
                            if let message = push.notice { Text(message).font(.caption).foregroundStyle(.orange) }
                        }
                    }
                    if let error = model.followingError { Text(error).font(.caption).foregroundStyle(.orange) }
                }
            }
            if let bookmark {
                Section {
                    Button {
                        if model.offlineMode && downloads.item(bookmark.bookId)?.complete != true {
                            bookmarkUnavailable = true
                        } else { selected = Opening(id: bookmark.bookId, page: bookmark.pageIndex) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(L10n.text("Riprendi dal segnalibro"), systemImage: "bookmark.fill").font(.headline)
                            Text(L10n.format("%@ · Pagina %d", bookmark.label, bookmark.pageIndex + 1))
                                .font(.caption).foregroundStyle(.secondary).singleLine()
                        }.padding(.vertical, 4)
                    }.accessibilityIdentifier("series-resume-bookmark")
                }
            } else if model.canUseBookmarks && !(series.waitsForCompletion && books.isEmpty) {
                Section {
                    Label(L10n.text("Apri un capitolo e tocca l’icona Segnalibro in alto, poi Salva segnalibro."), systemImage: "bookmark")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if !series.description.isEmpty {
                Section { Text(series.description).font(.callout).foregroundStyle(.secondary).lineLimit(7) }
            }
            if !model.offlineMode {
                catalogueSection
            }
            if loading { ProgressView(L10n.text("Carico i libri…")) }
            if let error { Section { Text(error); Button(L10n.text("Riprova")) { Task { await load() } } } }
            if downloads.hasDownloads(seriesID: series.id) {
                Section(L10n.text("Download della serie")) {
                    Text(L10n.format("%d libri scaricati · %d in coda",
                        downloads.items.filter { $0.series.id == series.id && $0.complete }.count,
                        downloads.queuedCount(seriesID: series.id)))
                        .accessibilityIdentifier("series-download-summary")
                    if let error = downloads.storageError { Text(error.localizedDescription).foregroundStyle(.orange) }
                }
            }
            Section {
                if series.waitsForCompletion && books.isEmpty && !loading && error == nil {
                    Label(L10n.text("Tankarr segue questa serie e la scarica quando è conclusa."), systemImage: "hourglass")
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("series-awaiting-notice")
                }
                ForEach(bookOrder.arrange(books)) { book in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Button { selected = Opening(id: book.id) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: model.position(book.id) > 0 ? "book.pages" : "book.closed").foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(book.label).foregroundStyle(.primary).singleLine()
                                        LibraryDate(micros: book.libraryAddedAtMicros, estimated: book.libraryAddedEstimated)
                                        if let subtitle = book.listSubtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).singleLine() }
                                    }
                                    // Not a Spacer: its minimum length and extra spacing took the width the label needs.
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(book.language.uppercased()).font(.caption2).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                            }.buttonStyle(.plain)
                            DownloadBookControl(series: series, book: book)
                        }
                        DownloadBookProgress(bookID: book.id)
                    }.padding(.vertical, 4)
                    .swipeActions {
                        if downloads.item(book.id) != nil || downloads.queuePosition(book.id) != nil {
                            Button(L10n.text("Rimuovi download"), role: .destructive) { removeBookID = book.id }
                        }
                    }
                }
            } header: {
                HStack {
                    Text(L10n.text("Disponibili da leggere"))
                    Spacer()
                    if books.count > 1 {
                        // Flips the order for every series in the same state, as in Settings.
                        Button {
                            orderSetting = SeriesBookOrder.setting(orderSetting, status: series.publicationStatus, order: bookOrder.toggled)
                        } label: {
                            Label(bookOrder.title, systemImage: bookOrder == .newestFirst ? "arrow.down" : "arrow.up")
                                .font(.caption).textCase(nil)
                        }.accessibilityIdentifier("series-book-order")
                            .accessibilityHint(L10n.text("Inverte l’ordine per tutte le serie con lo stesso stato."))
                    }
                }
            }
        }.navigationTitle(series.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if model.canDownload && !books.isEmpty {
                            Button(L10n.text("Scarica intervallo…")) { showDownloadRange = true }
                                .accessibilityIdentifier("download-range")
                            Button(L10n.text("Scarica dal segnalibro alla fine")) { enqueue(bookmarkDownloads) }
                                .disabled(bookmarkDownloads.isEmpty || model.bookmarksLoading)
                                .accessibilityIdentifier("download-from-bookmark")
                            Button(L10n.text("Scarica tutti")) { enqueue(books) }
                                .accessibilityIdentifier("download-series")
                        }
                        Button(L10n.text("Rimuovi download della serie"), role: .destructive) { confirmRemoveSeries = true }
                            .disabled(!downloads.hasDownloads(seriesID: series.id))
                            .accessibilityIdentifier("remove-series-downloads")
                    } label: { Image(systemName: "arrow.down.circle") }
                        .accessibilityLabel(L10n.text("Download della serie")).accessibilityIdentifier("series-downloads")
                }
            }
            .task(id: "\(model.offlineMode)-\(model.api != nil)") { await load(); await model.refreshBookmarks(); await model.refreshFollows() }
            .task(id: model.offlineMode) { await loadCatalogueLinks() }
            .refreshable {
                async let catalogues: Void = loadCatalogueLinks(reload: true)
                await load(); await model.refreshBookmarks(); await model.refreshFollows()
                await catalogues
            }
            .onChange(of: downloads.items.filter { $0.complete && $0.series.id == series.id }.map(\.id)) { _, _ in
                if model.offlineMode { books = OfflineLibrary.books(seriesID: series.id, downloads: downloads.items) }
            }
            .fullScreenCover(item: $selected) {
                ReaderView(bookID: $0.id, openingPage: $0.page)
                    .environmentObject(model)
            }
            .alert(L10n.text("Segnalibro non disponibile offline"), isPresented: $bookmarkUnavailable) {
                Button(L10n.text("OK"), role: .cancel) {}
            } message: { Text(L10n.text("Il capitolo del segnalibro non è scaricato. Torna online per leggerlo.")) }
            .sheet(isPresented: $showDownloadRange) {
                SeriesDownloadRangeView(series: series, books: books)
                    .environmentObject(model)
                    .environmentObject(downloads)
            }
            .confirmationDialog(L10n.text("Rimuovere tutti i download di questa serie?"), isPresented: $confirmRemoveSeries, titleVisibility: .visible) {
                Button(L10n.text("Rimuovi download della serie"), role: .destructive) {
                    Task {
                        do { try await downloads.removeSeries(series.id) }
                        catch { self.error = error.localizedDescription }
                    }
                }.accessibilityIdentifier("confirm-remove-series-downloads")
            } message: { Text(L10n.text("La libreria e i segnalibri sul server restano invariati.")) }
            .confirmationDialog(L10n.text("Rimuovere questa copia dal dispositivo?"), isPresented: Binding(
                get: { removeBookID != nil }, set: { if !$0 { removeBookID = nil } }), titleVisibility: .visible) {
                    if let id = removeBookID {
                        Button(L10n.text("Rimuovi download"), role: .destructive) {
                            Task { await downloads.remove(id) }; removeBookID = nil
                        }
                    }
                } message: { Text(L10n.text("La libreria e i segnalibri sul server restano invariati.")) }
    }
    private var infoSection: some View {
        let status = series.publicationStatus
        let language = LibraryLanguage.code(of: series)
        let overview = SeriesOverview(books: books) { model.position($0) > 0 }
        return Section(L10n.text("Informazioni")) {
            LabeledContent(L10n.text("Pubblicazione")) {
                // An HStack, not a Label: a Label as LabeledContent value makes the row grow to a huge height.
                HStack(spacing: 6) {
                    Image(systemName: status.systemImage)
                    Text(status.seriesLabel)
                }
                .foregroundStyle(status.color)
                .accessibilityElement(children: .combine)
            }.accessibilityIdentifier("series-publication-status")
            if let missing = series.missingDescription {
                LabeledContent(L10n.text("Mancanti in Tankarr"), value: missing)
                    .accessibilityIdentifier("series-missing-count")
            }
            if let indexing = series.missingIndexingDescription {
                LabeledContent(L10n.text("Senza indice dei capitoli"), value: indexing)
                    .accessibilityIdentifier("series-missing-indexing")
            }
            if series.waitsForCompletion {
                LabeledContent(L10n.text("Download in Tankarr"), value: L10n.text("A serie conclusa"))
                    .accessibilityIdentifier("series-awaiting-completion")
            }
            if series.seriesCategory != .unknown {
                LabeledContent(L10n.text("Categoria"), value: series.seriesCategory.title)
                    .accessibilityIdentifier("series-category")
            }
            if !language.isEmpty {
                LabeledContent(L10n.text("Lingua"), value: LibraryLanguage.name(of: language))
            }
            if books.isEmpty {
                LabeledContent(L10n.text("Libri"), value: "\(series.booksCount)")
            } else {
                if overview.volumeCount > 0 {
                    if let range = overview.volumeRange, range.lowerBound != range.upperBound {
                        LabeledContent(L10n.text("Volumi"),
                                       value: L10n.format("%d (%d–%d)", overview.volumeCount, range.lowerBound, range.upperBound))
                    } else {
                        LabeledContent(L10n.text("Volumi"), value: "\(overview.volumeCount)")
                    }
                }
                if overview.chapterCount > 0 {
                    LabeledContent(L10n.text("Capitoli"), value: "\(overview.chapterCount)")
                }
                if !overview.missingVolumes.isEmpty {
                    LabeledContent(L10n.text("Volumi mancanti")) {
                        Text(SeriesOverview.compactRanges(overview.missingVolumes)).foregroundStyle(.orange)
                    }.accessibilityIdentifier("series-missing-volumes")
                }
                if overview.startedCount > 0 {
                    LabeledContent(L10n.text("Iniziati"), value: L10n.format("%d di %d libri", overview.startedCount, books.count))
                }
            }
        }
    }

    @ViewBuilder private var localEditionSection: some View {
        if let edition = series.localEdition {
            Section(edition.heading) {
                Text(edition.title).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("series-local-title")
                if let publisher = edition.publisher, !publisher.isEmpty {
                    LabeledContent(L10n.text("Editore"), value: publisher)
                }
                if let volumes = edition.volumes, volumes > 0 {
                    LabeledContent(L10n.text("Volumi"), value: "\(volumes)")
                }
                if let status = edition.statusLabel {
                    LabeledContent(L10n.text("Stato"), value: status)
                }
                if let link = edition.link {
                    Link(L10n.text("Apri la scheda dell’edizione"), destination: link)
                }
            }
        }
    }

    private var catalogueSection: some View {
        let links = (loadedCatalogueLinks ?? series.catalogueLinks ?? []).filter { $0.destination != nil }
        return Group {
            if !links.isEmpty {
                Section(L10n.text("Cataloghi collegati")) {
                    ForEach(links) { link in
                        if let url = link.destination {
                            let (symbol, color) = catalogueIcon(link.source)
                            Link(destination: url) {
                                HStack(spacing: 12) {
                                    Image(systemName: symbol)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(color)
                                        .frame(width: 34, height: 34)
                                        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                                        .accessibilityHidden(true)
                                    Text(link.label).foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }
            }
        }
    }
    private func catalogueIcon(_ source: String) -> (String, Color) {
        switch source {
        case "mangabaka": ("books.vertical.fill", .orange)
        case "myanimelist": ("list.bullet.rectangle.fill", .blue)
        case "anilist": ("star.fill", .cyan)
        case "mangaupdates": ("arrow.triangle.2.circlepath", .green)
        case "kitsu": ("flame.fill", .pink)
        case "animeplanet": ("globe.europe.africa.fill", .purple)
        case "anime_news_network": ("newspaper.fill", .teal)
        default: ("book.fill", .accentColor)
        }
    }
    private func loadCatalogueLinks(reload: Bool = false) async {
        guard !model.offlineMode, !model.isDemo, let api = model.api,
              let id = try? Endpoint.identifier(series.id),
              let result: CatalogueLinksResponse = try? await api.get("/v1/series/\(id)/catalogues", reload: reload),
              !Task.isCancelled, model.api === api, !model.offlineMode else { return }
        loadedCatalogueLinks = result.items
    }
    private func enqueue(_ selection: [LibraryBook]) {
        downloads.enqueue(series: series, books: selection, api: model.api, demo: model.isDemo)
    }
    private func load() async {
        guard model.canBrowse else { return }; loading = true; error = nil
        defer { loading = false }
        if let saved = await model.savedBooks(for: series.id), !Task.isCancelled {
            books = saved; loading = false
        }
        do {
            let fresh = try await model.books(for: series.id)
            try Task.checkCancellation()
            books = fresh
        }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

struct ConnectionView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var profile = ServerProfile()
    @State private var password = ""
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDocument: ReaderConfigurationDocument?
    @State private var importedConfiguration: ImportedReaderConfiguration?
    @State private var importError: String?
    @State private var confirmDisconnect = false
    @AppStorage(SeriesBookOrder.storageKey) private var orderSetting = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L10n.text("Lingua dell’app"), selection: Binding(
                        get: { model.appLanguage }, set: { model.setLanguage($0) })) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.label).tag(language).accessibilityIdentifier("app-language-\(language.rawValue)")
                        }
                    }.pickerStyle(.menu).accessibilityIdentifier("app-language")
                } header: { Text(L10n.text("Lingua dell’app")) } footer: {
                    Text(L10n.text("La lingua dell’interfaccia è salvata su questo dispositivo. Sistema segue la lingua preferita dell’iPhone o iPad fra italiano e inglese; le altre lingue usano l’inglese. Non cambia la lingua dei libri."))
                }
                Section {
                    ForEach(SeriesBookOrder.configurableStates) { status in
                        Picker(status.seriesLabel, selection: Binding(
                            get: { SeriesBookOrder.order(for: status, setting: orderSetting) },
                            set: { orderSetting = SeriesBookOrder.setting(orderSetting, status: status, order: $0) })) {
                            ForEach(SeriesBookOrder.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.menu).accessibilityIdentifier("series-order-\(status.rawValue)")
                    }
                } header: { Text(L10n.text("Ordine di volumi e capitoli")) } footer: {
                    Text(L10n.text("Per stato della serie. Di serie le concluse vanno dal primo all’ultimo, le altre dall’ultimo uscito al primo."))
                }
                if model.canAutoFollow && !model.offlineMode {
                    Section {
                        Toggle(L10n.text("Segui in automatico"), isOn: Binding(
                            get: { model.autoFollowEnabled },
                            set: { value in Task { await model.setAutoFollow(value) } })).accessibilityIdentifier("auto-follow")
                        if let notice = model.autoFollowNotice {
                            Text(notice).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("auto-follow-notice")
                        }
                    } header: { Text(L10n.text("Serie seguite")) } footer: {
                        Text(L10n.text("Con le notifiche attive segue solo le serie in corso o in pausa e smette di seguirle in automatico quando cambiano stato."))
                    }
                }
                Section {
                    Button(L10n.text("Esplora la libreria dimostrativa")) { Task { await model.startDemo(); dismiss() } }.disabled(model.busy)
                } footer: { Text(L10n.text("Tre racconti originali per provare ricerca, lettura e zoom. Funziona senza account e senza connessione.")) }
                Section {
                    NavigationLink {
                        ReaderStorageView()
                    } label: {
                        Label(L10n.text("Spazio sul dispositivo"), systemImage: "internaldrive")
                    }.accessibilityIdentifier("reader-device-storage")
                }
                Section(L10n.text("Server")) {
                    TextField(L10n.text("Indirizzo locale (opzionale)"), text: $profile.localAddress).keyboardType(.URL)
                    TextField(L10n.text("Indirizzo HTTPS"), text: $profile.remoteAddress).keyboardType(.URL)
                    Picker(L10n.text("Connessione"), selection: $profile.mode) { ForEach(ConnectionMode.allCases) { Text($0.label).tag($0) } }
                }.textInputAutocapitalization(.never).autocorrectionDisabled()
                Section(L10n.text("Account lettore")) {
                    TextField(L10n.text("Utente"), text: $profile.username).textContentType(.username)
                    SecureField(L10n.text("Password"), text: $password).textContentType(.password)
                }.textInputAutocapitalization(.never).autocorrectionDisabled()
                Section {
                    Button {
                        Task {
                            let imported = importedConfiguration
                            if await model.connect(profile, password: password), let imported {
                                await model.applyConfiguration(imported)
                                importedConfiguration = nil
                            }
                        }
                    } label: {
                        HStack { Text(L10n.text("Connetti")); Spacer(); if model.busy { ProgressView() } }
                    }.disabled(model.busy)
                    if model.canBrowse {
                        Button {
                            Task { await model.refreshFromControls() }
                        } label: {
                            HStack {
                                Label(L10n.text("Aggiorna Tankarr"), systemImage: "arrow.clockwise")
                                Spacer(); if model.refreshing { ProgressView() }
                            }
                        }.disabled(model.isLibrarySyncing)
                            .accessibilityIdentifier("refresh-tankarr")
                        if let notice = model.refreshNotice {
                            Text(notice).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("refresh-result")
                        }
                    }
                    Button(L10n.text("Importa configurazione…")) { importing = true }.disabled(model.busy)
                    Button(L10n.text("Esporta configurazione…")) {
                        do {
                            var configuration = model.configuration()
                            if profile != model.profile {
                                configuration.readingOptions = [:]; configuration.followedSeries = []
                            }
                            configuration.profile = profile
                            exportDocument = ReaderConfigurationDocument(data: try configuration.encoded())
                            importError = nil; exporting = true
                        } catch { importError = L10n.format("Configurazione non valida: %@", error.localizedDescription) }
                    }.disabled(model.busy).accessibilityIdentifier("export-configuration")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.text("La password resta nel Portachiavi. L’ultima pagina letta è ricordata su questo dispositivo; i segnalibri salvati dal lettore sono condivisi con Tankarr. In Automatico provo prima l’indirizzo locale e poi HTTPS; aggiorna la libreria per cambiare rete."))
                        Text(L10n.text("L’esportazione contiene indirizzi, utente, lingua, opzioni di lettura e serie seguite. Non contiene password, download o token push. Dopo l’importazione tocca Connetti: le serie seguite vengono aggiunte solo allo stesso account e server; il consenso alle notifiche va dato su ogni dispositivo."))
                    }
                }
                if let error = importError ?? model.error { Section { Text(error).foregroundStyle(.red) } }
                Section(L10n.text("Modalità offline")) {
                    Text(L10n.text("Il pulsante con il Wi-Fi barrato mostra solo i download. Se manca la rete, l’app passa automaticamente alle copie scaricate e riprova al ritorno della rete o alla riapertura. Se attivi Offline tu, resta attivo finché tocchi Torna online."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section { NavigationLink(L10n.text("Privacy e assistenza")) { PrivacyView() } }
                if model.canBrowse {
                    Section {
                        Button(L10n.text("Disconnetti"), role: .destructive) { confirmDisconnect = true }.disabled(model.busy)
                    }
                }
            }.navigationTitle(L10n.text("Connessione")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Chiudi")) { dismiss() } } }
                .onAppear { profile = model.profile; password = PasswordStore.read() ?? "" }
                .confirmationDialog(L10n.text("Disconnettere ed eliminare i download di questo account?"), isPresented: $confirmDisconnect, titleVisibility: .visible) {
                    Button(L10n.text("Disconnetti"), role: .destructive) {
                        Task { await model.disconnect(); password = ""; profile = model.profile }
                    }
                } message: {
                    Text(L10n.text(model.pendingBookmarkSeries.isEmpty ? "La libreria e i segnalibri sul server restano invariati." :
                        "Le modifiche ai segnalibri non ancora sincronizzate saranno eliminate dal dispositivo. I segnalibri sul server restano invariati."))
                }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                    do {
                        let url = try result.get(); let granted = url.startAccessingSecurityScopedResource()
                        defer { if granted { url.stopAccessingSecurityScopedResource() } }
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size <= ReaderConfiguration.maximumBytes else { throw ReaderError.invalidAccount }
                        let imported = try ImportedReaderConfiguration(data: Data(contentsOf: url, options: [.mappedIfSafe]))
                        let value = imported.configuration
                        password = imported.password ?? (value.canReusePassword(from: model.profile) ? PasswordStore.read() ?? "" : "")
                        profile = value.profile; importedConfiguration = imported; importError = nil
                    } catch { importError = L10n.format("Configurazione non valida: %@", error.localizedDescription) }
                }
                .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .json,
                              defaultFilename: "Tankarr Reader") { result in
                    if case .failure(let error) = result {
                        importError = L10n.format("Configurazione non valida: %@", error.localizedDescription)
                    }
                }
        }
    }
}

private struct ReaderConfigurationDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw ReaderError.invalidAccount }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension SeriesAvailability {
    var systemImage: String { self == .awaiting ? "hourglass" : "puzzlepiece" }
    var color: Color { self == .awaiting ? .purple : .pink }
}

extension SeriesStatusFilter {
    var color: Color {
        switch self {
        case .ongoing: return .green
        case .completed: return .blue
        case .hiatus: return .orange
        case .cancelled: return .red
        case .all, .unknown: return .secondary
        }
    }
}
