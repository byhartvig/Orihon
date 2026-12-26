import SwiftUI

struct ReaderView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var system
    @Environment(\.undoManager) private var undo
    @AppStorage("look") private var look = PageLook()
    /// The first book ever opens with its controls out, so one knows that they are there.
    @AppStorage("hasRead") private var hasRead = false

    let book: Book
    /// Words that were found in it, to begin at. Nil when they are shown.
    @State private var wanted: FoundBook.Place?
    @State private var page: ReaderPage
    @State private var clock: ReadingClock
    /// The page fills the screen while it is read. Otherwise it lies on a table as a card, with the controls or its other looks around it.
    private enum Mode { case reading, controls, look }
    @State private var mode = Mode.reading
    /// The picture that is shown by itself.
    @State private var picture: Picture?
    /// How far two fingers have pressed the page together, which also shows its other looks.
    @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.3))) private var pinch: CGFloat = 1
    @State private var showsContents = false
    /// The pages turn by themselves until the book is closed, in the reader's own time or a little faster or slower.
    @State private var isHandsFree = false
    @AppStorage("tempo") private var tempo = 100
    /// The language a translation can be in, and whether it is under the paragraphs of this book.
    @State private var otherLanguage: Locale.Language?
    @State private var isTranslated: Bool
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
    @State private var footnote: ReaderPage.Footnote?
    /// A passage somebody else has underlined.
    private struct Borrowed: Identifiable { let id: String; let notes: [(from: String, line: Lent.Line)] }
    @State private var borrowed: Borrowed?
    @State private var isAtEnd = false
    /// The story is over, but not the book.
    @State private var hasMore = false
    /// Where the page before was, and whether it was part of the story.
    @State private var before: (fraction: Double, isPastStory: Bool)?
    /// It has been away for long, and lies closed with what helps to remember it.
    private struct Return { let place: ReaderPage.Position; let recall: ReaderPage.Recall }
    @State private var returning: Return?
    @State private var aloud = ReadAloud()
    /// The sentence that is read aloud, and when the place was last saved while the phone was locked.
    @State private var spoken: (spot: ReadAloud.Spot, sentence: ReadAloud.Sentence)?
    @State private var heardAt = Date.distantPast
    /// It was read on while the page couldn't be turned.
    @State private var isBehind = false
    /// What is left of ten minutes of reading, from 1 to 0. The ribbon shows it, and nothing else does.
    @State private var left = 0.0
    private static let sitting = Testing.sitting ?? 600
    /// Follows the finger on the ring.
    @State private var sliding: Double?
    /// Whether the book has the whole screen of an iPhone Duo while it is read, also the side with the buttons.
    @AppStorage("focus") private var isFocused = false
    /// The page doesn't turn with the phone.
    @AppStorage("held") private var isHeld = false
    @State private var camera: CGRect?
    @State private var hasSide = false
    /// How high the settings are below the looks. Nil when there is room for them beside.
    @State private var sheetHeight: CGFloat?

    /// Opens the next book in the same window.
    private let goOn: (Book) -> Void

    init(book: Book, goOn: @escaping (Book) -> Void) {
        (self.book, self.goOn) = (book, goOn)
        _page = State(initialValue: ReaderPage(book: Library.file(of: book)))
        _clock = State(initialValue: ReadingClock(book: book.id))
        _isTranslated = State(initialValue: Bilingual.isKept(for: book.id))
    }

    var body: some View {
        GeometryReader { proxy in
            let space = Space(proxy)
            ZStack(alignment: .topLeading) {
                // The space is measured outside the stack, so the page keeps its place when the bar with the buttons comes and goes.
                NavigationStack {
                    // Held at the top corner, so the keyboard can't push the page up by making the room smaller.
                    GeometryReader { _ in table(space).frame(width: space.size.width, height: space.size.height, alignment: .top) }
                        .ignoresSafeArea()
                        .toolbar { buttons(space) }
                        .toolbarVisibility(mode == .controls && space.tableFold == nil ? .visible : .hidden, for: .navigationBar)
                        .toolbarColorScheme(print.isDark ? .dark : .light, for: .navigationBar)
                        .navigationBarTitleDisplayMode(.inline)
                }
                if mode == .look, let form = lookPlaces(space).form {
                    looks.frame(width: form.width, height: form.height).offset(x: form.minX - space.safe.leading, y: form.minY - space.safe.top).transition(.opacity)
                }
            }
            .onChange(of: pageFrame(space, look), initial: true) { _, frame in
                isOpenBook = frame.columns == 2
                page.open(at: library.place(in: book), isLongAgo: library.place(in: book)?.isLongAgo == true, bookmarks: library.bookmarks(in: book).map(\.id), lines: placed, frame: frame, look: look, scheme: system)
                page.setFrame(frame)
            }
            .onChange(of: lookPlaces(space), initial: true) { _, places in (sheetHeight, hasSide) = (places.form == nil ? places.sheet : nil, space.hasSide) }
        }
        .modifier(Held(isHeld: isHeld && !hasSide))
        .background { GeometryReader { screen in Color.clear.onChange(of: Space.camera(screen), initial: true) { camera = $1 } }.ignoresSafeArea() }
        // The keyboard is for the note. The page behind it stays as it is.
        .ignoresSafeArea(.keyboard)
        .overlay { if let opened, isOpenBook { otherPage(opened).transition(.opacity) } }
        .overlay {
            if let returning {
                WayBack(book: book, page: page, place: returning.place, recall: returning.recall, print: print, isOpenBook: isOpenBook) { isPlace in
                    if isPlace {
                        page.isBack()
                        hasJumped = true
                        page.go(to: returning.place.location)
                    }
                    withAnimation(.easeOut(duration: 0.35)) { self.returning = nil }
                }
                .transition(.opacity)
            }
        }
        .foregroundStyle(ink)
        .tint(ink)
        .environment(\.colorScheme, print.isDark ? .dark : .light)
        .statusBarHidden(mode == .reading)
        // The ribbon is pulled from the edge where iOS has its own things to pull down.
        .defersSystemGestures(on: .top)
        .persistentSystemOverlays(mode == .reading ? .hidden : .automatic)
        .task(id: page.canBeSearched) { if page.canBeSearched { await library.tellText(of: book) { await page.texts() } } }
        .task(id: page.isOpen) { if page.isOpen, !page.isFixed { otherLanguage = await Bilingual.language(for: page.language) } }
        .modifier(Bilingual(page: page, language: isTranslated ? otherLanguage : nil) { isTranslated = false })
        .onChange(of: isTranslated) { Bilingual.keep(isTranslated, for: book.id) }
        .onChange(of: look) { if mode != .look { page.setLook(look, system) } }
        .onChange(of: system) { page.setLook(look, system) }
        .onChange(of: phase) {
            if phase == .active {
                page.wake()
                // The page stood still while the phone was locked.
                if !aloud.isOn, isBehind, let spoken { page.go(to: spoken.sentence.place) } else { page.follow(aloud.isOn ? spoken?.spot : nil) }
                isBehind = false
                clock.go()
            } else {
                save()
                if !aloud.isPlaying { clock.stop() }
            }
        }
        .task(id: left > 0) {
            while left > 0 {
                // In thirty small steps, so the ribbon hangs still in between.
                try? await Task.sleep(for: .seconds(Self.sitting / 30))
                if Task.isCancelled { return }
                // Only time spent here counts.
                if UIApplication.shared.applicationState == .active { left = left < 0.05 ? 0 : left - 1.0 / 30 }
            }
        }
        .onChange(of: aloud.isPlaying) { clock.isListening = aloud.isPlaying }
        .onDisappear {
            aloud.stop()
            save()
            clock.stop()
            page.letGo()
            aloud.onSentence = { _ in }
            clock.keep = { _ in }
        }
        .onAppear(perform: listen)
        .onChange(of: lent) { page.setLent(lent) }
        // One that was removed may have been brought back.
        .onChange(of: placed) {
            page.setLines(placed)
            page.setLent(lent)
        }
        // What has been read is counted now, so the last page can tell of all of it.
        .onChange(of: isAtEnd) { if isAtEnd { clock.stop() } else { clock.go() } }
        // Whatever lay over the page may have had the keys.
        .onChange(of: isAlone, initial: true) { _, isAlone in if isAlone { page.webView.becomeFirstResponder() } }
        // It rests while something lies over the page.
        .onChange(of: isHandsFree && isAlone && mode == .reading && !aloud.isOn && phase == .active) { _, goesOn in
            page.goOn(at: goesOn ? clock.minutes(1) * 100 / Double(tempo) : nil)
        }
        .accessibilityAction(.escape) { if mode == .reading { show(.controls) } else { close() } }
        .accessibilityAction(.magicTap) { if aloud.isOn { aloud.toggle() } else if page.canBeSearched { readAloud() } }
        .onChange(of: page.isOpen) {
            page.settle(library.lines(in: book).filter { !$0.isPlaced } + library.lent(in: book).flatMap(\.unplaced))
            page.setLent(lent)
            if page.isOpen { arrive() }
        }
        .sheet(isPresented: $showsContents) {
            ContentsView(book: book, page: page, bookmarks: library.bookmarks(in: book), lines: library.lines(in: book)) { target, isFound in
                showsContents = false
                mode = .reading
                jump { if isFound { page.show(target) } else { page.go(to: target) } }
            } remove: { ids in
                library.removeBookmarks(ids, in: book)
                page.setBookmarks(library.bookmarks(in: book).map(\.id), marked: page.marked.filter { !ids.contains($0) })
                removeLines(ids)
            }
            .modifier(LikePhone(system: system))
        }
        // Folding the phone moves the note between the sheet and the other page, and doesn't close it.
        .sheet(item: Binding { isOpenBook ? nil : opened } set: { if !isOpenBook { opened = $0 } }) { opened in
            NoteSheet(book: book, line: now(opened), page: page, go: showMet) { removeLines([opened.id]) }.modifier(LikePhone(system: system))
        }
        .sheet(item: $borrowed) { LentNote(notes: $0.notes).modifier(LikePhone(system: system)) }
        .sheet(item: $footnote) { note in
            FootnoteSheet(text: note.text) {
                footnote = nil
                jump { page.go(to: note.target) }
            }
            .modifier(LikePhone(system: system))
        }
        .sheet(isPresented: $isAtEnd) {
            EndView(book: book, next: library.next(after: book), goOn: hasMore ? { isAtEnd = false } : nil) { next in
                Task {
                    guard await library.fetch(next) else { return }
                    isAtEnd = false
                    goOn(next)
                }
            } close: {
                isAtEnd = false
                close()
            }
            .modifier(LikePhone(system: system))
        }
        // The looks lie above, and can be turned while this is up. Pulled down, the reader is done.
        .sheet(isPresented: Binding { mode == .look && sheetHeight != nil } set: { if !$0, sheetHeight != nil, mode == .look { hideLooks() } }) {
            looks.presentationDetents([.height(sheetHeight ?? 300), .large]).presentationBackgroundInteraction(.enabled(upThrough: .height(sheetHeight ?? 300)))
                .modifier(LikePhone(system: system))
        }
        .sensoryFeedback(.impact(weight: .light), trigger: library.lines(in: book).count)
        .fullScreenCover(item: $picture) { PictureView(picture: $0).modifier(LikePhone(system: system)) }
    }

    /// The page, and what lies around it when it has been put down.
    private func table(_ space: Space) -> some View {
        let card = card(space)
        return ZStack(alignment: .top) {
            Color.table
            sheet(space)
                .frame(width: space.size.width, height: pageHeight(space), alignment: .top)
                .clipShape(.rect(cornerRadius: card.scale < 1 ? Self.cardRadius / card.scale : 0, style: .continuous))
                .cardShadow(card.scale < 1)
                .scaleEffect(card.scale).offset(card.offset)
                .opacity(mode == .look ? 0 : 1)
                .simultaneousGesture(MagnifyGesture().updating($pinch) { value, pinch, _ in pinch = min(1, value.magnification) }.onEnded { if $0.magnification < 0.8 { showLooks() } }, isEnabled: mode == .reading && page.isOpen && !page.isFixed)
            if mode == .look {
                LookView(look: $look, system: system, text: words, foot: page.position.map(foot) ?? "", page: lookPage(space), margins: { margins(space, $0) }, places: lookPlaces(space), done: hideLooks).transition(.opacity)
            } else if let fold = space.tableFold {
                desk.frame(width: space.size.width, height: space.size.height - fold.maxY - space.safe.bottom).offset(y: fold.maxY)
            } else if mode == .controls || hasBar(space) && !isFocused {
                let inCorner = hasBar(space), full = space.size
                // iOS has the middle of its buttons 48 from the edge. Folded like a book, the ring keeps out of the bend.
                let x = inCorner ? full.width - 48 : space.bookFold == nil ? full.width / 2 : full.width * 0.75
                let y = full.height - (inCorner ? 48 : max(space.safe.bottom, 16) + 34)
                dial(inCorner ? .bottomTrailing : .center)
                    .opacity(pinch < 1 ? 0 : 1)
                    .position(x: x, y: y)
                    .transition(.scale(scale: 0.6, anchor: UnitPoint(x: x / full.width, y: y / full.height)).combined(with: .opacity))
            }
        }
    }

    /// Apple's own bar: across the top on most phones, down the side of a closed iPhone Duo.
    @ToolbarContentBuilder private func buttons(_ space: Space) -> some ToolbarContent {
        if mode == .controls, space.tableFold == nil {
            ToolbarItem(placement: .cancellationAction) { Button("Close the book", systemImage: "xmark", action: close) }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if hasContents { Button("Contents", systemImage: "list.bullet") { showsContents = true } }
                if !page.isFixed { Button("Appearance", systemImage: "textformat.size", action: showLooks) }
                if page.canBeSearched { ListenButton(aloud: aloud, start: readAloud) }
            }
        }
    }

    private var looks: some View { LookForm(look: $look, isTranslated: otherLanguage == nil ? nil : $isTranslated, isHandsFree: $isHandsFree, tempo: $tempo, focus: hasSide ? $isFocused : nil, isHeld: hasSide ? nil : $isHeld, done: hideLooks) }

    private var lent: [String] { library.lent(in: book).flatMap(\.lines).compactMap(\.place) }
    private var placed: [String] { library.lines(in: book).filter(\.isPlaced).map(\.id) }

    /// Nothing lies over the page.
    private var isAlone: Bool { page.isOpen && mode != .look && !showsContents && footnote == nil && borrowed == nil && opened == nil && picture == nil && !isAtEnd && returning == nil }

    private var print: Paper.Print { look.paper.print(system) }
    private var ink: Color { Color(hex: print.text) }

    /// Paper, words, page number and ribbon: what is moved about as one page.
    private func sheet(_ space: Space) -> some View {
        ZStack(alignment: .top) {
            PaperView(print: print)
            ReaderWebView(page: page)
                .opacity(page.isOpen ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: page.isOpen)
            if let leaf = page.leaf { LeafView(leaf: leaf, print: print, isSpread: isSpread(space)).frame(width: space.size.width, height: space.size.height).allowsHitTesting(false) }
            if mode == .controls, space.tableFold == nil {
                Color.clear.contentShape(.rect).onTapGesture { show(.reading) }
                    .accessibilityElement().accessibilityLabel("Continue").accessibilityAddTraits(.isButton).accessibilityAction { show(.reading) }
            }
            // Under the controls a press puts them away, except on the way back.
            feet(space).allowsHitTesting(mode == .reading || page.resumes != nil || origin != nil)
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
                    NoteView(book: book, line: now(opened), page: page, go: showMet) { removeLines([opened.id]) }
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

    private func showMet(_ target: String) {
        closeNote()
        jump { page.show(target) }
    }

    private func closeNote() { withAnimation(.easeOut(duration: 0.25)) { opened = nil } }

    private func removeLines(_ ids: [String]) {
        library.removeLines(ids, in: book, undo: undo)
        page.setLines(placed)
        page.setLent(lent)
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
            let edges = edges(space), top = edges.top + 60, bottom = hasBar(space) ? top : edges.bottom + 72
            let width = space.size.width - edges.leading - edges.trailing
            // An open book stays with its middle over the bend.
            let x = isSpread(space) ? 0 : (edges.leading - edges.trailing) / 2
            return (min(width / space.size.width, (height - top - bottom) / height), CGSize(width: x, height: (top - bottom) / 2))
        case .look:
            let places = lookPlaces(space)
            return (places.scale, CGSize(width: places.cards.midX - space.size.width / 2, height: places.cards.midY - height / 2))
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
        let edges = edges(space), page = lookPage(space), full = space.size, width = full.width - space.safe.leading - space.safe.trailing
        let cards: CGRect, form: CGRect?, sheet = min(340, full.height * 0.43)
        if let fold = space.tableFold {
            // On a table they are on each their side of the fold, and in an open book on each their page.
            cards = CGRect(x: space.safe.leading, y: edges.top, width: width, height: fold.minY - edges.top - 12)
            form = CGRect(x: 0, y: fold.maxY, width: full.width, height: full.height - fold.maxY)
        } else if space.isSpread {
            let half = full.width / 2, bend = (space.bookFold?.width ?? 0) / 2
            cards = CGRect(x: space.safe.leading, y: edges.top, width: half - bend - space.safe.leading, height: full.height - edges.top - edges.bottom)
            form = CGRect(x: half + bend, y: 0, width: half - bend, height: full.height)
        } else {
            cards = CGRect(x: space.safe.leading, y: edges.top, width: width, height: full.height - sheet - edges.top - 20)
            form = nil
        }
        return .init(cards: cards, form: form, sheet: sheet, scale: max(0.1, min(cards.height / page.height, cards.width * 0.72 / page.width)))
    }

    /// A closed iPhone Duo has its buttons down the side, and there the ring is one of them.
    private func hasBar(_ space: Space) -> Bool { space.hasSide && !isSpread(space) && space.tableFold == nil }

    /// What the page keeps clear of. In focus only the camera is left at the side, and the words begin below it.
    private func safe(_ space: Space) -> EdgeInsets {
        guard isFocused, space.hasSide else { return space.safe }
        return EdgeInsets(top: max(space.safe.top, (camera?.maxY ?? 0) - 8), leading: 0, bottom: space.safe.bottom, trailing: 0)
    }

    /// Standing on a table, the book is on the upper half and the controls on the lower.
    private func pageHeight(_ space: Space) -> CGFloat { space.tableFold?.minY ?? space.size.height }

    private func pageFrame(_ space: Space, _ look: PageLook) -> PageFrame {
        let columns = isSpread(space) ? 2 : 1, safe = safe(space)
        // The two pages meet at the middle of the screen, where it bends, so both sides get the same margin.
        let side = max(safe.leading, safe.trailing)
        let width = max(1, space.size.width)
        // foliate puts the same distance at the edges as between the pages.
        let extra: CGFloat = switch look.margins { case .narrow: -12; case .normal: 0; case .wide: 28 }
        let gap = columns == 2 ? max(72 + extra, (space.bookFold?.width ?? 0) + 48) : 30 + extra
        return PageFrame(
            top: safe.top + 20, bottom: space.tableFold == nil ? max(safe.bottom, 12) + 30 : 20,
            left: columns == 2 ? side : safe.leading, right: columns == 2 ? side : safe.trailing,
            columns: columns, gap: (gap / width * 1000).rounded() / 10
        )
    }

    /// Scrolling is one long page, however wide the screen is.
    private func isSpread(_ space: Space) -> Bool { space.isSpread && look.turning != .scroll }

    private func foot(_ position: ReaderPage.Position) -> String {
        switch look.foot {
        case .page: "\(position.page)"
        case .percent: position.fraction.formatted(.percent.precision(.fractionLength(0)).locale(.app))
        case .chapter: String(localized: "\(max(1, Int(clock.minutes(position.minutesInChapter).rounded()))) min left in the chapter")
        case .book: String(localized: "\(Pace.text(clock.minutes(position.minutesInBook))) left in the book")
        case .nothing: " "
        }
    }

    /// The chapter and the page number, as at the foot of a printed page.
    @ViewBuilder private func feet(_ space: Space) -> some View {
        if let position = page.position, page.isOpen, space.tableFold == nil {
            HStack(spacing: 0) {
                if isSpread(space) {
                    Text(position.chapter).lineLimit(1).padding(.horizontal, 40).frame(maxWidth: .infinity).opacity(0.55)
                }
                if page.resumes != nil { skipButton.frame(maxWidth: .infinity) } else if origin != nil { backButton.frame(maxWidth: .infinity) } else { Button {
                    let all = PageLook.Foot.allCases
                    look.foot = all[(all.firstIndex(of: look.foot)! + 1) % all.count]
                } label: {
                    Text(verbatim: foot(position)).padding(.horizontal, 24).frame(minWidth: 120, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint("Shows something else").frame(maxWidth: .infinity).opacity(0.55)
                .accessibilityAdjustableAction { way in page.turn(way == .increment ? "next" : "previous") } }
            }
            .font(.app(12, .caption)).monospacedDigit()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.leading, isSpread(space) ? 0 : safe(space).leading).padding(.trailing, isSpread(space) ? 0 : safe(space).trailing)
            .padding(.bottom, max(space.safe.bottom, 12) - 14)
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

    /// Everything within reach on the lower half, while the book stands by itself.
    private var desk: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                closeButton
                Spacer()
                if page.resumes != nil { skipButton } else if origin != nil { backButton }
                tools
            }
            Spacer()
            HStack(spacing: 24) {
                turnButton("Previous page", "chevron.left", "left")
                dial(.center)
                turnButton("Next page", "chevron.right", "right")
            }
            Spacer()
            Text(page.position?.chapter ?? "").font(.app(14, .subheadline)).lineLimit(1).opacity(0.6)
        }
        .padding(24)
    }

    private func turnButton(_ label: LocalizedStringKey, _ symbol: String, _ way: String) -> some View {
        Button { page.turn(way) } label: {
            Image(systemName: symbol).font(.system(size: 26, weight: .medium)).frame(maxWidth: .infinity, minHeight: 88, maxHeight: 140)
                .contentShape(.rect).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    private var closeButton: some View {
        RoundButton("Close the book", "xmark", action: close)
    }

    private func close() {
        save()
        dismiss()
    }

    private var hasContents: Bool { page.canBeSearched || !page.contents.isEmpty || !library.bookmarks(in: book).isEmpty || !library.lines(in: book).isEmpty }

    private var tools: some View {
        HStack(spacing: 10) {
            if hasContents { RoundButton("Contents", "list.bullet") { showsContents = true } }
            if !page.isFixed { RoundButton("Appearance", "textformat.size", action: showLooks) }
            if page.canBeSearched { ListenButton(aloud: aloud, start: readAloud).labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large) }
        }
    }

    /// To where one was before looking something up. Gone again when one reads on from the new place.
    private var backButton: some View {
        Button("Back to page \(origin?.page ?? 1)") {
            guard let origin else { return }
            self.origin = nil
            page.go(to: origin.location)
        }
        .font(.app(14, .subheadline)).fontWeight(.medium).monospacedDigit().lineLimit(1).buttonStyle(.glass)
    }

    /// Past the scene that is read again, to where one had come.
    private var skipButton: some View {
        Button("Skip to page \(page.resumes?.page ?? 1)") {
            guard let last = page.resumes else { return }
            page.isBack()
            hasJumped = true
            page.go(to: last.location)
        }
        .font(.app(14, .subheadline)).fontWeight(.medium).monospacedDigit().lineLimit(1).buttonStyle(.glass)
    }

    private var shownPage: Int {
        guard let position = page.position else { return 1 }
        return sliding.map { min(position.pages, Int($0 * Double(position.pages)) + 1) } ?? position.page
    }

    @ViewBuilder private func dial(_ anchor: UnitPoint) -> some View {
        if page.isOpen, let position = page.position {
            Dial(fraction: sliding ?? position.fraction, page: shownPage, pages: position.pages, anchor: anchor) { if mode != .look { show(mode == .reading ? .controls : .reading) } } turn: { sliding = $0 } release: {
                guard let to = sliding else { return }
                jump { page.seek(to) }
                // The ring stays where it was let go until the page has turned.
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    sliding = nil
                }
            }
        }
    }

    @ViewBuilder private var waiting: some View {
        if page.problem != nil {
            VStack(spacing: 16) {
                Text("The book couldn’t be opened")
                Button("Close the book") { dismiss() }.buttonStyle(.glass)
            }
        } else {
            OnItsWay { dismiss() }
        }
    }

    private func show(_ mode: Mode) { withAnimation(.spring(duration: 0.42, bounce: 0.18)) { self.mode = mode } }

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

    /// The book is open.
    private func arrive() {
        before = page.position.map { ($0.fraction, $0.isPastStory == true) }
        if !hasRead {
            hasRead = true
            show(.controls)
        }
        if let place = page.resumes, let recall = page.recall, recall.names?.isEmpty == false || !WayBack.lines(library.lines(in: book), before: place).isEmpty {
            returning = Return(place: place, recall: recall)
            page.isTold()
        }
        // It was opened somewhere else than it was left, and there is a way back.
        guard let old = library.left.removeValue(forKey: book.id), let place = old.place, let now = page.position else { return }
        origin = ReaderPage.Position(location: place, fraction: old.fraction, chapter: "", chapterId: "", text: "", page: min(now.pages, Int(old.fraction * Double(now.pages)) + 1), pages: now.pages, minutesInChapter: 0, minutesInBook: 0, atEnd: false, byLayout: false)
        turnsLeft = 5
    }

    private func listen() {
        clock.keep = { library.keep($0) }
        clock.go()
        page.onMiddle = { show(mode == .reading ? .controls : .reading) }
        page.onTurn = {
            hasJumped = false
            turnsLeft -= 1
            if turnsLeft < 0 { origin = nil }
            if mode == .controls { show(.reading) }
        }
        page.onEnd = { finish(hasMore: false) }
        page.onStep = { if mode == .controls { show(.reading) } }
        page.onNote = { footnote = $0 }
        page.onScript = { aloud.add($0, of: $1, from: $2) }
        aloud.onSentence = heard
        page.onJump = remember
        page.onUnderline = { library.add($0, in: book) }
        page.onLine = { place, onLeft in
            guard let line = library.lines(in: book).first(where: { $0.id == place }) else {
                let notes = library.lent(at: place, in: book)
                if !notes.isEmpty { borrowed = Borrowed(id: place, notes: notes) }
                return
            }
            withAnimation(.easeOut(duration: 0.25)) { opened = Opened(line: line, onLeft: onLeft) }
        }
        page.onSettle = {
            guard Lent.parts(of: $0) == nil else {
                return library.settleLent($0, at: $1, in: book)
            }
            library.settle($0, at: $1, chapter: $2, fraction: $3, in: book)
            page.setLines(placed)
            if Testing.clippings != nil, let place = placed.last { page.onLine(place, true) }
        }
        page.onLink = { openURL($0) }
        page.onPicture = { picture = Picture($0) }
        page.onMove = { position in
            library.setPages(position.pages, in: book)
            Testing.note("moved to \(position.page) of \(position.pages), layout: \(position.byLayout), \(position.location), mode \(mode)")
            // Folding the phone moves the text around, but the reader is still at the same place.
            guard !position.byLayout else { return }
            clock.turned(to: position, byHand: !isHandsFree && !aloud.isPlaying)
            let last = before, isPast = position.isPastStory == true
            before = (position.fraction, isPast)
            // Turned from the last page of the story to the notes after it. A voice goes on, and a jump isn't the end.
            if isPast, let last, !last.isPastStory, !hasJumped, origin == nil, !aloud.isOn, page.resumes == nil, position.fraction > last.fraction, (position.fraction - last.fraction) * Double(position.pages) < 4, library.place(in: book)?.isFinished != true {
                unsaved = position
                return finish(hasMore: true)
            }
            // Until one is back where one was, that is still the place in the book.
            if let last = page.resumes {
                guard position.fraction + 0.5 / Double(position.pages) >= last.fraction else { return }
                page.isBack()
            }
            if position.fraction > 0.85 { library.fetchNext(after: book) }
            unsaved = position
            saving?.cancel()
            saving = Task {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { save() }
            }
        }
    }

    private func finish(hasMore: Bool) {
        save()
        if library.place(in: book)?.isFinished != true { library.setFinished(true, book) }
        aloud.stop()
        (self.hasMore, isAtEnd) = (hasMore, true)
    }

    private func readAloud() {
        Task {
            aloud.start(title: book.title, author: book.author, cover: await Covers.shared.image(of: book, from: library), file: Library.file(of: book))
            page.readAloud()
            show(.reading)
        }
    }

    /// The page goes along with the voice. While the phone is locked it can't, and only the place is saved.
    private func heard(_ sentence: (ReadAloud.Spot, ReadAloud.Sentence)?) {
        let isAway = UIApplication.shared.applicationState == .background
        if let sentence {
            Testing.note("read aloud: \(sentence.0), \(sentence.1.text.prefix(60))")
            spoken = sentence
            if isAway {
                isBehind = true
                clock.heard()
            } else { page.follow(sentence.0) }
        } else {
            page.follow(nil)
        }
        guard isAway, let last = spoken?.sentence, sentence == nil || heardAt < .now - 60, last.fraction >= page.resumes?.fraction ?? 0 else { return }
        heardAt = .now
        let old = library.place(in: book)
        library.save(Place(place: last.place, fraction: last.fraction, isFinished: old?.isFinished == true, updatedAt: Date.now.timeIntervalSince1970 * 1000, again: old?.again), in: book)
        if sentence == nil { clock.stop() }
    }

    private func jump(_ go: () -> Void) {
        remember()
        go()
    }

    private func remember() {
        // Several jumps in a row, with few pages turned between them, lead back to where the reading was.
        if let last = page.resumes { origin = last } else if origin == nil || turnsLeft < 5 { origin = page.position }
        page.isBack()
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
        library.save(Place(place: position.location, fraction: position.fraction, isFinished: isFinished, updatedAt: Date.now.timeIntervalSince1970 * 1000, again: isFinished ? nil : old?.again), in: book)
    }
}

/// The page may be dark on a light phone. What Apple lays on top of it still looks like the rest of the phone.
struct LikePhone: ViewModifier {
    let system: ColorScheme
    func body(content: Content) -> some View { content.foregroundStyle(Color.ink).tint(.ink).environment(\.colorScheme, system) }
}

/// Apple's own field, where the book has words to find.
struct SearchField: ViewModifier {
    @Binding var words: String
    let isShown: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if isShown { content.searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search the book") } else { content }
    }
}

private struct ContentsView: View {
    let book: Book
    let page: ReaderPage
    let bookmarks: [Bookmark]
    let lines: [Underline]
    /// Goes to the place of a chapter, a bookmark or an underlined passage. True when it was searched for, and is to be pointed out.
    let choose: (String, Bool) -> Void
    let remove: ([String]) -> Void
    @State private var showsNotes = false
    @State private var words = ""
    private var wanted: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// One letter is in every line.
    private var isSearching: Bool { wanted.count > 1 }
    private var chapters: [Chapter] { page.contents }
    private var current: String? { page.position?.chapterId }

    private struct Entry: Identifiable { let id: Int; let chapter: Chapter; let depth: Int }
    private var entries: [Entry] {
        func flat(_ list: [Chapter], _ depth: Int) -> [(Chapter, Int)] { list.flatMap { [($0, depth)] + flat($0.items, depth + 1) } }
        return flat(chapters, 0).enumerated().map { Entry(id: $0, chapter: $1.0, depth: $1.1) }
    }

    var body: some View {
        NavigationStack {
            Group { if isSearching { FoundList(found: page.found, wanted: wanted) { choose($0, true) } } else if showsNotes || chapters.isEmpty { MarkList(bookmarks: bookmarks, lines: lines, choose: { choose($0, false) }, remove: remove) } else { all } }
                .toolbar {
                    if !chapters.isEmpty, !isSearching {
                        ToolbarItem(placement: .principal) {
                            Picker("Show", selection: $showsNotes) {
                                Text("Chapters").tag(false)
                                Text("Notes").tag(true)
                            }
                            .pickerStyle(.segmented).frame(width: 240)
                        }
                    }
                }
                .toolbar { if showsNotes || chapters.isEmpty, !lines.isEmpty, !isSearching { ToolbarItem(placement: .topBarTrailing) { ShareLink(item: notesText(of: book, lines), subject: Text(book.title)) } } }
                .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
                .modifier(SearchField(words: $words, isShown: page.canBeSearched))
                .task(id: wanted) {
                    // Not at every letter.
                    if isSearching { try? await Task.sleep(for: .milliseconds(300)) }
                    if !Task.isCancelled { page.find(isSearching ? wanted : "") }
                }
        }
        .presentationDetents([.medium, .large])
    }

    private var all: some View {
        ScrollViewReader { list in
            List(entries) { line in
                Button { choose(line.chapter.target, false) } label: {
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
            .listStyle(.plain).onPaper()
            .onAppear { if let line = entries.first(where: { $0.chapter.id == current }) { list.scrollTo(line.id, anchor: .center) } }
        }
    }
}

/// The book is on its way. Takes it long, one can leave again.
private struct OnItsWay: View {
    let close: () -> Void
    @State private var isLong = false

    var body: some View {
        ProgressView()
            .overlay(alignment: .top) { if isLong { RoundButton("Close the book", "xmark", action: close).fixedSize().offset(y: 56).transition(.opacity) } }
            .task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { withAnimation { isLong = true } }
            }
    }
}
