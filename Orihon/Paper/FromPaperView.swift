import AVFoundation
import SwiftUI

/// A page of a book on paper: photographed, and underlined with a finger. Only the words are kept, never the picture.
struct FromPaperView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// The book the last words were from.
    @AppStorage("paperBook") private var bookId = ""
    @State private var capture = Capture()
    private enum Sight { case waiting, open, denied, missing }
    @State private var sight = Sight.waiting
    @State private var angle = 90.0
    @State private var isTaking = false

    @State private var picture: UIImage?
    /// Nil while the words are being found.
    @State private var page: PrintedPage?
    @State private var first: Int?
    @State private var chosen: ClosedRange<Int>?
    @State private var kept: [ClosedRange<Int>] = []
    @State private var isChoosingBook = false

    /// The book to begin with, when it was opened from one.
    var start: Book?

    private var book: Book? { library.book(bookId).flatMap { $0.isPaper ? $0 : nil } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let picture { photograph(picture) } else { viewfinder }
            VStack {
                HStack {
                    RoundButton("Close", "xmark") { dismiss() }
                    Spacer()
                    if picture != nil { RoundButton("Another page", "camera", action: again) }
                }
                Spacer()
                Group { if picture == nil { shutter } else { below } }.frame(minHeight: 84)
            }
            .padding(16)
        }
        .foregroundStyle(.white).tint(.white)
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .onAppear { if let start { bookId = start.id } }
        .task { await open() }
        .onDisappear { capture.stop() }
        .sheet(isPresented: $isChoosingBook) {
            PaperBooks(chosen: book?.id) { id in
                bookId = id
                isChoosingBook = false
                keep()
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
        .sensoryFeedback(.success, trigger: kept.count) { $1 > $0 }
    }

    // MARK: The camera

    @ViewBuilder private var viewfinder: some View {
        switch sight {
        case .waiting: EmptyView()
        case .open: CameraPreview(session: capture.session) { angle = $0 }.ignoresSafeArea().accessibilityHidden(true)
        case .missing: Text("There is no camera")
        case .denied:
            VStack(spacing: 16) {
                Text("Orihon may not use the camera")
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.fontWeight(.semibold)
            }
        }
    }

    @ViewBuilder private var shutter: some View {
        if sight == .open {
            Button(action: take) {
                Circle().fill(.white).frame(width: 62, height: 62).padding(5).overlay { Circle().strokeBorder(.white, lineWidth: 3) }.opacity(isTaking ? 0.4 : 1).contentShape(.circle)
            }
            .buttonStyle(.plain).disabled(isTaking).accessibilityLabel("Take the picture")
        }
    }

    private func open() async {
        guard picture == nil else { return }
        if let url = Testing.page, let (data, _) = try? await URLSession.shared.data(from: url) { return show(data) }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            sight = .denied
            return
        }
        sight = await capture.start() ? .open : .missing
    }

    private func take() {
        isTaking = true
        Task {
            defer { isTaking = false }
            if let data = await capture.take(angle: angle) { show(data) }
        }
    }

    private func again() {
        (picture, page, chosen, kept) = (nil, nil, nil, [])
        Task { await open() }
    }

    /// Upright and no larger than the words need, so what is shown and what is read are the same picture.
    private func show(_ data: Data) {
        guard let photo = UIImage(data: data), photo.size.width > 0, photo.size.height > 0 else { return }
        capture.stop()
        let scale = min(1, 3000 / max(photo.size.width, photo.size.height)), size = CGSize(width: (photo.size.width * scale).rounded(), height: (photo.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { _ in photo.draw(in: CGRect(origin: .zero, size: size)) }
        picture = UIImage(data: upright)
        Task { page = await PrintedPage.read(upright) }
    }

    // MARK: The page

    private func photograph(_ picture: UIImage) -> some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / picture.size.width, proxy.size.height / picture.size.height)
            let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
            Image(uiImage: picture).resizable()
                .overlay { if let page { lines(on: page) } }
                .frame(width: size.width, height: size.height)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    guard let page else { return }
                    func word(_ point: CGPoint) -> Int? { page.word(at: CGPoint(x: point.x / size.width, y: point.y / size.height)) }
                    guard let start = first ?? word(value.startLocation), let now = word(value.location) else { return }
                    first = start
                    chosen = min(start, now)...max(start, now)
                }.onEnded { _ in first = nil })
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                .accessibilityElement().accessibilityLabel(page.map { $0.text($0.words.indices) } ?? "")
        }
        .padding(.top, 68).padding(.bottom, 108)
    }

    private func lines(on page: PrintedPage) -> some View {
        Canvas { context, size in
            for range in kept + (chosen.map { [$0] } ?? []) {
                for (_, words) in Dictionary(grouping: page.words[range], by: \.line) {
                    guard let first = words.first, let last = words.last else { continue }
                    var path = Path()
                    path.move(to: CGPoint(x: first.start.x * size.width, y: first.start.y * size.height + 1))
                    path.addLine(to: CGPoint(x: last.end.x * size.width, y: last.end.y * size.height + 1))
                    context.stroke(path, with: .color(.ribbon), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// What to do now, and then what is underlined and where it is kept.
    @ViewBuilder private var below: some View {
        if let page {
            if page.words.isEmpty {
                Text("No words were found")
            } else if chosen != nil {
                HStack(spacing: 16) {
                    Button { isChoosingBook = true } label: {
                        HStack(spacing: 6) {
                            if let book { Text(book.title).font(.book(17)) } else { Text("Which book?") }
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).opacity(0.6)
                        }
                        .lineLimit(1).frame(minHeight: 48).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button("Save", action: keep).buttonStyle(StrongButton())
                }
                .frame(maxWidth: 520).padding(.horizontal, 8)
            } else {
                Text("Draw over the words").opacity(0.7)
            }
        } else {
            ProgressView()
        }
    }

    private func keep() {
        guard let page, let range = chosen else { return }
        guard let book else {
            isChoosingBook = true
            return
        }
        let now = Date.now.timeIntervalSince1970 * 1000
        library.add(Underline(
            place: "paper:\(UUID().uuidString)", text: page.text(range.lowerBound..<range.upperBound + 1), before: String(page.text(max(0, range.lowerBound - 80)..<range.lowerBound).suffix(400)),
            after: String(page.text(range.upperBound + 1..<min(page.words.count, range.upperBound + 81)).prefix(400)), chapter: "", fraction: now, madeAt: now
        ), in: book)
        kept.append(range)
        chosen = nil
    }
}

/// The books on paper, and a new one.
private struct PaperBooks: View {
    @Environment(Library.self) private var library
    let chosen: Book.ID?
    let choose: (Book.ID) -> Void
    @State private var title = ""
    @State private var author = ""

    var body: some View {
        NavigationStack {
            Form {
                let books = library.books.filter(\.isPaper)
                if !books.isEmpty {
                    Section {
                        ForEach(books) { book in
                            Button { choose(book.id) } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(book.title).font(.book(18))
                                        if !book.author.isEmpty { Text(book.author).font(.app(14, .subheadline)).foregroundStyle(Color.quiet) }
                                    }
                                    Spacer(minLength: 0)
                                    if book.id == chosen { Image(systemName: "checkmark").fontWeight(.semibold) }
                                }
                                .contentShape(.rect)
                            }
                            .accessibilityAddTraits(book.id == chosen ? .isSelected : [])
                        }
                    }
                }
                Section {
                    TextField("Title", text: $title).submitLabel(.next)
                    TextField("Author", text: $author).textInputAutocapitalization(.words).submitLabel(.done).onSubmit(add)
                    Button("New book", action: add).fontWeight(.medium).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onPaper(.surface)
            .navigationTitle("Which book?").navigationBarTitleDisplayMode(.inline)
        }
        .foregroundStyle(Color.ink).tint(.ink)
        .presentationDetents([.medium, .large])
    }

    private func add() {
        let title = title.trimmingCharacters(in: .whitespaces)
        if !title.isEmpty { choose(library.addPaperBook(title: title, author: author.trimmingCharacters(in: .whitespaces))) }
    }
}
