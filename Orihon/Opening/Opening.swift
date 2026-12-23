import AVFoundation
import SwiftUI

/// The book from the icon lies there when the app opens. It is raised, its cover is turned, and its blank page becomes the app.
struct Opening: ViewModifier {
    /// From 0 to 1.
    @State private var time = Testing.opening ?? 0
    @State private var isOver = Testing.showsWidgets
    @State private var sound: AVAudioPlayer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if !isOver {
                GeometryReader { proxy in OpeningBook(time: time, size: proxy.size) }
                    .ignoresSafeArea()
                    // What lies below can already be used.
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .task { await play() }
            }
        }
    }

    private func play() async {
        guard Testing.opening == nil else { return }
        // Long enough to see that it is the book from the icon.
        try? await Task.sleep(for: .milliseconds(150))
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.4)) { isOver = true }
            return
        }
        rustle()
        withAnimation(.linear(duration: 1.9)) { time = 1 } completion: { (isOver, sound) = (true, nil) }
    }

    /// Paper, very quietly. It obeys the phone's silent mode, and says nothing at all when something else is playing.
    private func rustle() {
        let session = AVAudioSession.sharedInstance()
        guard !session.isOtherAudioPlaying, let file = Bundle.main.url(forResource: "paper", withExtension: "m4a") else { return }
        try? session.setCategory(.ambient)
        sound = try? AVAudioPlayer(contentsOf: file)
        sound?.volume = 0.4
        sound?.play()
    }
}

/// The book at one moment of its opening. Each of its faces is put in its place in space by itself: views inside a turned view would be flattened.
private struct OpeningBook: View, Animatable {
    var time: Double
    let size: CGSize

    nonisolated var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    private static let paper = Color(light: 0xFFFFFF, dark: 0x2B2B2B)
    private static let cloth = LinearGradient(stops: [.init(color: Color(hex: 0x1A1A1A), location: 0), .init(color: Color(hex: 0x2D2D2D), location: 0.05), .init(color: Color(hex: 0x151515), location: 0.08), .init(color: Color(hex: 0x282828), location: 0.11), .init(color: Color(hex: 0x242424), location: 1)], startPoint: .leading, endPoint: .trailing)

