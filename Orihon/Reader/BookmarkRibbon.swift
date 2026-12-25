import SwiftUI
import UIKit

/// The ribbon at the top of the page. Pulled down it marks the page; pushed up again it doesn't. Pulled all the way it hangs far
/// down, and has risen again after ten minutes of reading.
struct BookmarkRibbon: UIViewRepresentable {
    static let size = CGSize(width: 160, height: 330)

    let isMarked: Bool
    let isAway: Bool
    let tip: Double
    let long: Double
    let deep: Double
    /// How much is left of the ten minutes, from 1 to 0.
    let left: Double
    let width: Double
    /// How far into the book the page is. When it changes, a page was turned, and that moves the air.
    let fraction: Double
    let change: (Bool) -> Void
    /// Starts the ten minutes, or ends them early.
    let sit: (Bool) -> Void

    func makeUIView(context: Context) -> RibbonView { RibbonView(tip: tip, long: long, deep: deep, isMarked: isMarked) }

    func updateUIView(_ view: RibbonView, context: Context) {
        view.change = change
        view.sit = sit
        view.width = width
        view.update(isMarked: isMarked, isAway: isAway, tip: tip, long: long, deep: deep, left: left)
        view.turned(to: fraction)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RibbonView, context: Context) -> CGSize? { Self.size }
}

final class RibbonView: UIView {
    var change: (Bool) -> Void = { _ in }
    var sit: (Bool) -> Void = { _ in }
    var width = 14.0 { didSet { if width != oldValue { setNeedsDisplay() } } }

    private var cloth: Cloth
    private var link: CADisplayLink?
    private var fraction: Double?
    private var isFalling = false
    /// Where it was the last time it moved.
    private var drawn = CGRect(origin: .zero, size: BookmarkRibbon.size)
    /// Where the finger went down, and from there to the ribbon's end.
    private var touch: (start: CGPoint, grip: CGVector)?
    /// What happens if the finger is lifted now.
    private enum Will { case nothing, toggle, sit, rise }
    private var will = Will.nothing
    private let click = UIImpactFeedbackGenerator(style: .medium)
    private let landing = UIImpactFeedbackGenerator(style: .soft)
    private static let picture = UIImage(resource: .cloth)

    init(tip: Double, long: Double, deep: Double, isMarked: Bool) {
        cloth = Cloth(x: BookmarkRibbon.size.width / 2, tip: tip, long: long, deep: deep, isMarked: isMarked)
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
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: String(localized: "Read for ten minutes")) { [weak self] _ in
            self?.finish(.sit)
            return true
        }]
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: From the reader

    func update(isMarked: Bool, isAway: Bool, tip: Double, long: Double, deep: Double, left: Double) {
        guard touch == nil, (cloth.isMarked, cloth.isAway, cloth.tip, cloth.long, cloth.deep, cloth.left) != (isMarked, isAway, tip, long, deep, left) else { return }
        let isOver = cloth.left > 0 && left == 0
        // One of the thirty small steps on its way up. The cloth needn't fall into place again for that, which would make the phone warm.
        let isSmall = left > 0 && cloth.left > left && cloth.isAsleep && (cloth.isMarked, cloth.isAway, cloth.tip, cloth.long, cloth.deep) == (isMarked, isAway, tip, long, deep)
        (cloth.isMarked, cloth.isAway, cloth.tip, cloth.long, cloth.deep, cloth.left) = (isMarked, isAway, tip, long, deep, left)
        if isOver {
            // The ten minutes are over: a small tug, and nothing more.
            landing.impactOccurred()
            if !UIAccessibility.isReduceMotionEnabled { cloth.nudge() }
        }
        if isSmall { rise() } else { move() }
    }

    private func rise() {
        cloth.settle()
        UIView.transition(with: self, duration: 0.6, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.layer.setNeedsDisplay(); self.layer.displayIfNeeded() }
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
            // Twice as often can't be seen on cloth, and would make the phone warm.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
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
        // Only where it is and just was. The rest of the view is empty.
        let place = cloth.points.reduce(CGRect(x: cloth.x, y: 0, width: 0, height: 0)) { $0.union(CGRect(x: $1.x, y: $1.y, width: 0, height: 0)) }.insetBy(dx: -width, dy: -width)
        setNeedsDisplay(place.union(drawn))
        drawn = place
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
        will = .nothing
        click.prepare()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch, let now = touches.first?.location(in: self) else { return }
        guard cloth.isHeld || hypot(now.x - touch.start.x, now.y - touch.start.y) > 4 else { return }
        cloth.hold(at: now.x + touch.grip.dx, max(8, now.y + touch.grip.dy))
        let pulled = now.y - touch.start.y
        let will: Will = if pulled > 44, now.y + touch.grip.dy > cloth.deep - 24 { .sit } else if cloth.left > 0 { pulled < -28 ? .rise : .nothing } else if cloth.isMarked ? pulled < -28 : pulled > 44 { .toggle } else { .nothing }
        // It clicks into place twice on the way down: at the bookmark, and all the way out.
        if will != self.will, will != .nothing { click.impactOccurred(intensity: will == .sit ? 1 : 0.7) }
        self.will = will
        run()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touch != nil else { return }
        if !cloth.isHeld { cloth.nudge() }
        release(will)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release(.nothing) }

    private func release(_ will: Will) {
        touch = nil
        if cloth.isHeld { cloth.letGo() }
        finish(will)
        run()
    }

    private func finish(_ will: Will) {
        switch will {
        case .nothing: break
        case .toggle: toggle()
        case .sit, .rise:
            cloth.left = will == .sit ? 1 : 0
            move()
            sit(will == .sit)
        }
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
        // Without its outline iOS would have to find the shadow from the picture each time anything behind it moves.
        let outline = CGMutablePath()
        outline.addLines(between: left.dropFirst(2) + right.dropFirst(2).reversed())
        outline.closeSubpath()
        layer.shadowPath = outline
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
            let top = Double(j + 1) * slice - size.height
            picture.draw(in: CGRect(x: 0, y: top, width: size.width, height: size.height))
            if top > 0 {
                // Pulled all the way out, the ribbon is longer than the picture. It goes on as its own mirror image, so there is no seam.
                context.saveGState()
                context.translateBy(x: 0, y: top)
                context.scaleBy(x: 1, y: -1)
                picture.draw(in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                context.restoreGState()
            }

            let near = leaning[max(0, j - 2)...min(last, j + 3)], lean = near.reduce(0, +) / Double(near.count)
            let light = 1.0 * lean + 0.2 * exp(-pow((lean - 0.3) / 0.14, 2))
            context.setBlendMode(.sourceAtop)
            context.setFillColor(light > 0 ? UIColor(red: 1, green: 0.33, blue: 0.28, alpha: min(0.42, light * 0.8)).cgColor : UIColor(red: 0.2, green: 0, blue: 0, alpha: min(0.55, -light * 1.2)).cgColor)
            context.fill(part)
        }
    }
}
