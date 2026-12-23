import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Two fingers moved up or down together make the screen lighter or darker, without anything to see but the light.
final class Dimmer: UIGestureRecognizer {
    /// Whether two fingers have something else to do now, such as moving the text.
    var isAway: () -> Bool = { false }
    private var fingers: [(touch: UITouch, start: CGPoint)] = []
    private var light: CGFloat = 0
    private var begun: CGFloat = 0
    /// How far both must have moved before it is meant.
    private static let least: CGFloat = 14

    init() {
        super.init(target: nil, action: nil)
        (delaysTouchesBegan, delaysTouchesEnded) = (false, false)
    }

    // It only takes over from the page when it has begun, and nothing can stop it from watching.
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { state == .began || state == .changed }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { fingers.append((touch, touch.location(in: nil))) }
        // A finger that has rested may be choosing words.
        if fingers.count > 2 || isAway() { finish() }
        // Both are counted from where they were when the second came.
        if fingers.count == 2 { fingers = fingers.map { ($0.touch, $0.touch.location(in: nil)) } }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard fingers.count == 2, let screen = view?.window?.screen, let height = view?.window?.bounds.height, height > 0 else { return }
        let ways = fingers.map { finger in
            let now = finger.touch.location(in: nil)
            return CGVector(dx: now.x - finger.start.x, dy: now.y - finger.start.y)
        }
        let way = (ways[0].dy + ways[1].dy) / 2
        if state == .possible {
            // Two fingers that go apart or to the side mean something else.
            guard ways[0].dy * ways[1].dy > 0, ways.allSatisfy({ abs($0.dy) > Self.least }) else { return }
            guard abs(ways[0].dy - ways[1].dy) < abs(way), ways.allSatisfy({ abs($0.dx) < abs($0.dy) }) else { return finish() }
            (light, begun) = (screen.brightness, way)
            state = .began
        } else {
            state = .changed
        }
        screen.brightness = min(1, max(0, light - (way - begun) / (height * 0.6)))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish() }
    override func reset() { fingers = [] }

    private func finish() {
        switch state {
        case .possible: state = .failed
        case .began, .changed: state = .ended
        default: break
        }
    }
}
