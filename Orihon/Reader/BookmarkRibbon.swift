import SwiftUI
import UIKit

/// The ribbon at the top of the page. Pulled down it marks the page; pushed up again it doesn't.
struct BookmarkRibbon: UIViewRepresentable {
    static let size = CGSize(width: 160, height: 250)

    let isMarked: Bool
    let isAway: Bool
    let tip: Double
    let long: Double
    let width: Double
    /// How far into the book the page is. When it changes, a page was turned, and that moves the air.
    let fraction: Double
    let change: (Bool) -> Void

    func makeUIView(context: Context) -> RibbonView { RibbonView(tip: tip, long: long, isMarked: isMarked) }

    func updateUIView(_ view: RibbonView, context: Context) {
        view.change = change
        view.width = width
        view.update(isMarked: isMarked, isAway: isAway, tip: tip, long: long)
        view.turned(to: fraction)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RibbonView, context: Context) -> CGSize? { Self.size }
}

final class RibbonView: UIView {
    var change: (Bool) -> Void = { _ in }
    var width = 14.0 { didSet { if width != oldValue { setNeedsDisplay() } } }

    private var cloth: Cloth
    private var link: CADisplayLink?
    private var fraction: Double?
    private var isFalling = false
    /// Where the finger went down, and from there to the ribbon's end.
    private var touch: (start: CGPoint, grip: CGVector)?
    private var isReady = false
    private let click = UIImpactFeedbackGenerator(style: .medium)
    private let landing = UIImpactFeedbackGenerator(style: .soft)
    private static let picture = UIImage(resource: .cloth)

