import AVFoundation
import SwiftUI

/// Makes a book of one on paper. The phone is held over it while the pages are turned; there is nothing to press.
struct ScanBookView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("scanSpeaks") private var isSpeaking = true

    private enum Sight { case waiting, open, denied, missing }
    @State private var sight = Sight.waiting
    @State private var desk = ScanDesk()
    @State private var camera = PageCamera()
    @State private var eye = CameraEye()
    /// The picture instead of a camera, in the test.
    @State private var picture: UIImage?
    @State private var isLit = false
    @State private var isDone = false
    /// How far the light has come over the lines that were just read, and how much of it is left.
    @State private var swept: CGFloat = 0
    @State private var shine = 0.0

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                sights
                if sight == .open { below.padding(16).frame(maxHeight: .infinity, alignment: .bottom) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                if sight == .open {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button(isLit ? "Turn off the light" : "Turn on the light", systemImage: isLit ? "flashlight.on.fill" : "flashlight.off.fill") { isLit.toggle() }
                        Button(isSpeaking ? "Turn off the voice" : "Turn on the voice", systemImage: isSpeaking ? "speaker.wave.2" : "speaker.slash") { isSpeaking.toggle() }
                    }
                }
            }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar).toolbarColorScheme(.dark, for: .navigationBar).navigationBarTitleDisplayMode(.inline)
        }
        .foregroundStyle(.white).tint(.white)
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .animation(.smooth(duration: 0.3), value: desk.step)
        .sensoryFeedback(.success, trigger: desk.taken) { $1 > $0 }
        .sensoryFeedback(.warning, trigger: desk.step) { if case .missed = $1 { true } else { false } }
        .onChange(of: isLit) { camera.light(isLit) }
        .onChange(of: desk.taken) { sweep() }
        .onAppear {
            Task { await Sound.shared.guide() }
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            camera.stop()
            Task { await Sound.shared.hush() }
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .task { await look() }
        .sheet(isPresented: $isDone, onDismiss: goOn) {
            ScanDone(desk: desk) { dismiss() }
        }
    }

    // MARK: What is seen

    @ViewBuilder private var sights: some View {
        switch sight {
        case .waiting: EmptyView()
        case .open:
            GeometryReader { proxy in
                Group {
                    if let picture {
                        Image(uiImage: picture).resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    } else {
                        CameraPreview(session: camera.session, eye: eye) { camera.turned($0) }
                    }
                }
                .overlay { marks(proxy.size) }
            }
            .ignoresSafeArea().accessibilityHidden(true)
        case .missing: Text("There is no camera")
        case .denied:
            VStack(spacing: 16) {
                Text("Orihon may not use the camera")
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.fontWeight(.semibold)
            }
        }
    }

    /// Light runs down over the lines that were read, so one sees that the whole page is there.
    private func marks(_ size: CGSize) -> some View {
        Sweep(lines: desk.lines.map { onScreen($0, size) }, swept: swept).fill(.black.opacity(0.24)).opacity(shine)
    }

    private func onScreen(_ points: [CGPoint], _ size: CGSize) -> [CGPoint] {
        guard let picture else { return eye.points(points) }
        let scale = max(size.width / picture.size.width, size.height / picture.size.height), width = picture.size.width * scale, height = picture.size.height * scale
        return points.map { CGPoint(x: $0.x * width - (width - size.width) / 2, y: $0.y * height - (height - size.height) / 2) }
    }

    private func sweep() {
        (swept, shine) = (reduceMotion ? 1 : 0, 1)
        withAnimation(.easeOut(duration: 0.55)) { swept = 1 }
        withAnimation(.easeIn(duration: 0.35).delay(0.75)) { shine = 0 }
    }

    // MARK: What is said

    private var below: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Text(words).font(.app(18, .headline)).fontWeight(.semibold).id(words.key).transition(.blurReplace)
                if let place { Text(place).font(.app(16)).monospacedDigit().opacity(0.6).contentTransition(.numericText()) }
            }
            .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
            .padding(.horizontal, 24).frame(minHeight: 60).glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .combine)
            if desk.step == .cover {
                Button("Skip") { desk.skipCover() }.font(.app(16)).fontWeight(.semibold).buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.extraLarge)
            } else if !desk.isEmpty {
                Button { isDone = true } label: { Image(systemName: "checkmark").font(.system(size: 19, weight: .semibold)).frame(width: 28, height: 28) }
                    .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.extraLarge).accessibilityLabel("Done")
            }
        }
        .frame(maxWidth: 520)
    }

    private var words: LocalizedStringResource {
        switch desk.step {
        case .cover: "Show the front of the book"
        case .open: "Open the book"
        case .next: "Next page"
        case .goOn: "Go on"
        case .closer: "Come a little closer"
        case .back: "Move back a little"
        case .blurred: "Hold still"
        case .missed(let pages): pages.count == 1 ? "A page is missing" : "Pages are missing"
        }
    }

    /// The page it has come to, or the ones to go back to.
    private var place: String? {
        if case .missed(let pages) = desk.step { return Self.span(pages) }
        return desk.book.last.map { "\($0)" }
    }

    static func span(_ pages: [Int]) -> String {
        guard let first = pages.first, let last = pages.last else { return "" }
        return first == last ? "\(first)" : "\(first)–\(last)"
    }

    // MARK: Looking

    private func look() async {
        if let url = Testing.pages { return await lookAtPictures(url) }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return sight = .denied }
        sight = await camera.start() ? .open : .missing
        for await frame in camera.frames {
            let seen = await PageReader.read(frame, wantsCover: desk.step == .cover)
            let isFinished = !isDone && desk.see(seen, isSpeaking: isSpeaking)
            camera.next(isDone: isFinished, isReadable: isFinished || seen.words.count > 20 && seen.sureness > 0.45)
        }
    }

    private func goOn() {
        guard Testing.pages == nil, sight == .open else { return }
        desk.resume()
        Task { _ = await camera.start() }
    }

    /// One picture after another, as when somebody turns the pages.
    private func lookAtPictures(_ url: URL) async {
        for number in 0... {
            guard let (data, answer) = try? await URLSession.shared.data(from: url.appending(path: "\(number)")), (answer as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data), let still = image.cgImage else { break }
            (picture, sight) = (image, .open)
            // The front is held there until it is seen, or somebody skips it.
            for _ in 0..<(number == 0 ? 8 : 1) {
                try? await Task.sleep(for: .seconds(1.5))
                let start = ContinuousClock.now, seen = await PageReader.read(PageSight(picture: .still(still), angle: 0), wantsCover: desk.step == .cover)
                if number == 0, desk.step != .cover { break }
                _ = desk.see(seen, isSpeaking: isSpeaking)
                Testing.note("page \(number): \(seen.words.count) words, sure \(seen.sureness), cover \(seen.cover != nil), \(seen.opening.sheets.count) pages \(seen.opening.sheets.map { $0.page.number ?? -1 }), \(ContinuousClock.now - start)")
            }
            try? await Task.sleep(for: .seconds(2))
        }
        if sight == .waiting { sight = .missing }
    }
}

