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
    @State private var showsControls = false
    @State private var showsContents = false
    @State private var showsLook = false
    /// The place that isn't saved yet.
    @State private var unsaved: ReaderPage.Position?
    @State private var saving: Task<Void, Never>?
    /// Where the reader was before looking something up, and how many pages may be turned before that is forgotten.
    @State private var origin: ReaderPage.Position?
    @State private var turnsLeft = 0
    /// The end of the book only counts when it was read to, not when it was jumped to.
    @State private var hasJumped = false
    /// Follows the finger on the slider.
    @State private var sliding: Double?

    init(book: Book) {
        self.book = book
        _page = State(initialValue: ReaderPage(book: Library.file(of: book)))
    }

    var body: some View {
        GeometryReader { proxy in
            let space = Space(proxy)
            ZStack(alignment: .top) {
                paper.ignoresSafeArea()
                ReaderWebView(page: page)
                    .frame(width: space.size.width, height: pageHeight(space))
                    .opacity(page.isOpen ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: page.isOpen)
                feet(space)
                if let fold = space.tableFold {
                    desk.frame(width: space.size.width, height: space.size.height - fold.maxY - space.safe.bottom).offset(y: fold.maxY)
                } else if showsControls {
                    controls(space).transition(.opacity)
                }
                if !page.isOpen { waiting.frame(width: space.size.width, height: space.size.height) }
            }
            .frame(width: space.size.width, height: space.size.height, alignment: .top)
            .offset(x: -space.safe.leading, y: -space.safe.top)
            .onChange(of: pageFrame(space), initial: true) { _, frame in
                page.open(at: library.place(in: book), frame: frame, look: look, scheme: system)
                page.setFrame(frame)
            }
        }
        .foregroundStyle(Color(uiColor: UIColor(hex: look.text(system))))
        .environment(\.colorScheme, look.scheme(system))
        .statusBarHidden(!showsControls)
        .persistentSystemOverlays(showsControls ? .automatic : .hidden)
        .onChange(of: look) { page.setLook(look, system) }
        .onChange(of: system) { page.setLook(look, system) }
        .onChange(of: phase) { if phase != .active { save() } }
        .onDisappear(perform: save)
        .onAppear(perform: listen)
        .sheet(isPresented: $showsContents) {
            ContentsView(chapters: page.contents, current: page.position?.chapterId) { chapter in
                showsContents = false
                showsControls = false
                jump { page.go(to: chapter.target) }
            }
        }
    }

    private var paper: Color { Color(uiColor: UIColor(hex: look.background(system))) }

    // MARK: Layout

    /// Standing on a table, the book is on the upper half and the controls on the lower.
    private func pageHeight(_ space: Space) -> CGFloat { space.tableFold?.minY ?? space.size.height }

    private func pageFrame(_ space: Space) -> PageFrame {
        let columns = space.isSpread ? 2 : 1
        // The two pages meet at the middle of the screen, where it bends, so both sides get the same margin.
        let side = max(space.safe.leading, space.safe.trailing)
        let width = max(1, space.size.width)
        // foliate puts the same distance at the edges as between the pages.
        let gap = columns == 2 ? max(72, (space.bookFold?.width ?? 0) + 48) : 28
        return PageFrame(
            top: space.safe.top + 20, bottom: space.tableFold == nil ? max(space.safe.bottom, 12) + 30 : 20,
            left: columns == 2 ? side : space.safe.leading, right: columns == 2 ? side : space.safe.trailing,
            columns: columns, gap: (gap / width * 1000).rounded() / 10
        )
    }

    /// The chapter and the page number, as at the foot of a printed page.
    @ViewBuilder private func feet(_ space: Space) -> some View {
        if let position = page.position, page.isOpen, space.tableFold == nil, !showsControls {
            HStack(spacing: 0) {
                if space.isSpread {
                    Text(position.chapter).lineLimit(1).padding(.horizontal, 40).frame(maxWidth: .infinity)
                }
                Text(verbatim: "\(position.page)").frame(maxWidth: .infinity)
            }
            .font(.app(12, .caption)).monospacedDigit().opacity(0.55)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.leading, space.isSpread ? 0 : space.safe.leading).padding(.trailing, space.isSpread ? 0 : space.safe.trailing)
            .padding(.bottom, max(space.safe.bottom, 12))
            .frame(width: space.size.width, height: space.size.height, alignment: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // MARK: Controls

    private func controls(_ space: Space) -> some View {
        VStack {
            HStack(spacing: 12) {
                closeButton
                Spacer()
                tools
            }
            Spacer()
            HStack(spacing: 0) {
                // Folded like a book, the slider keeps to the right page instead of crossing the bend.
                if space.bookFold != nil { Color.clear.frame(height: 1) }
                VStack(spacing: 10) {
                    if origin != nil { returnButton }
                    VStack(spacing: 2) {
                        whereabouts
                        slider
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
                }
                .frame(maxWidth: 520)
                .padding(.leading, space.bookFold.map { $0.width / 2 + 16 } ?? 0)
            }
        }
        .padding(.top, max(space.safe.top, 16)).padding(.bottom, max(space.safe.bottom, 16))
        .padding(.leading, max(space.safe.leading, 16)).padding(.trailing, max(space.safe.trailing, 16))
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
        .background(Color(uiColor: UIColor(hex: look.text(system))).opacity(0.05))
    }

    private func turnButton(_ label: LocalizedStringKey, _ symbol: String, _ way: String) -> some View {
        Button { page.turn(way) } label: {
            Image(systemName: symbol).font(.system(size: 26, weight: .medium)).frame(maxWidth: .infinity, minHeight: 88, maxHeight: 140)
        }
        .buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 28)).accessibilityLabel(label)
    }

    private var closeButton: some View {
        round("Close the book", "xmark") {
            save()
            dismiss()
        }
    }

    private var tools: some View {
        HStack(spacing: 12) {
            if !page.contents.isEmpty { round("Contents", "list.bullet") { showsContents = true } }
            if !page.isFixed {
                round("Appearance", "textformat.size") { showsLook = true }
                    .popover(isPresented: $showsLook) { LookView(look: $look).presentationCompactAdaptation(.popover) }
            }
        }
    }

    private func round(_ label: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44) }
            .buttonStyle(.plain).contentShape(.circle).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(label)
    }

    private var returnButton: some View {
        Button("Back to page \(origin?.page ?? 1)") {
            guard let origin else { return }
            self.origin = nil
            page.go(to: origin.location)
        }
        .font(.app(15, .subheadline)).fontWeight(.medium).buttonStyle(.glass)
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
        .accessibilityLabel("Place in the book")
        .accessibilityValue("Page \(shownPage) of \(page.position?.pages ?? 1)")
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

    // MARK: Reading

    private func listen() {
        page.onMiddle = { withAnimation(.easeOut(duration: 0.18)) { showsControls.toggle() } }
        page.onTurn = {
            hasJumped = false
            turnsLeft -= 1
            if turnsLeft < 0 { origin = nil }
            if showsControls { withAnimation(.easeOut(duration: 0.18)) { showsControls = false } }
        }
        page.onJump = remember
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
    let choose: (Chapter) -> Void

    private struct Line: Identifiable { let id: Int; let chapter: Chapter; let depth: Int }
    private var lines: [Line] {
        func flat(_ list: [Chapter], _ depth: Int) -> [(Chapter, Int)] { list.flatMap { [($0, depth)] + flat($0.items, depth + 1) } }
        return flat(chapters, 0).enumerated().map { Line(id: $0, chapter: $1.0, depth: $1.1) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { list in
                List(lines) { line in
                    Button { choose(line.chapter) } label: {
                        HStack {
                            Text(line.chapter.label.isEmpty ? String(localized: "Untitled") : line.chapter.label).font(.book(16)).fontWeight(line.chapter.id == current ? .bold : .regular)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, CGFloat(min(line.depth, 3)) * 18).contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(line.chapter.target.isEmpty)
                    .accessibilityAddTraits(line.chapter.id == current ? .isSelected : [])
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .onAppear { if let line = lines.first(where: { $0.chapter.id == current }) { list.scrollTo(line.id, anchor: .center) } }
            }
            .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

private struct LookView: View {
    @Binding var look: PageLook

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                step("Smaller text", "textformat.size.smaller", -10)
                Text(Double(look.size) / 100, format: .percent).monospacedDigit().frame(maxWidth: .infinity)
                step("Larger text", "textformat.size.larger", 10)
            }
            Picker("Typeface", selection: $look.typeface) {
                Text("The book’s").tag(PageLook.Typeface.book)
                Text(verbatim: "Literata").tag(PageLook.Typeface.serif)
                Text(verbatim: "Grotesk").tag(PageLook.Typeface.sans)
            }
            .pickerStyle(.segmented)
            HStack(spacing: 14) {
                paper("Automatic", .auto)
                paper("Light", .light)
                paper("Warm", .warm)
                paper("Dark", .dark)
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    private func step(_ label: LocalizedStringKey, _ symbol: String, _ by: Int) -> some View {
        let size = look.size + by
        return Button { look.size = size } label: { Image(systemName: symbol).font(.system(size: 20)).frame(width: 60, height: 36) }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.primary).disabled(!PageLook.sizes.contains(size)).accessibilityLabel(label)
    }

    private func paper(_ label: LocalizedStringKey, _ paper: PageLook.Paper) -> some View {
        Button { look.paper = paper } label: {
            Text(verbatim: "Aa").font(.book(18)).frame(width: 52, height: 52)
                .foregroundStyle(paper == .dark ? Color(uiColor: UIColor(hex: 0xDEDEDE)) : paper == .auto ? Color.primary : Color(uiColor: UIColor(hex: 0x171717)))
                .background(paper == .auto ? Color.page : paper == .light ? .white : Color(uiColor: UIColor(hex: paper == .warm ? 0xF7F1E6 : 0x141414)), in: .circle)
                .overlay { Circle().strokeBorder(look.paper == paper ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: look.paper == paper ? 2.5 : 0.5) }
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(look.paper == paper ? .isSelected : [])
    }
}
