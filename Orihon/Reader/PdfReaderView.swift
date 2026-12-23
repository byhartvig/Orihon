import PDFKit
import SwiftUI

/// A pdf, shown by Apple's own PDFKit. Its pages can't be set anew, so there are no other looks to choose here.
struct PdfReaderView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let book: Book
    @State private var paper = PdfPaper()
    @State private var clock: ReadingClock
    @State private var showsControls = false
    @State private var showsContents = false
    @State private var sliding: Double?
    /// The end only counts when it was read to, not when it was jumped to.
    @State private var hasJumped = false
    @State private var saving: Task<Void, Never>?

    init(book: Book) {
        self.book = book
        _clock = State(initialValue: ReadingClock(book: book.id))
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color.table.ignoresSafeArea()
                PdfPages(paper: paper).ignoresSafeArea(edges: showsControls ? [] : .bottom)
                if paper.isMissing { ContentUnavailableView("The book couldn’t be opened", systemImage: "doc") }
                if showsControls, paper.count > 0 { ring.padding(16).transition(.scale(scale: 0.6).combined(with: .opacity)) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close the book", systemImage: "xmark") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !paper.contents.isEmpty { Button("Contents", systemImage: "list.bullet") { showsContents = true } }
                    Button("Search the book", systemImage: "magnifyingglass") { paper.view.findInteraction.presentFindNavigator(showingReplace: false) }
                }
            }
            .toolbarVisibility(showsControls || paper.isMissing ? .visible : .hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
        }
        .statusBarHidden(!showsControls)
        .persistentSystemOverlays(showsControls ? .automatic : .hidden)
        .sheet(isPresented: $showsContents) { contents }
        .onAppear {
            clock.keep = { library.keep($0) }
            clock.go()
            paper.onTap = { withAnimation(.smooth(duration: 0.3)) { showsControls.toggle() } }
            let place = library.place(in: book)
            paper.open(Library.file(of: book), at: place?.place.flatMap(Int.init), or: place?.fraction ?? 0)
            if paper.count > 0 { library.setPages(paper.count, in: book) }
        }
        .onChange(of: paper.page) { old, page in
            guard old > 0, page > 0 else { return }
            clock.turned(to: fraction, pages: paper.count)
            if abs(page - old) > 1 { hasJumped = true } else if page < paper.count { hasJumped = false }
            saving?.cancel()
            saving = Task {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { save() }
            }
        }
        .onChange(of: phase) {
            if phase == .active { clock.go() } else {
                save()
                clock.stop()
            }
        }
        .onDisappear {
            save()
            clock.stop()
        }
    }

    private var fraction: Double { paper.count == 0 ? 0 : Double(paper.page) / Double(paper.count) }

    private var ring: some View {
        let shown = sliding.map { min(paper.count, max(1, Int(($0 * Double(paper.count)).rounded()))) } ?? paper.page
        return Dial(fraction: sliding ?? fraction, page: shown, pages: paper.count, anchor: .bottomTrailing) { withAnimation { showsControls = false } } turn: { sliding = $0 } release: {
            // VoiceOver turns and lets go at once, before `shown` is worked out again.
            guard let to = sliding else { return }
            hasJumped = true
            paper.go(to: Int((to * Double(paper.count)).rounded()))
            sliding = nil
        }
    }

    private var contents: some View {
        NavigationStack {
            List(paper.contents) { line in
                Button {
                    showsContents = false
                    hasJumped = true
                    paper.go(to: line.page)
                } label: {
                    HStack {
                        Text(line.label).font(.book(16)).fontWeight(line.id == paper.chapter ? .bold : .regular)
                        Spacer(minLength: 12)
                        Text(verbatim: "\(line.page)").font(.app(14, .subheadline)).foregroundStyle(Color.quiet).monospacedDigit()
                    }
                    .padding(.leading, CGFloat(min(line.depth, 3)) * 18).contentShape(.rect)
                }
                .buttonStyle(.plain).listRowSeparator(.hidden).listRowBackground(Color.clear)
                .accessibilityAddTraits(line.id == paper.chapter ? .isSelected : [])
            }
            .listStyle(.plain).onPaper()
            .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        saving?.cancel()
        // As a number, counted from 1, as Bogreol's web page and Audiobookshelf do.
        let place = "\(paper.page)", old = library.place(in: book)
        guard paper.page > 0, old?.place != place else { return }
        let isFinished = old?.isFinished == true || paper.page == paper.count && !hasJumped
        library.save(Place(place: place, fraction: fraction, isFinished: isFinished, updatedAt: Date.now.timeIntervalSince1970 * 1000), in: book)
    }
}

