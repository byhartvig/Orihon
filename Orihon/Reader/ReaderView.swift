import SwiftUI

struct ReaderView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var system
    @AppStorage("look") private var look = PageLook()

    let book: Book
    @State private var page: ReaderPage
    /// The page fills the screen while it is read. Otherwise it lies on a table as a card, with the controls or its other looks around it.
    private enum Mode { case reading, controls, look }
    @State private var mode = Mode.reading
    /// How far two fingers have pressed the page together, which also shows its other looks.
    @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.3))) private var pinch: CGFloat = 1
    @State private var showsContents = false
    /// The words on the page, for its other looks.
    @State private var words: [String] = []
    /// The place that isn't saved yet.
    @State private var unsaved: ReaderPage.Position?
    @State private var saving: Task<Void, Never>?
    /// Where the reader was before looking something up, and how many pages may be turned before that is forgotten.
    @State private var origin: ReaderPage.Position?
    @State private var turnsLeft = 0
    /// The end of the book only counts when it was read to, not when it was jumped to.
    @State private var hasJumped = false
    /// The underlined passage that is looked at. In an open book its note lies on the other page.
    private struct Opened: Identifiable { let line: Underline; let onLeft: Bool; var id: String { line.id } }
    @State private var opened: Opened?
    @State private var isOpenBook = false
    /// What is left of ten minutes of reading, from 1 to 0. The ribbon shows it, and nothing else does.
    @State private var left = 0.0
    private static let sitting = Testing.sitting ?? 600
    /// Follows the finger on the slider.
    @State private var sliding: Double?

    init(book: Book) {
        self.book = book
        _page = State(initialValue: ReaderPage(book: Library.file(of: book)))
    }

    var body: some View {
        GeometryReader { proxy in
            let space = Space(proxy), card = card(space)
            ZStack(alignment: .top) {
                Color.table
                sheet(space)
                    .frame(width: space.size.width, height: pageHeight(space), alignment: .top)
                    .clipShape(.rect(cornerRadius: card.scale < 1 ? Self.cardRadius / card.scale : 0, style: .continuous))
                    .cardShadow(card.scale < 1)
                    .scaleEffect(card.scale).offset(card.offset)
                    .opacity(mode == .look ? 0 : 1)
                    .simultaneousGesture(MagnifyGesture().updating($pinch) { value, pinch, _ in pinch = min(1, value.magnification) }.onEnded { if $0.magnification < 0.8 { showLooks() } }, isEnabled: mode == .reading && page.isOpen && !page.isFixed)
                if mode == .look {
                    let places = lookPlaces(space)
                    LookView(look: $look, system: system, text: words, foot: page.position.map(foot) ?? "", page: lookPage(space), margins: { margins(space, $0) }, places: places, done: hideLooks).transition(.opacity)
                } else if let fold = space.tableFold {
                    desk.frame(width: space.size.width, height: space.size.height - fold.maxY - space.safe.bottom).offset(y: fold.maxY)
                } else if mode == .controls {
                    controls(space).transition(.opacity)
                }
                if let strip = strip(space) { thread(strip) }
            }
            .frame(width: space.size.width, height: space.size.height, alignment: .top)
            .offset(x: -space.safe.leading, y: -space.safe.top)
            .onChange(of: pageFrame(space, look), initial: true) { _, frame in
                isOpenBook = frame.columns == 2
                page.open(at: library.place(in: book), bookmarks: library.bookmarks(in: book).map(\.id), lines: library.lines(in: book).map(\.id), frame: frame, look: look, scheme: system)
                page.setFrame(frame)
            }
        }
        // The keyboard is for the note. The page behind it stays as it is.
        .ignoresSafeArea(.keyboard)
        .overlay { if let opened, isOpenBook { otherPage(opened).transition(.opacity) } }
        .foregroundStyle(ink)
        .tint(ink)
        .environment(\.colorScheme, print.isDark ? .dark : .light)
        .statusBarHidden(mode == .reading)
        // The ribbon is pulled from the edge where iOS has its own things to pull down.
        .defersSystemGestures(on: .top)
        .persistentSystemOverlays(mode == .reading ? .hidden : .automatic)
        .onChange(of: look) { if mode != .look { page.setLook(look, system) } }
        .onChange(of: system) { page.setLook(look, system) }
        .onChange(of: phase) { if phase == .active { page.wake() } else { save() } }
        .task(id: left > 0) {
            while left > 0 {
                try? await Task.sleep(for: .seconds(4))
                if Task.isCancelled { return }
                // Only time spent here counts.
                if UIApplication.shared.applicationState == .active { left = max(0, left - 4 / Self.sitting) }
            }
        }
        .onDisappear(perform: save)
        .onAppear(perform: listen)
        .sheet(isPresented: $showsContents) {
            ContentsView(chapters: page.contents, current: page.position?.chapterId, bookmarks: library.bookmarks(in: book), lines: library.lines(in: book)) { target in
                showsContents = false
                mode = .reading
                jump { page.go(to: target) }
            } remove: { ids in
                library.removeBookmarks(ids, in: book)
                page.setBookmarks(library.bookmarks(in: book).map(\.id), marked: page.marked.filter { !ids.contains($0) })
                removeLines(ids)
            }
        }
        // Folding the phone moves the note between the sheet and the other page, and doesn't close it.
        .sheet(item: Binding { isOpenBook ? nil : opened } set: { if !isOpenBook { opened = $0 } }) { opened in
            NoteSheet(book: book, line: now(opened)) { removeLines([opened.id]) }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: library.lines(in: book).count)
    }

    private var print: Paper.Print { look.paper.print(system) }
    private var ink: Color { Color(hex: print.text) }

    /// Paper, words, page number and ribbon: what is moved about as one page.
    private func sheet(_ space: Space) -> some View {
        ZStack(alignment: .top) {
            PaperView(print: print)
            ReaderWebView(page: page)
                .opacity(page.isOpen ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: page.isOpen)
            feet(space)
            if mode == .controls, space.tableFold == nil {
                Color.clear.contentShape(.rect).onTapGesture { show(.reading) }
                    .accessibilityElement().accessibilityLabel("Continue").accessibilityAddTraits(.isButton).accessibilityAction { show(.reading) }
            }
            if page.isOpen { ribbon(space) } else { waiting.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }

    /// The page across from the line, as if it were blank, with the note on it. A press on the book puts it away.
    private func otherPage(_ opened: Opened) -> some View {
        GeometryReader { proxy in
            let half = proxy.size.width / 2
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(.rect).onTapGesture(perform: closeNote)
                    .accessibilityElement().accessibilityLabel("Continue").accessibilityAddTraits(.isButton).accessibilityAction(.default, closeNote)
                ScrollView {
                    NoteView(book: book, line: now(opened)) { removeLines([opened.id]) }
                        .id(opened.id).padding(.horizontal, 48).padding(.vertical, 72)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.center, for: .alignment)
                .frame(width: half, height: proxy.size.height)
                .background { PaperView(print: print).ignoresSafeArea() }
                .clipped()
                .offset(x: opened.onLeft ? half : 0)
            }
        }
        .ignoresSafeArea(.container)
    }

    /// The line with what has been written since it was opened.
    private func now(_ opened: Opened) -> Underline { library.lines(in: book).first { $0.id == opened.id } ?? opened.line }

    private func closeNote() { withAnimation(.easeOut(duration: 0.25)) { opened = nil } }

    private func removeLines(_ ids: [String]) {
        library.removeLines(ids, in: book)
        page.setLines(library.lines(in: book).map(\.id))
        if let opened, ids.contains(opened.id) { closeNote() }
    }

    // MARK: Layout

    static let cardRadius: CGFloat = 26

    /// How small the page is now, and how far it has moved from the middle of its place.
    private func card(_ space: Space) -> (scale: CGFloat, offset: CGSize) {
        let height = pageHeight(space)
        switch mode {
        case .reading: return (max(0.7, 1 - (1 - pinch) * 0.6), .zero)
        case .controls:
            guard space.tableFold == nil else { return (1, .zero) }
            let edges = edges(space), top = edges.top + 60, bottom = edges.bottom + (strip(space) == nil ? 72 : 36)
            let width = space.size.width - edges.leading - edges.trailing
            // An open book stays with its middle over the bend.
            let x = isSpread(space) ? 0 : (edges.leading - edges.trailing) / 2
            return (min(width / space.size.width, (height - top - bottom) / height), CGSize(width: x, height: (top - bottom) / 2))
        case .look:
            let places = lookPlaces(space)
            return (places.scale, CGSize(width: places.cards.midX - space.size.width / 2, height: places.cards.midY + 22 - height / 2))
        }
    }

    /// The distance from the edges of the screen to what can be pressed.
    private func edges(_ space: Space) -> EdgeInsets {
        EdgeInsets(top: max(space.safe.top, 16), leading: max(space.safe.leading, 16), bottom: max(space.safe.bottom, 16), trailing: max(space.safe.trailing, 16))
    }

    /// An open book shows its looks one page at a time.
    private func lookPage(_ space: Space) -> CGSize { CGSize(width: isSpread(space) ? space.size.width / 2 : space.size.width, height: pageHeight(space)) }

    private func margins(_ space: Space, _ look: PageLook) -> EdgeInsets {
        let frame = pageFrame(space, look), page = lookPage(space), gap = frame.gap / 100 * space.size.width
        // reader.js never lets a line get longer than 560.
        let side = isSpread(space) ? gap * 0.75 : max(gap, (page.width - frame.left - frame.right - 560) / 2)
        return EdgeInsets(top: frame.top, leading: side + (isSpread(space) ? 0 : frame.left), bottom: frame.bottom, trailing: side + (isSpread(space) ? 0 : frame.right))
    }

    private func lookPlaces(_ space: Space) -> LookView.Places {
        let edges = edges(space), page = lookPage(space), full = space.size
        // Folded like a book, everything keeps to the right page.
        let left = space.bookFold?.maxX ?? space.safe.leading, width = full.width - left - space.safe.trailing
        let wheels = space.tableFold.map { CGRect(x: left, y: $0.maxY, width: width, height: full.height - $0.maxY - edges.bottom) }
            ?? CGRect(x: left, y: full.height - edges.bottom - 126, width: width, height: 126)
        let cards = CGRect(x: left, y: edges.top, width: width, height: (space.tableFold?.minY ?? wheels.minY) - edges.top - 8)
        return .init(cards: cards, wheels: wheels, scale: max(0.1, min((cards.height - 68) / page.height, width * 0.7 / page.width)))
    }

    /// A closed iPhone Duo keeps a strip free at its side, for the clock at the top and buttons below it. The rest is for the thread.
    private func strip(_ space: Space) -> CGRect? {
        let width = space.safe.trailing, top: CGFloat = 190, bottom = max(space.safe.bottom, 16) + 20
        guard !isSpread(space), space.tableFold == nil, width - space.safe.leading > 40, space.size.height - top - bottom > 160 else { return nil }
        // iOS has the middle of its clock and buttons 48 from the edge.
        return CGRect(x: space.size.width - 78, y: top, width: 60, height: space.size.height - top - bottom)
    }

    /// Standing on a table, the book is on the upper half and the controls on the lower.
    private func pageHeight(_ space: Space) -> CGFloat { space.tableFold?.minY ?? space.size.height }

    private func pageFrame(_ space: Space, _ look: PageLook) -> PageFrame {
        let columns = isSpread(space) ? 2 : 1
        // The two pages meet at the middle of the screen, where it bends, so both sides get the same margin.
        let side = max(space.safe.leading, space.safe.trailing)
        let width = max(1, space.size.width)
        // foliate puts the same distance at the edges as between the pages.
        let extra: CGFloat = switch look.margins { case .narrow: -12; case .normal: 0; case .wide: 28 }
        let gap = columns == 2 ? max(72 + extra, (space.bookFold?.width ?? 0) + 48) : 30 + extra
        return PageFrame(
            top: space.safe.top + 20, bottom: space.tableFold == nil ? max(space.safe.bottom, 12) + 30 : 20,
            left: columns == 2 ? side : space.safe.leading, right: columns == 2 ? side : space.safe.trailing,
            columns: columns, gap: (gap / width * 1000).rounded() / 10
        )
    }

    /// Scrolling is one long page, however wide the screen is.
    private func isSpread(_ space: Space) -> Bool { space.isSpread && look.turning != .scroll }

    private func foot(_ position: ReaderPage.Position) -> String {
        switch look.foot {
        case .page: "\(position.page)"
        case .percent: position.fraction.formatted(.percent.precision(.fractionLength(0)).locale(.app))
        case .chapter: String(localized: "\(max(1, position.minutesInChapter)) min left in the chapter")
        case .book: String(localized: "\(Duration.seconds(max(1, position.minutesInBook) * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow).locale(.app))) left in the book")
        case .nothing: " "
        }
    }

    /// The chapter and the page number, as at the foot of a printed page.
    @ViewBuilder private func feet(_ space: Space) -> some View {
        if let position = page.position, page.isOpen, space.tableFold == nil {
            HStack(spacing: 0) {
                if isSpread(space) {
                    Text(position.chapter).lineLimit(1).padding(.horizontal, 40).frame(maxWidth: .infinity)
                }
                Button {
                    let all = PageLook.Foot.allCases
                    look.foot = all[(all.firstIndex(of: look.foot)! + 1) % all.count]
                } label: {
                    Text(verbatim: foot(position)).padding(.horizontal, 24).frame(minWidth: 120, minHeight: 36).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint("Shows something else").frame(maxWidth: .infinity)
            }
            .font(.app(12, .caption)).monospacedDigit().opacity(0.55)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.leading, isSpread(space) ? 0 : space.safe.leading).padding(.trailing, isSpread(space) ? 0 : space.safe.trailing)
            .padding(.bottom, max(space.safe.bottom, 12) - 10)
            .frame(width: space.size.width, height: space.size.height, alignment: .bottom)
        }
    }

    /// Between the two pages of an open book, as a ribbon does. Otherwise in the margin, so it never covers the text.
    private func ribbon(_ space: Space) -> some View {
        let frame = pageFrame(space, look), margin = frame.gap / 100 * space.size.width
        let isBetween = frame.columns == 2 && space.bookFold == nil
        let x = isBetween ? space.size.width / 2 : space.size.width - frame.right - margin / 2
        return BookmarkRibbon(
            isMarked: !page.marked.isEmpty, isAway: false,
            tip: max(30, space.safe.top - 8), long: space.safe.top + 80, deep: min(space.safe.top + 190, 290), left: left, width: min(14, margin / 2),
            fraction: page.position?.fraction ?? 0, change: setBookmark, sit: { left = $0 ? 1 : 0 }
        )
        .position(x: x, y: BookmarkRibbon.size.height / 2)
        .frame(width: space.size.width, height: space.size.height)
    }

    private func setBookmark(_ isMarked: Bool) {
        if isMarked {
            guard let position = page.position else { return }
            library.add(Bookmark(location: position.location, fraction: position.fraction, chapter: position.chapter, text: position.text), in: book)
        } else {
            library.removeBookmarks(page.marked, in: book)
        }
        page.setBookmarks(library.bookmarks(in: book).map(\.id), marked: isMarked ? [page.position?.location ?? ""] : [])
    }

    // MARK: Controls

    private func controls(_ space: Space) -> some View {
        VStack {
            HStack(spacing: 10) {
                closeButton
                Spacer(minLength: 0)
                if origin != nil { returnButton }
                Spacer(minLength: 0)
                tools
            }
            Spacer()
            HStack(spacing: 0) {
                // Folded like a book, the slider keeps to the right page instead of crossing the bend.
                if space.bookFold != nil { Color.clear.frame(height: 1) }
                VStack(spacing: 0) {
                    if strip(space) == nil { slider }
                    whereabouts
                }
                .frame(maxWidth: 520).padding(.horizontal, 12)
                .padding(.leading, space.bookFold.map { $0.width / 2 + 16 } ?? 0)
            }
        }
        .padding(edges(space))
        .frame(width: space.size.width, height: space.size.height)
    }

    /// Everything within reach on the lower half, while the book stands by itself.
    private var desk: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                closeButton
                Spacer()
                if origin != nil { returnButton }
                tools
            }
            Spacer()
            HStack(spacing: 20) {
                turnButton("Previous page", "chevron.left", "left")
                turnButton("Next page", "chevron.right", "right")
            }
            Spacer()
            VStack(spacing: 6) {
                whereabouts
                slider
            }
        }
        .padding(24)
    }

    private func turnButton(_ label: LocalizedStringKey, _ symbol: String, _ way: String) -> some View {
        Button { page.turn(way) } label: {
            Image(systemName: symbol).font(.system(size: 26, weight: .medium)).frame(maxWidth: .infinity, minHeight: 88, maxHeight: 140)
                .background(Color.raised, in: .rect(cornerRadius: 28, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    private var closeButton: some View {
        RoundButton("Close the book", "xmark") {
            save()
            dismiss()
        }
    }

    private var tools: some View {
        HStack(spacing: 10) {
            if !page.contents.isEmpty || !library.bookmarks(in: book).isEmpty || !library.lines(in: book).isEmpty { RoundButton("Contents", "list.bullet") { showsContents = true } }
            if !page.isFixed { RoundButton("Appearance", "textformat.size", action: showLooks) }
        }
    }

    private var returnButton: some View {
        Button("Back to page \(origin?.page ?? 1)") {
            guard let origin else { return }
            self.origin = nil
            page.go(to: origin.location)
        }
        .font(.app(15, .subheadline)).fontWeight(.medium).lineLimit(1).frame(minHeight: 44).contentShape(.rect).buttonStyle(.plain)
    }

    private var whereabouts: some View {
        HStack {
            Text(page.position?.chapter ?? "").lineLimit(1)
            Spacer()
            Text("\(shownPage) of \(page.position?.pages ?? 1)").monospacedDigit().opacity(0.6)
        }
        .font(.app(14, .subheadline))
    }

    private var shownPage: Int {
        guard let position = page.position else { return 1 }
        return sliding.map { min(position.pages, Int($0 * Double(position.pages)) + 1) } ?? position.page
    }

    private var slider: some View {
        Slider(value: Binding { sliding ?? page.position?.fraction ?? 0 } set: { sliding = $0 }) { isSliding in
            guard !isSliding, let to = sliding else { return }
            jump { page.seek(to) }
            sliding = nil
        }
        .tint(.ribbon)
        .accessibilityLabel("Place in the book")
        .accessibilityValue("Page \(shownPage) of \(page.position?.pages ?? 1)")
    }

    /// How far the book is read, beside the page. With the controls it is the slider too.
    @ViewBuilder private func thread(_ strip: CGRect) -> some View {
        if page.isOpen, let position = page.position {
            let isSlider = mode == .controls, at = sliding ?? position.fraction
            BookProgress(fraction: at, starts: page.starts, width: isSlider ? 8 : 3)
                .frame(width: strip.width, height: strip.height)
                .overlay(alignment: .top) {
                    if isSlider {
                        Capsule().fill(Color.raised).shadow(color: .black.opacity(0.18), radius: 4, y: 1).frame(width: 30, height: 20)
                            .offset(y: strip.height * at - 10).transition(.scale.combined(with: .opacity))
                    }
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { sliding = min(1, max(0, $0.location.y / strip.height)) }.onEnded { _ in
                    guard let to = sliding else { return }
                    jump { page.seek(to) }
                    // The thread stays where it was let go until the page has turned.
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        sliding = nil
                    }
                })
                .accessibilityElement().accessibilityLabel("Place in the book").accessibilityValue("Page \(shownPage) of \(position.pages)")
                .accessibilityAdjustableAction { way in jump { page.seek(min(1, max(0, position.fraction + (way == .increment ? 0.05 : -0.05)))) } }
                // Read, the strip turns the page as the rest of it does.
                .allowsHitTesting(isSlider)
                .opacity(mode == .look || pinch < 1 ? 0 : 1)
                .animation(.smooth(duration: 0.3), value: position.fraction)
                .position(x: strip.midX, y: strip.midY)
        }
    }

    @ViewBuilder private var waiting: some View {
        if page.problem != nil {
            VStack(spacing: 16) {
                Text("The book couldn’t be opened")
                Button("Close the book") { dismiss() }.buttonStyle(.glass)
            }
        } else {
            ProgressView()
        }
    }

    private func show(_ mode: Mode) { withAnimation(.smooth(duration: 0.36)) { self.mode = mode } }

    private func showLooks() {
        Task {
            let found = await page.sample()
            words = found.isEmpty ? [page.position?.text ?? book.title] : found
            show(.look)
        }
    }

    /// The book is set in its new look behind the card, and then the card grows into the page.
    private func hideLooks() {
        page.setLook(look, system)
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            show(.reading)
        }
    }

    // MARK: Reading

    private func listen() {
        page.onMiddle = { show(mode == .reading ? .controls : .reading) }
        page.onTurn = {
            hasJumped = false
            turnsLeft -= 1
            if turnsLeft < 0 { origin = nil }
            if mode == .controls { show(.reading) }
        }
        page.onJump = remember
        page.onUnderline = { library.add($0, in: book) }
        page.onLine = { place, onLeft in
            guard let line = library.lines(in: book).first(where: { $0.id == place }) else { return }
            withAnimation(.easeOut(duration: 0.25)) { opened = Opened(line: line, onLeft: onLeft) }
        }
        page.onLink = { openURL($0) }
        page.onMove = { position in
            library.setPages(position.pages, in: book)
            // Folding the phone moves the text around, but the reader is still at the same place.
            guard !position.byLayout else { return }
            unsaved = position
            saving?.cancel()
            saving = Task {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { save() }
            }
        }
    }

    private func jump(_ go: () -> Void) {
        remember()
        go()
    }

    private func remember() {
        // Several jumps in a row, with few pages turned between them, lead back to where the reading was.
        if origin == nil || turnsLeft < 5 { origin = page.position }
        turnsLeft = 5
        hasJumped = true
    }

    private func save() {
        saving?.cancel()
        guard let position = unsaved else { return }
        unsaved = nil
        let old = library.place(in: book)
        guard old?.place != position.location else { return }
        // A book finished earlier stays finished when it is opened again.
        let isFinished = old?.isFinished == true || position.atEnd && !hasJumped
        library.save(Place(place: position.location, fraction: position.fraction, isFinished: isFinished, updatedAt: Date.now.timeIntervalSince1970 * 1000), in: book)
    }
}

private struct ContentsView: View {
    let chapters: [Chapter]
    let current: String?
    let bookmarks: [Bookmark]
    let lines: [Underline]
    /// Goes to the place of a chapter, a bookmark or an underlined passage.
    let choose: (String) -> Void
    let remove: ([String]) -> Void
    @State private var showsNotes = false

    private struct Entry: Identifiable { let id: Int; let chapter: Chapter; let depth: Int }
    private var entries: [Entry] {
        func flat(_ list: [Chapter], _ depth: Int) -> [(Chapter, Int)] { list.flatMap { [($0, depth)] + flat($0.items, depth + 1) } }
        return flat(chapters, 0).enumerated().map { Entry(id: $0, chapter: $1.0, depth: $1.1) }
    }

    /// Bookmarks and underlined passages together, in the order of the book.
    private enum Mark: Identifiable {
        case page(Bookmark), line(Underline)
        var id: String { switch self { case .page(let bookmark): bookmark.id; case .line(let line): line.id } }
        var fraction: Double { switch self { case .page(let bookmark): bookmark.fraction; case .line(let line): line.fraction } }
    }
    private var marks: [Mark] { (bookmarks.map(Mark.page) + lines.map(Mark.line)).sorted { $0.fraction < $1.fraction } }

    var body: some View {
        NavigationStack {
            Group { if showsNotes || chapters.isEmpty { notes } else { all } }
                .toolbar {
                    if !marks.isEmpty, !chapters.isEmpty {
                        ToolbarItem(placement: .principal) {
                            Choice(label: "Show", selection: $showsNotes, options: [(false, "Chapters"), (true, "Notes")]).frame(width: 260)
                        }
                    }
                }
                .onChange(of: marks.isEmpty) { if marks.isEmpty { showsNotes = false } }
                .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Color.surface, for: .navigationBar)
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.surface)
        .presentationCornerRadius(32)
    }

    private var notes: some View {
        List {
            ForEach(marks) { mark in
                Button { choose(mark.id) } label: {
                    switch mark {
                    case .line(let line): LineRow(line: line)
                    case .page(let bookmark):
                        HStack(alignment: .top, spacing: 16) {
                            Text(bookmark.text.isEmpty ? bookmark.chapter : bookmark.text).font(.book(17)).lineSpacing(3).lineLimit(2).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, alignment: .leading)
                            Ribbon(height: 32)
                        }
                    }
                }
                .buttonStyle(.plain).padding(.vertical, 9).contentShape(.rect)
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .onDelete { remove($0.map { marks[$0].id }) }
        }
        .listStyle(.plain)
    }

    private var all: some View {
        ScrollViewReader { list in
            List(entries) { line in
                Button { choose(line.chapter.target) } label: {
                    HStack {
                        Text(line.chapter.label.isEmpty ? String(localized: "Untitled") : line.chapter.label).font(.book(16)).fontWeight(line.chapter.id == current ? .bold : .regular)
                        Spacer(minLength: 12)
                        if line.chapter.id == current { Ribbon(height: 32).padding(.vertical, -5) }
                    }
                    .padding(.leading, CGFloat(min(line.depth, 3)) * 18).contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(line.chapter.target.isEmpty)
                .accessibilityAddTraits(line.chapter.id == current ? .isSelected : [])
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .onAppear { if let line = entries.first(where: { $0.chapter.id == current }) { list.scrollTo(line.id, anchor: .center) } }
        }
    }
}
