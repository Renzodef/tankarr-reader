import SwiftUI
import UIKit

struct ReaderView: View {
    let bookID: String
    var openingPage: Int? = nil
    var onShowSeries: ((String) -> Void)? = nil
    @State private var destination: (book: ReaderBook, page: Int)?

    var body: some View {
        ReaderChapterView(bookID: destination?.book.id ?? bookID,
            openingPage: destination?.page ?? openingPage, prefetchedBook: destination?.book,
            onShowSeries: onShowSeries,
            onOpenChapter: { book, page in destination = (book, page) })
            // Each chapter gets its own tasks, page image, options and progress.
            // Old page completions cannot overwrite the new chapter's state.
            .id(destination?.book.id ?? bookID)
    }
}

private struct ReaderChapterView: View {
    let bookID: String
    let openingPage: Int?
    let prefetchedBook: ReaderBook?
    var onShowSeries: ((String) -> Void)?
    let onOpenChapter: (ReaderBook, Int) -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var book: ReaderBook?
    @State private var page = 0
    @State private var image: UIImage?
    @State private var error: String?
    @State private var loading = true
    @State private var loadedPage: Int?
    @State private var retry = 0
    @State private var options = ReadingOptions()
    @State private var showOptions = false
    @State private var showChapters = false
    @State private var continuousRequestPage = 0
    @State private var continuousRequestID = 0
    @State private var chapterLoading = false
    @State private var boundaryMessage: String?
    @State private var chapterTask: Task<Void, Never>?
    @StateObject private var zoom = ReaderZoom()
    private var axis: ReaderAxis { book.map { options.resolvedAxis(for: $0) } ?? .horizontal }
    private var rtl: Bool { axis == .horizontal && (book.map { options.resolvedRTL(for: $0) } ?? false) }
    private var continuous: Bool { book.map { options.resolvedContinuous(for: $0) } ?? false }