/// The pdf that is open, and the page one is on.
@Observable
final class PdfPaper {
    struct Line: Identifiable { let id: Int; let label: String; let page: Int; let depth: Int }
    @ObservationIgnored let view = PdfPageView()
    /// Counted from 1. 0 until it is open.
    private(set) var page = 0
    private(set) var count = 0
    private(set) var contents: [Line] = []
    private(set) var isMissing = false
    @ObservationIgnored private var isLaidOut = false
    @ObservationIgnored var onTap: () -> Void = {}

    /// The last heading at or before this page.
    var chapter: Int? { contents.last { $0.page <= page }?.id }

    func open(_ file: URL, at place: Int?, or fraction: Double) {
        guard count == 0 else { return }
        guard let document = PDFDocument(url: file), document.pageCount > 0 else { return isMissing = true }
        view.displayMode = .singlePage
        view.displayDirection = .horizontal
        view.usePageViewController(true)
        view.pageShadowsEnabled = false
        view.backgroundColor = .clear
        view.isFindInteractionEnabled = true
        view.onKey = { [weak self] key in
            guard let self else { return }
            switch key {
            case .controls: onTap()
            case .right, .next: go(to: page + 1)
            case .left, .previous: go(to: page - 1)
            }
        }
        view.document = document
        view.autoScales = true
        count = document.pageCount
        contents = lines(document.outlineRoot, 0, document).enumerated().map { Line(id: $0, label: $1.0, page: $1.1, depth: $1.2) }
        go(to: place ?? Int((fraction * Double(count)).rounded()))
        page = max(1, min(count, place ?? Int((fraction * Double(count)).rounded())))
        // Before PDFKit has laid the pages out it may begin at the first of them, and that must not count as turning back to it.
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            go(to: page)
            try? await Task.sleep(for: .milliseconds(200))
            isLaidOut = true
            view.becomeFirstResponder()
            turned()
        }
    }

    private func lines(_ outline: PDFOutline?, _ depth: Int, _ document: PDFDocument) -> [(String, Int, Int)] {
        guard let outline else { return [] }
        return (0..<outline.numberOfChildren).flatMap { index -> [(String, Int, Int)] in
            guard let child = outline.child(at: index) else { return [] }
            let below = lines(child, depth + 1, document)
            guard let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty, let page = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page else { return below }
            return [(label, document.index(for: page) + 1, depth)] + below
        }
    }

    func go(to page: Int) {
        if let page = view.document?.page(at: max(1, min(count, page)) - 1) { view.go(to: page) }
    }

    func turned() {
        guard isLaidOut, let document = view.document, let shown = view.currentPage else { return }
        let now = document.index(for: shown) + 1
        if now != page { page = now }
    }
}

final class PdfPageView: PDFView {
    var onKey: (PageKey) -> Void = { _ in }
    override var canBecomeFirstResponder: Bool { true }
    override var keyCommands: [UIKeyCommand]? { (super.keyCommands ?? []) + PageKey.commands(#selector(pressed)) }
    @objc private func pressed(_ command: UIKeyCommand) { if let key = PageKey(command) { onKey(key) } }
}

private struct PdfPages: UIViewRepresentable {
    let paper: PdfPaper

    func makeUIView(context: Context) -> PDFView {
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        paper.view.addGestureRecognizer(tap)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.turned), name: .PDFViewPageChanged, object: paper.view)
        return paper.view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(paper: paper) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let paper: PdfPaper
        init(paper: PdfPaper) { self.paper = paper }
        @objc func tapped() { paper.onTap() }
        @objc func turned() { paper.turned() }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