    var body: some View {
        let width = min(size.width * 0.56, size.height * 0.42), height = width * 1.4, depth = width * 0.085, rim = width * 0.025
        // How much it still lies as in the icon, and how close it has come.
        let lying = 1 - ease(0.12, 0.68), near = ease(0.46, 1)
        let scale = 1 + (max(size.width / width, size.height / height) * 1.12 - 1) * near
        let camera = Turn.all([.z(-20 * lying), .x(50 * lying), .seen(from: 1300), .scaled(scale), .moved(size.width / 2, size.height / 2)])
        let left = -width / 2, top = -height / 2
        let pages = CGSize(width: width - rim, height: height - rim * 2), board = CGSize(width: width, height: height)
        let turned = 176 * ease(0.14, 0.8)
        let edges = UnevenRoundedRectangle(topLeadingRadius: width * 0.027, bottomLeadingRadius: width * 0.027, bottomTrailingRadius: width * 0.045, topTrailingRadius: width * 0.045, style: .continuous)

        ZStack(alignment: .topLeading) {
            Color.page
            face(board, [.moved(left, top, -2)], camera) { edges.fill(.black).blur(radius: width * 0.06).opacity(0.38 * (1 - near)) }
            face(board, [.moved(left, top)], camera) { edges.fill(Self.cloth) }
            face(CGSize(width: pages.width, height: depth), [.x(90), .moved(left, top + height - rim)], camera) { PaperEdge(isUpright: false) }
            face(CGSize(width: depth, height: pages.height), [.y(-90), .moved(left + width - rim, top + rim)], camera) { PaperEdge(isUpright: true) }
            if lying > 0 { face(CGSize(width: depth, height: height), [.y(-90), .moved(left, top)], camera) { Color(hex: 0x1D1D1D) } }
            face(pages, [.moved(left, top + rim, depth)], camera) {
                Self.paper.overlay { LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.05)], startPoint: .leading, endPoint: .trailing).opacity(1 - ease(0.2, 0.75)) }
            }
            face(CGSize(width: width * 0.055, height: width * 0.17), [.x(-70 * lying), .moved(left + width * 0.6, top + height - rim, depth * 0.95)], camera) { Image(.ribbon).resizable() }
            if turned < 90 {
                leaf(2, pages, Turn.all([.moved(left, top + rim, depth + 0.5), camera]))
                leaf(1, pages, Turn.all([.moved(left, top + rim, depth + 0.5), camera]))
            }
            face(board, [.y(-turned), .moved(left, top, depth + 1)], camera) {
                ZStack {
                    edges.fill(Self.cloth)
                    // Its other side, once it has come past the middle.
                    if turned > 90 { Self.paper.overlay(Color.black.opacity(0.06)).padding(rim) }
                }
                .brightness(0.06 * sin(turned * .pi / 180))
            }
            if turned >= 90 {
                leaf(1, pages, Turn.all([.moved(left, top + rim, depth + 0.5), camera]))
                leaf(2, pages, Turn.all([.moved(left, top + rim, depth + 0.5), camera]))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
        .opacity(1 - ease(0.8, 1))
    }

    /// A leaf that is drawn along by the cover, a little behind it.
    @ViewBuilder private func leaf(_ number: Double, _ size: CGSize, _ place: Turn) -> some View {
        let angle = 172 * ease(0.2 + 0.07 * number, 0.84 + 0.05 * number) - 2 * number
        if angle > 0 {
            face(size, [.y(-angle)], place) {
                Self.paper.overlay { LinearGradient(colors: [.black.opacity(0.3), .black.opacity(0.03)], startPoint: .leading, endPoint: .trailing).opacity(sin(angle * .pi / 180)) }
            }
        }
    }

    private func face(_ size: CGSize, _ steps: [Turn], _ camera: Turn, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: size.width, height: size.height).projectionEffect(ProjectionTransform(Turn.all(steps + [camera]).matrix))
    }

    /// Slowly off and slowly to rest, between two moments.
    private func ease(_ from: Double, _ to: Double) -> Double {
        let x = min(1, max(0, (time - from) / (to - from)))
        return x * x * x * (x * (6 * x - 15) + 10)
    }
}

/// The ends of the pages, seen from the side.
private struct PaperEdge: View {
    let isUpright: Bool

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0xF0F0F0)))
            for x in stride(from: 0, to: isUpright ? size.width : size.height, by: 2) {
                context.fill(Path(isUpright ? CGRect(x: x, y: 0, width: 0.8, height: size.height) : CGRect(x: 0, y: x, width: size.width, height: 0.8)), with: .color(Color(hex: 0xC9C9C9)))
            }
        }
    }
}

/// A move or a turn in space. Angles are in degrees.
private struct Turn {
    var matrix: CATransform3D

    static func x(_ angle: Double) -> Turn { Turn(matrix: CATransform3DMakeRotation(angle * .pi / 180, 1, 0, 0)) }
    static func y(_ angle: Double) -> Turn { Turn(matrix: CATransform3DMakeRotation(angle * .pi / 180, 0, 1, 0)) }
    static func z(_ angle: Double) -> Turn { Turn(matrix: CATransform3DMakeRotation(angle * .pi / 180, 0, 0, 1)) }
    static func moved(_ x: Double, _ y: Double, _ z: Double = 0) -> Turn { Turn(matrix: CATransform3DMakeTranslation(x, y, z)) }
    static func scaled(_ scale: Double) -> Turn { Turn(matrix: CATransform3DMakeScale(scale, scale, 1)) }
    static func seen(from distance: Double) -> Turn {
        var matrix = CATransform3DIdentity
        matrix.m34 = -1 / distance
        return Turn(matrix: matrix)
    }
    static func all(_ steps: [Turn]) -> Turn { Turn(matrix: steps.reduce(CATransform3DIdentity) { CATransform3DConcat($0, $1.matrix) }) }
}