    var body: some View {
        // Native navigation reserves space for iPad window controls.
        NavigationStack {
            readerContent
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { readerToolbar }
                .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }.preferredColorScheme(.dark)
            .task(id: "metadata-\(retry)") { if book == nil { await loadBook() } }
            .task(id: "\(book?.id ?? "")-\(book?.contentRevision ?? "")-\(page)-\(retry)-\(continuous)") { if book != nil && !continuous { await loadPage() } }
            .task(id: "prefetch-\(page)-\(loadedPage ?? -1)-\(continuous)-\(scenePhase)-\(model.imageSession)") {
                guard let book, !continuous, loadedPage == page, scenePhase == .active else { return }
                await model.prepareNextPage(bookID, after: page, pageCount: book.pageCount)
            }
            .onChange(of: options) { _, value in
                if let book { model.saveReadingOptions(value, book: book) }
            }
            .onChange(of: continuous) { _, _ in
                image = nil; loadedPage = nil; error = nil; loading = true
                continuousRequestPage = page; continuousRequestID += 1
            }
            .sheet(isPresented: $showOptions) { readingOptionsSheet }
            .sheet(isPresented: $showChapters) { chapterListSheet }
            .onDisappear { chapterTask?.cancel() }
            .alert(L10n.text("Navigazione capitoli"), isPresented: Binding(
                get: { boundaryMessage != nil }, set: { if !$0 { boundaryMessage = nil } })) {
                    Button(L10n.text("OK")) { boundaryMessage = nil }
                } message: { Text(boundaryMessage ?? "") }
    }
    private var readerContent: some View {
        VStack(spacing: 0) {
            // A principal toolbar title can disappear in narrow iPad windows
            // when the system window controls and reader actions need the row.
            VStack(spacing: 2) {
                Text(book?.seriesTitle ?? "Tankarr").font(.caption).singleLine()
                Text(book?.title ?? L10n.text("Caricamento…")).font(.caption2).singleLine()
                    .accessibilityIdentifier("reader-book-title")
            }.frame(maxWidth: .infinity).padding(.horizontal).padding(.vertical, 6)
                .background(.ultraThinMaterial)
            ZStack {
                Color.black
                if continuous, let book {
                    ContinuousReaderView(bookID: bookID, pageCount: book.pageCount,
                        axis: axis, rightToLeft: rtl,
                        requestedPage: continuousRequestPage, requestID: continuousRequestID,
                        zoom: zoom,
                        loadImage: { index in try await model.page(bookID, at: index) },
                        onVisiblePage: visiblePageChanged,
                        onBoundary: { forward in step(forward ? 1 : -1, fromBoundary: true) })
                    .id(book.contentRevision)
                } else if let image {
                    ZoomPage(image: image, identity: "\(bookID):\(loadedPage ?? 0)", axis: axis,
                             rightToLeft: rtl, zoom: zoom, onStep: { step($0) })
                }
                if zoom.isZoomed && error == nil {
                    ReaderZoomBadge(zoom: zoom).frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.opacity)
                }
                zoomKeyboardShortcuts
                if loading && !continuous { ProgressView().tint(.white).padding(20).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12)) }
                if chapterLoading { ProgressView(L10n.text("Apro il capitolo…")).tint(.white).foregroundStyle(.white).padding(20).background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12)) }
                if let error {
                    VStack(spacing: 16) {
                        Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                        Text(error).multilineTextAlignment(.center)
                        Button(L10n.text("Riprova")) { retry += 1 }.buttonStyle(.borderedProminent)
                    }.foregroundStyle(.white).padding(28).background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 16)).padding()
                }
            }
            if let book {
                VStack(spacing: 8) {
                    if let error = model.bookmarkError {
                        Text(error).font(.caption).foregroundStyle(.orange)
                        Button(L10n.text("Aggiorna segnalibri")) { Task { await model.refreshBookmarks() } }
                            .font(.caption).disabled(model.bookmarkBusy || model.bookmarksLoading)
                    }
                    if model.bookmarkBusy { ProgressView(L10n.text("Salvo il segnalibro…")).font(.caption) }
                    else if let bookmark = model.bookmark(for: book) {
                        Text(L10n.format("Segnalibro a pagina %d", bookmark.pageIndex + 1)).font(.caption).foregroundStyle(.secondary).singleLine()
                    }
                    if let series = book.seriesId, model.pendingBookmarkSeries.contains(series) {
                        Label(L10n.text("Modifica salvata sul dispositivo, in attesa di sincronizzazione"),
                              systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption).foregroundStyle(.secondary).singleLine()
                            .accessibilityIdentifier("bookmark-sync-pending")
                    }
                    if !book.sections.isEmpty {
                        Button {
                            showChapters = true
                        } label: {
                            Label(book.chapter(at: page).map { "Cap. \($0.number)" } ?? L10n.text("Capitoli"),
                                  systemImage: "list.bullet")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 32)
                        }
                        .accessibilityLabel(L10n.text("Capitoli"))
                        .accessibilityIdentifier("reader-chapter-menu")
                        .disabled(chapterLoading)
                    }
                    // Keep the thumb clear of the iPad window resize corner.
                    if book.pageCount > 1 {
                        Slider(value: Binding(get: { Double(page) }, set: { navigate(to: Int($0)) }), in: 0...Double(book.pageCount - 1), step: 1)
                            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                            .disabled(chapterLoading)
                            .accessibilityIdentifier("reader-page-slider")
                            .accessibilityLabel(L10n.text("Pagina")).accessibilityValue(L10n.format("%d di %d", page + 1, book.pageCount))
                            // The system slider only moves when its thumb is dragged;
                            // with a mouse a click on the track must jump there.
                            .overlay(GeometryReader { proxy in
                                Color.clear.contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                        guard !chapterLoading else { return }
                                        let inset: CGFloat = 14
                                        let width = max(proxy.size.width - 2 * inset, 1)
                                        var fraction = min(max((value.location.x - inset) / width, 0), 1)
                                        if rtl { fraction = 1 - fraction }
                                        let target = Int((fraction * Double(book.pageCount - 1)).rounded())
                                        if target != page { navigate(to: target) }
                                    })
                            }.accessibilityHidden(true))
                    }
                    HStack {
                        Button { step(rtl ? 1 : -1) } label: { Image(systemName: axis == .vertical ? "chevron.up" : "chevron.left").frame(width: 44, height: 44) }
                            .disabled(chapterLoading || loading).accessibilityLabel(L10n.text(rtl ? "Pagina successiva" : "Pagina precedente"))
                        Spacer()
                        Image(systemName: axis == .vertical ? "arrow.down" : (rtl ? "arrow.left" : "arrow.right")).font(.caption)
                            .accessibilityLabel(L10n.text(axis == .vertical ? "Lettura dall’alto in basso" : (rtl ? "Lettura da destra a sinistra" : "Lettura da sinistra a destra")))
                        Text("\(page + 1) / \(book.pageCount)").monospacedDigit().font(.callout)
                            .accessibilityIdentifier("reader-page-counter")
                        Spacer()
                        Button { step(rtl ? -1 : 1) } label: { Image(systemName: axis == .vertical ? "chevron.down" : "chevron.right").frame(width: 44, height: 44) }
                            .disabled(chapterLoading || loading).accessibilityLabel(L10n.text(rtl ? "Pagina precedente" : "Pagina successiva"))
                    }
                }.padding(.horizontal, 24).padding(.vertical, 8).background(.ultraThinMaterial)
            }
        }.background(.black)
    }
    @ToolbarContentBuilder private var readerToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel(L10n.text("Chiudi libro"))
            if let seriesID = book?.seriesId {
                Button {
                    if let onShowSeries { onShowSeries(seriesID) }
                    else { dismiss() }
                } label: { Image(systemName: "books.vertical") }
                    .accessibilityLabel(L10n.text("Torna alla serie"))
                    .accessibilityIdentifier("reader-show-series")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let book, model.canUseBookmarks, book.seriesId != nil {
                Menu {
                    Button(L10n.text(model.bookmark(for: book) == nil ? "Salva segnalibro" : "Sposta segnalibro a questa pagina")) {
                        guard let displayed = loadedPage else { return }
                        Task { await model.saveBookmark(book, page: displayed) }
                    }
                    if let bookmark = model.bookmark(for: book) {
                        Button(L10n.text("Rimuovi segnalibro"), role: .destructive) { Task { await model.removeBookmark(bookmark) } }
                    }
                } label: {
                    Image(systemName: model.bookmark(for: book) == nil ? "bookmark" : "bookmark.fill")
                }.accessibilityLabel(L10n.text("Segnalibro"))
                    .accessibilityIdentifier("reader-bookmark-menu")
                    .accessibilityHint(L10n.text("Salva o sposta il segnalibro alla pagina aperta."))
                    .disabled(loadedPage == nil || loading || model.bookmarkBusy || model.bookmarksLoading)
            }
            Menu {
                Button { zoom.zoomIn() } label: { Label(L10n.text("Ingrandisci"), systemImage: "plus.magnifyingglass") }
                    .disabled(!zoom.canZoomIn)
                Button { zoom.zoomOut() } label: { Label(L10n.text("Riduci"), systemImage: "minus.magnifyingglass") }
                    .disabled(!zoom.isZoomed)
                Button { zoom.reset() } label: { Label(L10n.text("Adatta alla pagina"), systemImage: "arrow.down.right.and.arrow.up.left") }
                    .disabled(!zoom.isZoomed)
                Divider()
                Text(L10n.text("Doppio clic o ⌘ + rotella sul punto da ingrandire"))
            } label: {
                Image(systemName: zoom.isZoomed ? "plus.magnifyingglass" : "magnifyingglass")
            }.accessibilityLabel(L10n.text("Zoom"))
                .accessibilityValue("\(zoom.percentage)%")
                .accessibilityIdentifier("reader-zoom-menu")
                .disabled(book == nil)
            Button { showOptions = true } label: { Image(systemName: "slider.horizontal.3") }
                .accessibilityLabel(L10n.text("Opzioni di lettura")).disabled(book == nil)
        }
    }
    // A system menu opens upwards in reverse order and does not scroll to its end in a long book.
    private var chapterListSheet: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                let current = book?.chapter(at: page)
                List(book?.sections ?? [], id: \.pageIndex) { marker in
                    Button {
                        showChapters = false
                        navigate(to: marker.pageIndex)
                    } label: {
                        HStack {
                            Text("Cap. \(marker.number)").fontWeight(marker == current ? .semibold : .regular)
                            Spacer()
                            Text("\(L10n.text("Pagina")) \(marker.pageIndex + 1)").monospacedDigit().foregroundStyle(.secondary)
                            Image(systemName: "checkmark").opacity(marker == current ? 1 : 0).accessibilityHidden(true)
                        }.contentShape(Rectangle())
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(marker == current ? .isSelected : [])
                    .accessibilityIdentifier("reader-chapter-\(marker.pageIndex)")
                }
                .accessibilityIdentifier("reader-chapter-list")
                .onAppear { if let current { proxy.scrollTo(current.pageIndex, anchor: .center) } }
            }
            .navigationTitle(L10n.text("Capitoli"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("Fine")) { showChapters = false } } }
        }
    }
    private var readingOptionsSheet: some View {
        NavigationStack {
            Form {
                Section(L10n.text("Visualizzazione")) {
                    ForEach(ReaderLayout.allCases) { layout in
                        Button { options.layout = layout } label: {
                            optionRow(layout.label, selected: options.layout == layout)
                        }.accessibilityIdentifier("reader-layout-\(layout.rawValue)")
                            .accessibilityValue(options.layout == layout ? L10n.text("Selezionato") : "")
                    }
                }
                Section(L10n.text("Asse di lettura")) {
                    ForEach(ReaderAxis.allCases) { value in
                        Button { options.axis = value } label: {
                            optionRow(value.label, selected: options.axis == value)
                        }.accessibilityIdentifier("reader-axis-\(value.rawValue)")
                            .accessibilityValue(options.axis == value ? L10n.text("Selezionato") : "")
                    }
                }
                Section {
                    ForEach(ReaderDirection.allCases) { direction in
                        Button { options.direction = direction } label: {
                            optionRow(direction.label, selected: options.direction == direction)
                        }.accessibilityIdentifier("reader-direction-\(direction.rawValue)")
                            .accessibilityValue(options.direction == direction ? L10n.text("Selezionato") : "")
                            .disabled(axis == .vertical)
                    }
                } header: { Text(L10n.text("Verso orizzontale"))
                } footer: {
                    if axis == .vertical { Text(L10n.text("In verticale si legge dall’alto in basso. Il verso sinistra/destra si applica solo all’asse orizzontale.")) }
                }
                Section(L10n.text("Zoom")) {
                    Text(L10n.text("Pizzica, fai doppio tocco o doppio clic sul fumetto da leggere. Sul Mac: ⌘ + rotella o trackpad ingrandisce sotto il puntatore, ⌘+ e ⌘− cambiano livello, ⌘0 adatta la pagina. Da ingrandito le frecce scorrono la pagina e, al bordo, passano alla pagina successiva."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Text(L10n.text("L’asse automatico è verticale nel continuo e orizzontale a pagine. Modalità e verso automatici seguono il volume. Le scelte restano salvate su questo dispositivo per volume, senza modificare i segnalibri."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("reader-options")
                .navigationTitle(L10n.text("Lettura")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("Fine")) { showOptions = false } } }
        }.preferredColorScheme(.dark)
    }
    /// Invisible buttons host the keyboard shortcuts so the visible chevrons keep turning pages
    /// on click, while arrow keys first move a magnified page.
    @ViewBuilder private var zoomKeyboardShortcuts: some View {
        ZStack {
            Button("") { zoom.zoomIn() }.keyboardShortcut("+", modifiers: .command)
            Button("") { zoom.zoomIn() }.keyboardShortcut("=", modifiers: .command)
            Button("") { zoom.zoomOut() }.keyboardShortcut("-", modifiers: .command)
            Button("") { zoom.reset() }.keyboardShortcut("0", modifiers: .command)
            if book != nil && (!continuous || zoom.isZoomed) {
                Button("") { arrow(.left) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { arrow(.right) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { arrow(.up) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("") { arrow(.down) }.keyboardShortcut(.downArrow, modifiers: [])
            }
        }.frame(width: 0, height: 0).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
    private func arrow(_ direction: ReaderPanDirection) {
        if zoom.isZoomed {
            if zoom.pan(direction) { return }
            // The continuous strip scrolls on; only a single page turns at its edge.
            if continuous { return }
        }
        guard !continuous else { return }
        switch (axis, direction) {
        case (.vertical, .up): step(-1)
        case (.vertical, .down): step(1)
        case (.horizontal, .left): step(rtl ? 1 : -1)
        case (.horizontal, .right): step(rtl ? -1 : 1)
        default: break
        }
    }
    private func optionRow(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func step(_ delta: Int, fromBoundary: Bool = false) {
        guard let book, !chapterLoading, !loading else { return }
        let forward = delta > 0
        let currentPage = fromBoundary ? (forward ? book.pageCount - 1 : 0) : page
        switch ReaderNavigation.step(book: book, page: currentPage, forward: forward,
            offline: model.offlineMode, downloaded: Set(model.downloads.items.filter(\.complete).map(\.id))) {
        case .page(let index): navigate(to: index)
        case .unavailable(let boundary): boundaryMessage = boundary.message
        case .chapter(let id, let last):
            chapterLoading = true
            chapterTask = Task { @MainActor in
                defer { chapterLoading = false }
                do {
                    let next = try await model.book(id)
                    guard next.id == id, next.pageCount > 0,
                          book.seriesId == nil || next.seriesId == book.seriesId else { throw ReaderError.unavailable(422) }
                    guard ReaderNavigation.allowsTransition(from: book, to: next, forward: forward,
                        current: model.downloads.items.first(where: { $0.id == book.id })?.listing,
                        candidate: model.downloads.items.first(where: { $0.id == next.id })?.listing) else {
                        boundaryMessage = (forward ? ReaderBoundary.end : .beginning).message
                        return
                    }
                    try Task.checkCancellation()
                    onOpenChapter(next, last ? next.pageCount - 1 : 0)
                } catch {
                    if !Task.isCancelled {
                        boundaryMessage = model.offlineMode ?
                            (forward ? ReaderBoundary.nextNotDownloaded : .previousNotDownloaded).message : error.localizedDescription
                    }
                }
            }
        }
    }
    private func navigate(to target: Int) {
        guard let book else { return }
        let target = min(max(0, target), book.pageCount - 1)
        guard target != page else { return }
        page = target
        if continuous {
            loadedPage = nil; loading = true
            continuousRequestPage = target; continuousRequestID += 1
        }
    }
    private func visiblePageChanged(_ index: Int, _ ready: Bool) {
        guard continuous, let book, (0..<book.pageCount).contains(index) else { return }
        page = index; loadedPage = ready ? index : nil; loading = !ready
        if ready { model.savePosition(index, book: bookID) }
    }
    private func loadBook() async {
        guard model.canBrowse else { return }; loading = true; error = nil
        do {
            let result: ReaderBook
            if let prefetchedBook { result = prefetchedBook }
            else { result = try await model.book(bookID) }
            guard result.pageCount > 0 else { throw ReaderError.unavailable(422) }
            try Task.checkCancellation()
            options = model.readingOptions(result)
            page = model.resumePosition(result, openingPage: openingPage)
            continuousRequestPage = page; book = result
            if model.downloads.item(bookID)?.complete != true, model.api != nil {
                if let fresh = try? await model.refreshBook(bookID), !Task.isCancelled {
                    if fresh.contentRevision != result.contentRevision || fresh.pageCount != result.pageCount {
                        page = min(page, fresh.pageCount - 1)
                        continuousRequestPage = page
                    }
                    book = fresh
                }
                await model.refreshBookmarks()
            }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription; loading = false } }
    }
    private func loadPage() async {
        guard model.canBrowse else { return }; loading = true; error = nil
        let requested = page
        do {
            // Debounce a moving slider; the model bounds the nearby-page cache.
            try await Task.sleep(for: .milliseconds(40))
            let decoded = try await model.page(bookID, at: requested)
            try Task.checkCancellation()
            image = decoded; loadedPage = requested; model.savePosition(requested, book: bookID); loading = false
        } catch { if !Task.isCancelled { self.error = error.localizedDescription; loading = false } }
    }
}

// UIScrollView gives native pinch/pan/double-tap zoom without retaining a whole book.
struct ZoomPage: UIViewRepresentable {
    let image: UIImage
    let identity: String
    let axis: ReaderAxis
    let rightToLeft: Bool
    let zoom: ReaderZoom
    let onStep: (Int) -> Void
    func makeUIView(context: Context) -> PageScrollView { PageScrollView() }
    func updateUIView(_ view: PageScrollView, context: Context) {
        view.zoomBridge = zoom
        zoom.attach(view)
        view.display(image, identity: identity, axis: axis, rightToLeft: rightToLeft, onStep: onStep)
    }
}

final class PageScrollView: UIScrollView, UIScrollViewDelegate, ReaderZoomTarget {
    weak var zoomBridge: ReaderZoom?
    private let pageView = UIImageView()
    private var identity = ""
    private var axis: ReaderAxis = .horizontal
    private var rightToLeft = false
    private var onStep: ((Int) -> Void)?
    private var previousBounds = CGSize.zero
    init() {
        super.init(frame: .zero)
        backgroundColor = .black; delegate = self; maximumZoomScale = 5
        showsHorizontalScrollIndicator = false; showsVerticalScrollIndicator = false
        pageView.contentMode = .scaleAspectFit; addSubview(pageView)
        pageView.isAccessibilityElement = true
        pageView.accessibilityIdentifier = "reader-page"
        pageView.accessibilityLabel = L10n.text("Pagina del libro")
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomTapped(_:)))
        doubleTap.numberOfTapsRequired = 2; addGestureRecognizer(doubleTap)
        for direction: UISwipeGestureRecognizer.Direction in [.up, .down, .left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(pageSwiped(_:)))
            swipe.direction = direction
            addGestureRecognizer(swipe)
            panGestureRecognizer.require(toFail: swipe)
        }
        addGestureRecognizer(ScrollWheelZoomRecognizer { [weak self] delta, point in
            guard let self else { return }
            let scale = ReaderZoomSteps.scrolled(Double(self.zoomScale), by: Double(delta), maximum: Double(self.maximumZoomScale))
            self.setReaderZoom(CGFloat(scale), around: point, animated: false)
        })
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func display(_ image: UIImage, identity: String, axis: ReaderAxis, rightToLeft: Bool, onStep: @escaping (Int) -> Void) {
        self.axis = axis; self.rightToLeft = rightToLeft; self.onStep = onStep
        pageView.accessibilityLabel = L10n.text("Pagina del libro")
        guard self.identity != identity else { return }
        self.identity = identity; pageView.image = image
        previousBounds = .zero; setNeedsLayout()
        // Every new page starts fitted; the badge must not show the old level.
        if zoomScale != 1 { zoomScale = 1 }
        zoomBridge?.report(1, from: self)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != previousBounds, bounds.width > 0, bounds.height > 0, let image = pageView.image {
            previousBounds = bounds.size
            zoomScale = 1
            let factor = min(bounds.width / image.size.width, bounds.height / image.size.height)
            pageView.frame = CGRect(origin: .zero, size: CGSize(width: image.size.width * factor, height: image.size.height * factor))
            contentSize = pageView.frame.size; contentOffset = .zero
        }
        centerPage()
    }
    private func centerPage() {
        pageView.center = CGPoint(x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2)
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { pageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerPage()
        zoomBridge?.report(zoomScale, from: self)
    }
    var readerZoomScale: CGFloat { zoomScale }
    var readerMaximumZoom: CGFloat { maximumZoomScale }
    func setReaderZoom(_ scale: CGFloat, around point: CGPoint?, animated: Bool) {
        guard pageView.image != nil, bounds.width > 0, bounds.height > 0 else { return }
        let target = min(max(scale, minimumZoomScale), maximumZoomScale)
        // Keep the content under the pointer (or the centre) where it is on screen.
        let anchor = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let inPage = convert(anchor, to: pageView)
        let size = CGSize(width: bounds.width / target, height: bounds.height / target)
        let fractionX = (anchor.x - bounds.minX) / bounds.width
        let fractionY = (anchor.y - bounds.minY) / bounds.height
        zoom(to: CGRect(x: inPage.x - size.width * fractionX, y: inPage.y - size.height * fractionY,
                        width: size.width, height: size.height), animated: animated)
        if !animated { zoomBridge?.report(zoomScale, from: self) }
    }
    func panReaderZoom(_ direction: ReaderPanDirection) -> Bool {
        var offset = contentOffset
        switch direction {
        case .up: offset.y -= bounds.height * 0.8
        case .down: offset.y += bounds.height * 0.8
        case .left: offset.x -= bounds.width * 0.8
        case .right: offset.x += bounds.width * 0.8
        }
        offset.x = min(max(0, offset.x), max(0, contentSize.width - bounds.width))
        offset.y = min(max(0, offset.y), max(0, contentSize.height - bounds.height))
        guard abs(offset.x - contentOffset.x) > 1 || abs(offset.y - contentOffset.y) > 1 else { return false }
        setContentOffset(offset, animated: true)
        return true
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // ⌘/⌥/⌃ + wheel belongs to the zoom recognizer, not to scrolling.
        if gestureRecognizer === panGestureRecognizer, ScrollWheelZoomRecognizer.wantsZoom(gestureRecognizer) { return false }
        if let swipe = gestureRecognizer as? UISwipeGestureRecognizer {
            guard zoomScale <= 1.05 else { return false }
            return axis == .vertical ? (swipe.direction == .up || swipe.direction == .down)
                                     : (swipe.direction == .left || swipe.direction == .right)
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    @objc private func pageSwiped(_ sender: UISwipeGestureRecognizer) {
        guard zoomScale <= 1.05 else { return }
        let forward = axis == .vertical ? sender.direction == .up
                                       : sender.direction == (rightToLeft ? .right : .left)
        onStep?(forward ? 1 : -1)
    }
    @objc private func zoomTapped(_ sender: UITapGestureRecognizer) {
        let target = ReaderZoomSteps.doubleTapTarget(from: Double(zoomScale), maximum: Double(maximumZoomScale))
        setReaderZoom(CGFloat(target), around: sender.location(in: self), animated: true)
    }
}