    init(tip: Double, long: Double, isMarked: Bool) {
        cloth = Cloth(x: BookmarkRibbon.size.width / 2, tip: tip, long: long, isMarked: isMarked)
        super.init(frame: CGRect(origin: .zero, size: BookmarkRibbon.size))
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        layer.shadowOpacity = 0.24
        layer.shadowRadius = 1.5
        layer.shadowOffset = CGSize(width: -0.5, height: 1)
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Bookmark")
        accessibilityTraits = .toggleButton
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: From the reader

    func update(isMarked: Bool, isAway: Bool, tip: Double, long: Double) {
        guard touch == nil, (cloth.isMarked, cloth.isAway, cloth.tip, cloth.long) != (isMarked, isAway, tip, long) else { return }
        (cloth.isMarked, cloth.isAway, cloth.tip, cloth.long) = (isMarked, isAway, tip, long)
        move()
    }

    func turned(to fraction: Double) {
        defer { self.fraction = fraction }
        guard let old = self.fraction, old != fraction, touch == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        cloth.breeze(fraction > old ? -150 : 150)
        run()
    }

    // MARK: Motion

    /// Lets the cloth find its new place by itself, or shows it there at once for those who want less motion.
    private func move() {
        if UIAccessibility.isReduceMotionEnabled {
            cloth.settle()
            UIView.transition(with: self, duration: 0.2, options: .transitionCrossDissolve) { self.layer.setNeedsDisplay(); self.layer.displayIfNeeded() }
        } else {
            cloth.wake()
            run()
        }
    }

    private func run() {
        guard window != nil else { return }
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        link?.isPaused = false
    }

    @objc private func tick(_ link: CADisplayLink) {
        cloth.advance(link.targetTimestamp - link.timestamp)
        if isFalling, cloth.isLanded {
            isFalling = false
            landing.impactOccurred(intensity: 0.6)
        }
        setNeedsDisplay()
        // Nothing runs while the ribbon hangs still.
        if cloth.isAsleep { link.isPaused = true }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window == nil else { return run() }
        link?.invalidate()
        link = nil
    }

    // MARK: Fingers

    private var end: CGPoint { CGPoint(x: cloth.points[0].x, y: cloth.points[0].y) }

    /// Only the ribbon itself and a little around it, so the page behind can still be pressed.
    private var reach: CGRect { cloth.isAway ? .null : CGRect(x: end.x - 24, y: 0, width: 48, height: max(44, end.y + 14)) }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { touch != nil || reach.contains(point) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touch == nil, let start = touches.first?.location(in: self) else { return }
        touch = (start, CGVector(dx: end.x - start.x, dy: end.y - start.y))
        isReady = false
        click.prepare()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch, let now = touches.first?.location(in: self) else { return }
        guard cloth.isHeld || hypot(now.x - touch.start.x, now.y - touch.start.y) > 4 else { return }
        cloth.hold(at: now.x + touch.grip.dx, max(8, now.y + touch.grip.dy))
        let pulled = now.y - touch.start.y, isReady = cloth.isMarked ? pulled < -28 : pulled > 44
        if isReady, !self.isReady { click.impactOccurred() }
        self.isReady = isReady
        run()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touch != nil else { return }
        if !cloth.isHeld { cloth.nudge() }
        release(changes: isReady)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release(changes: false) }

    private func release(changes: Bool) {
        touch = nil
        if cloth.isHeld { cloth.letGo() }
        if changes { toggle() }
        run()
    }

    private func toggle() {
        cloth.isMarked.toggle()
        isFalling = cloth.isMarked
        landing.prepare()
        move()
        change(cloth.isMarked)
    }

    // MARK: VoiceOver

    override var accessibilityValue: String? {
        get { cloth.isMarked ? "1" : "0" }
        set {}
    }
    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(reach.isNull ? .zero : reach, in: self) }
        set {}
    }
    override func accessibilityActivate() -> Bool {
        toggle()
        return true
    }

    // MARK: Drawing

    /// The picture is the ribbon laid out straight. It is drawn in thin slices along the curve, each lit by how it leans.
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let line = cloth.curve, last = line.count - 1
        guard last > 1 else { return }
        var left: [CGPoint] = [], right: [CGPoint] = [], leaning: [Double] = []
        for j in 0...last {
            let way = line[max(0, j - 1)] - line[min(last, j + 1)]
            let flat = max(1e-3, hypot(way.x, way.y)), across = CGVector(dx: -way.y / flat * width / 2, dy: way.x / flat * width / 2)
            left.append(CGPoint(x: line[j].x + across.dx, y: line[j].y + across.dy))
            right.append(CGPoint(x: line[j].x - across.dx, y: line[j].y - across.dy))
            leaning.append(way.z / max(1e-6, hypot(flat, way.z)))
        }
        let picture = Self.picture, size = picture.size, slice = Cloth.spacing / width * size.width
        for j in stride(from: last - 1, through: 0, by: -1) {
            let a = left[j + 1], b = right[j + 1], c = left[j], d = right[j]
            context.saveGState()
            defer { context.restoreGState() }
            if j > 0 {
                // A little longer than the slice, so no gap shows between two of them.
                context.move(to: a)
                context.addLine(to: b)
                context.addLine(to: CGPoint(x: d.x + (d.x - b.x) / 2, y: d.y + (d.y - b.y) / 2))
                context.addLine(to: CGPoint(x: c.x + (c.x - a.x) / 2, y: c.y + (c.y - a.y) / 2))
                context.closePath()
                context.clip()
            }
            // Along the longer side, so a bend leaves no gap either.
            let isLeft = hypot(c.x - a.x, c.y - a.y) > hypot(d.x - b.x, d.y - b.y), down = isLeft ? CGVector(dx: c.x - a.x, dy: c.y - a.y) : CGVector(dx: d.x - b.x, dy: d.y - b.y)
            context.concatenate(CGAffineTransform(a: (b.x - a.x) / size.width, b: (b.y - a.y) / size.width, c: down.dx / slice, d: down.dy / slice, tx: a.x, ty: a.y))
            let part = CGRect(x: 0, y: 0, width: size.width, height: slice * (j > 0 ? 1.5 : 1))
            if j == 0 { context.clip(to: part) }
            picture.draw(in: CGRect(x: 0, y: Double(j + 1) * slice - size.height, width: size.width, height: size.height))

            let near = leaning[max(0, j - 2)...min(last, j + 3)], lean = near.reduce(0, +) / Double(near.count)
            let light = 1.0 * lean + 0.2 * exp(-pow((lean - 0.3) / 0.14, 2))
            context.setBlendMode(.sourceAtop)
            context.setFillColor(light > 0 ? UIColor(red: 1, green: 0.33, blue: 0.28, alpha: min(0.42, light * 0.8)).cgColor : UIColor(red: 0.2, green: 0, blue: 0, alpha: min(0.55, -light * 1.2)).cgColor)
            context.fill(part)
        }
    }
}
