import AVFoundation
import SwiftUI

/// Finds the page of a book on paper in the same book on the shelf. The phone is held over it, and that is all.
struct FindPageView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let found: (Peek) -> Void

    private enum Sight { case waiting, open, denied, missing }
    private enum Step { case ready, looking, back, absent, offline }
    @State private var sight = Sight.waiting
    @State private var step = Step.ready
    @State private var camera = PageCamera()
    @State private var eye = CameraEye()
    /// The picture instead of a camera, in the test.
    @State private var picture: UIImage?
    @State private var isLit = false
    @State private var isFound = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                sights
                if sight == .open {
                    Text(words).font(.app(18, .headline)).fontWeight(.semibold).id(words.key).transition(.blurReplace)
                        .multilineTextAlignment(.center).padding(.horizontal, 24).frame(minHeight: 60).glassEffect(.regular, in: .capsule)
                        .padding(16).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                if sight == .open {
                    ToolbarItem(placement: .topBarTrailing) { Button(isLit ? "Turn off the light" : "Turn on the light", systemImage: isLit ? "flashlight.on.fill" : "flashlight.off.fill") { isLit.toggle() } }
                }
            }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar).toolbarColorScheme(.dark, for: .navigationBar).navigationBarTitleDisplayMode(.inline)
        }
        .foregroundStyle(.white).tint(.white)
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .animation(.smooth(duration: 0.3), value: step)
        .sensoryFeedback(.success, trigger: isFound)
        .onChange(of: isLit) { camera.light(isLit) }
        .onDisappear { camera.stop() }
        .task { await look() }
    }

    @ViewBuilder private var sights: some View {
        switch sight {
        case .waiting: EmptyView()
        case .open:
            Group {
                if let picture {
                    GeometryReader { proxy in Image(uiImage: picture).resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped() }
                } else {
                    CameraPreview(session: camera.session, eye: eye) { camera.turned($0) }
                }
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

    private var words: LocalizedStringResource {
        switch step {
        case .ready: "Hold the phone over a page"
        case .looking: "Looking in your books"
        case .back: "Move back a little"
        case .absent: "This page isn’t in your books"
        case .offline: "The server can’t be reached"
        }
    }

    private func look() async {
        if let url = Testing.pages {
            guard let (data, _) = try? await URLSession.shared.data(from: url.appending(path: "1")), let image = UIImage(data: data), let still = image.cgImage else { return sight = .missing }
            (picture, sight) = (image, .open)
            try? await Task.sleep(for: .seconds(2))
            _ = await find(PageSight(picture: .still(still), angle: 0))
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return sight = .denied }
        sight = await camera.start() ? .open : .missing
        var misses = 0
        for await frame in camera.frames {
            let isReadable = await find(frame)
            if isFound || Task.isCancelled { return }
            misses = isReadable ? misses + 1 : 0
            // The same page isn't read for ever. It is looked at again when it is moved.
            camera.next(isDone: misses > 1 && step == .absent, isReadable: isReadable)
        }
    }

    /// False when there was nothing to read.
    private func find(_ frame: PageSight) async -> Bool {
        let seen = await PageReader.read(frame, wantsCover: false)
        guard seen.words.count > 20, seen.sureness > 0.45, var finder = PageFinder(seen.opening) else {
            step = seen.opening.isCut ? .back : .ready
            return false
        }
        if step != .absent { step = .looking }
        for (index, phrase) in finder.phrases.enumerated() {
            guard let books = await library.booksSaying(phrase) else {
                step = .offline
                // It may be back in a moment.
                try? await Task.sleep(for: .seconds(2))
                return true
            }
            if Task.isCancelled { return true }
            if let spot = finder.see(books, for: index), show(spot) { return true }
        }
        if let only = finder.only, show(only) { return true }
        step = .absent
        return true
    }

    private func show(_ spot: Peek.Spot) -> Bool {
        guard let book = library.book(spot.book), book.isReadable else { return false }
        isFound = true
        found(Peek(book: book, words: spot.place))
        dismiss()
        return true
    }
}
