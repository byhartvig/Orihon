import AVFoundation
import SwiftUI

/// Signs in with the code a Bogreol shows on the web. The frame finds the code, takes hold of it, and becomes a tick.
struct ScanView: View {
    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let space: Space
    let close: () -> Void
    let done: () -> Void

    private enum Sight { case waiting, open, denied, missing }
    @State private var sight = Sight.waiting
    private enum Step { case looking, asking, done }
    @State private var step = Step.looking
    @State private var camera = CodeCamera()
    @State private var eye = CameraEye()
    /// The picture instead of a camera, in the test.
    @State private var picture: UIImage?
    @State private var code: Quad?
    @State private var losing: Task<Void, Never>?
    @State private var problem: LocalizedStringResource?
    /// Codes that didn't work. They aren't tried again as long as they are held up.
    @State private var tried: Set<String> = []

    var body: some View {
        let quad = code ?? Quad(rest)
        ZStack {
            Color.black
            sights
            if sight == .open {
                Around(quad: quad).fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
                Brackets(quad: quad).stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    // It breathes while it looks.
                    .phaseAnimator(code == nil && !reduceMotion ? [1, 1.035] : [1]) { $0.scaleEffect($1, anchor: UnitPoint(x: rest.midX / max(1, space.size.width), y: rest.midY / max(1, space.size.height))) } animation: { _ in .easeInOut(duration: 1.3) }
                    .accessibilityHidden(true)
                answer.position(quad.middle)
                hint.position(x: rest.midX, y: min(max(quad.bottom, rest.maxY) + 56, space.size.height - max(space.safe.bottom, 16) - 28))
            }
            RoundButton("Close", "xmark", action: close)
                .padding(.leading, max(16, space.safe.leading)).padding(.top, max(16, space.safe.top))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: space.size.width, height: space.size.height)
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.32), value: code)
        .animation(.smooth(duration: 0.3), value: step)
        .animation(.smooth(duration: 0.3), value: problem)
        .foregroundStyle(.white).tint(.white)
        .environment(\.colorScheme, .dark)
        .task { await look() }
        .onDisappear { camera.stop() }
        .sensoryFeedback(.impact(weight: .medium), trigger: step) { $1 == .asking }
        .sensoryFeedback(.success, trigger: step) { $1 == .done }
        .sensoryFeedback(.error, trigger: problem) { $1 != nil }
    }

    /// Where the frame waits. In an open book on the right page, so it isn't over the bend.
    private var rest: CGRect {
        let side = min(260, min(space.size.width, space.size.height) * 0.56)
        let middle = CGPoint(x: space.size.width * (space.isSpread ? 0.75 : 0.5), y: space.tableFold.map { $0.minY / 2 } ?? space.size.height * 0.44)
        return CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
    }

    @ViewBuilder private var sights: some View {
        switch sight {
        case .waiting: EmptyView()
        case .open:
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill().frame(width: space.size.width, height: space.size.height).clipped().accessibilityHidden(true)
            } else {
                CameraPreview(session: camera.session, eye: eye) { _ in }.accessibilityHidden(true)
            }
        case .missing: Text("There is no camera")
        case .denied:
            VStack(spacing: 16) {
                Text("Orihon may not use the camera")
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.fontWeight(.semibold)
            }
        }
    }

    /// In the middle of the frame once it holds a code.
    private var answer: some View {
        ZStack {
            if step == .asking { ProgressView().controlSize(.large) }
            Image(systemName: "checkmark").font(.system(size: 38, weight: .semibold)).symbolEffect(.drawOn, isActive: step != .done)
        }
        .frame(width: 92, height: 92)
        .glassEffect(.regular, in: .circle)
        .scaleEffect(step == .looking ? 0.4 : 1).opacity(step == .looking ? 0 : 1)
        .accessibilityElement().accessibilityLabel(step == .done ? "Signed in" : "Signing in").accessibilityHidden(step == .looking)
    }

    private var hint: some View {
        Group { if let problem { Text(problem) } else { Text("On the web, choose Sign in on your phone") } }
            .font(.app(15, .subheadline)).fontWeight(.medium).multilineTextAlignment(.center)
            .id(problem?.key).transition(.blurReplace)
            .padding(.horizontal, 20).padding(.vertical, 12).glassEffect(.regular, in: .capsule)
            .frame(maxWidth: space.isSpread ? space.size.width / 2 - 48 : space.size.width - 48)
            .opacity(step == .looking ? 1 : 0)
    }

    // MARK: Looking

    private func look() async {
        if let url = Testing.code {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = UIImage(data: data) else { return sight = .missing }
            (picture, sight) = (image, .open)
            try? await Task.sleep(for: .seconds(4))
            guard let seen = CodeCamera.code(in: image) else { return problem = "There is no camera" }
            // The picture fills the screen, and what doesn't fit is outside it.
            let scale = max(space.size.width / image.size.width, space.size.height / image.size.height), size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            return saw(seen.text, seen.corners.map { CGPoint(x: $0.x * size.width - (size.width - space.size.width) / 2, y: $0.y * size.height - (size.height - space.size.height) / 2) })
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return sight = .denied }
        sight = await camera.start() ? .open : .missing
        for await seen in camera.codes { saw(seen.text, eye.points(seen.corners)) }
    }

    private func saw(_ text: String, _ corners: [CGPoint]) {
        guard step != .done, corners.count == 4 else { return }
        code = Quad(around: corners)
        losing?.cancel()
        // The frame goes back when the code is gone again.
        if picture == nil {
            losing = Task {
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled, step == .looking { code = nil }
            }
        }
        guard step == .looking, !tried.contains(text) else { return }
        guard let link = SignInLink(text) else {
            tried.insert(text)
            problem = "That isn’t a code from Bogreol"
            return
        }
        problem = nil
        step = .asking
        Task { await signIn(link, text) }
    }

    private func signIn(_ link: SignInLink, _ text: String) async {
        do {
            // Long enough to see that the code was found.
            async let pause: Void? = try? Task.sleep(for: .milliseconds(500))
            let login = try await Server.signIn(link)
            _ = await pause
            step = .done
            try? await Task.sleep(for: .milliseconds(1100))
            camera.stop()
            await library.enter(login)
            done()
        } catch {
            tried.insert(text)
            step = .looking
            switch error {
            case ServerError.wrongLogin: problem = "The code has expired. Make a new one"
            case ServerError.status(429): problem = "Too many attempts. Try again in a few minutes"
            case ServerError.notAServer: problem = "The server doesn’t know the code"
            default:
                problem = "The server can’t be reached"
                // It may be the network, and then the same code can be tried again.
                try? await Task.sleep(for: .seconds(3))
                tried.remove(text)
            }
        }
    }
}

/// Opens as an iris from the button that was pressed.
struct Iris: ViewModifier {
    let open: CGFloat
    let from: UnitPoint
    func body(content: Content) -> some View { content.clipShape(IrisShape(open: open, from: from)) }
}

private nonisolated struct IrisShape: Shape {
    var open: CGFloat
    let from: UnitPoint
    var animatableData: CGFloat { get { open } set { open = newValue } }

    func path(in rect: CGRect) -> Path {
        let middle = CGPoint(x: rect.width * from.x, y: rect.height * from.y)
        let radius = hypot(max(middle.x, rect.width - middle.x), max(middle.y, rect.height - middle.y)) * open
        return Path(ellipseIn: CGRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2))
    }
}