/// The lines from the first to the last, one after another.
private nonisolated struct Sweep: Shape {
    let lines: [[CGPoint]]
    var swept: CGFloat
    var animatableData: CGFloat { get { swept } set { swept = newValue } }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, line) in lines.enumerated() where line.count == 4 {
            // The two pages at the same time would be over too soon to see.
            let start = CGFloat(index) / CGFloat(lines.count) * 0.7, part = min(1, max(0, (swept - start) / 0.3))
            guard part > 0 else { continue }
            path.move(to: line[0])
            path.addLine(to: Quad.between(line[0], line[1], part))
            path.addLine(to: Quad.between(line[3], line[2], part))
            path.addLine(to: line[3])
            path.closeSubpath()
        }
        return path
    }
}

/// The book before it goes on the shelf: its cover, its name, and whether all of it is there.
private struct ScanDone: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Bindable var desk: ScanDesk
    let close: () -> Void
    @State private var isAdding = false
    @State private var isDeleting = false
    @State private var problem: LocalizedStringResource?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 18) {
                        Button {
                            desk.scanCover()
                            dismiss()
                        } label: { front }
                            .buttonStyle(CoverButton()).accessibilityLabel(desk.cover == nil ? "Scan the cover" : "Scan the cover again")
                        VStack(spacing: 0) {
                            TextField("Title", text: $desk.title, axis: .vertical).accessibilityLabel("Title").accessibilityIdentifier("scanned title").font(.book(20)).lineLimit(3).frame(minHeight: 48)
                            Divider()
                            TextField("Author", text: $desk.author).accessibilityLabel("Author").textInputAutocapitalization(.words).frame(minHeight: 48)
                        }
                    }
                }
                Section {
                    LabeledContent("Pages") { Text(desk.book.leaves.count, format: .number.locale(.app)).monospacedDigit() }
                    if !desk.book.missing.isEmpty {
                        Button { dismiss() } label: {
                            LabeledContent("Missing") { Text(Self.spans(desk.book.missing)).monospacedDigit() }
                        }
                    }
                } footer: {
                    if let problem { Text(problem).modifier(Aside()) } else { Text("Only scan books you own, and only for yourself.").modifier(Aside()) }
                }
                Section { Button("Delete the scan", role: .destructive) { isDeleting = true } }
            }
            .onPaper(.surface)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Go on scanning", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    if isAdding { ProgressView() } else { Button("Add", systemImage: "checkmark", action: add).disabled(desk.title.trimmingCharacters(in: .whitespaces).isEmpty) }
                }
            }
            .navigationTitle("Scanned book").navigationBarTitleDisplayMode(.inline)
            .disabled(isAdding)
        }
        .foregroundStyle(Color.ink).tint(.ink)
        .interactiveDismissDisabled(isAdding)
        .confirmationDialog("Delete the scan?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                desk.clear()
                close()
            }
        }
    }

    @ViewBuilder private var front: some View {
        if let cover = desk.cover.flatMap(UIImage.init(data:)) {
            Image(uiImage: cover).resizable().scaledToFit().frame(width: 78).clipShape(.rect(cornerRadius: 6, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 6, y: 3)
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.button).frame(width: 78, height: 112).overlay { Image(systemName: "camera").foregroundStyle(Color.quiet) }
        }
    }

    /// "62–63, 80"
    private static func spans(_ pages: [Int]) -> String {
        var spans: [[Int]] = []
        for page in pages { if let last = spans.last?.last, last + 1 == page { spans[spans.count - 1].append(page) } else { spans.append([page]) } }
        return spans.map { ScanBookView.span($0) }.joined(separator: ", ")
    }

    private func add() {
        isAdding = true
        problem = nil
        Task {
            defer { isAdding = false }
            let file = desk.file
            do {
                try await library.add(await file.make(), named: file.name)
                desk.clear()
                close()
            } catch ServerError.status(409) {
                problem = "The book is already on the shelf"
            } catch ServerError.status(404) {
                problem = "Your server can’t receive books from the phone. Bogreol can"
            } catch ServerError.status(507) {
                problem = "There isn’t room for the book on the server"
            } catch ServerError.status(413) {
                problem = "The book is too large for the server"
            } catch {
                problem = "The server can’t be reached. The scan is kept on this phone"
            }
        }
    }
}
