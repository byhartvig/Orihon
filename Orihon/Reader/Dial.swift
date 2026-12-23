import SwiftUI

/// How far the book is read, and the way to somewhere else in it: turned like a dial, the red follows the finger. Once around is the whole book.
/// A press brings the controls or takes them away.
struct Dial: View {
    static let size: CGFloat = 48

    let fraction: Double
    let page: Int
    let pages: Int
    /// Where it grows from while it is turned, so it stays on the screen in a corner.
    var anchor = UnitPoint.center
    let press: () -> Void
    let turn: (Double) -> Void
    let release: () -> Void

    /// It fills up as it comes.
    @State private var isFilled = false
    /// Where around the ring the finger was last. Nil until it has begun to turn.
    @State private var angle: Double?
    @State private var place = 0.0
    @GestureState private var isHeld = false

    private var isTurning: Bool { angle != nil }
    private var isAtEnd: Bool { fraction >= 0.995 }

    var body: some View {
        Color.clear.frame(width: Self.size, height: Self.size)
            .overlay {
                ProgressRing(fraction: isFilled ? fraction : 0, page: isTurning ? page : nil, pages: pages)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .phaseAnimator([1, 1.14, 1], trigger: isAtEnd) { ring, scale in ring.scaleEffect(scale) } animation: { _ in .spring(duration: 0.35, bounce: 0.4) }
                    .scaleEffect(isTurning ? 1.7 : 1, anchor: anchor)
            }
            .contentShape(.circle)
            .gesture(DragGesture(minimumDistance: 0).updating($isHeld) { _, isHeld, _ in isHeld = true }.onChanged(follow).onEnded { _ in if !isTurning { press() } })
            // Also when iOS takes the touch away.
            .onChange(of: isHeld) {
                guard !isHeld, isTurning else { return }
                angle = nil
                release()
            }
            .animation(.spring(duration: 0.35, bounce: 0.3), value: isTurning)
            .animation(.smooth(duration: isTurning ? 0.1 : 0.4), value: fraction)
            .onAppear { withAnimation(.smooth(duration: 0.9)) { isFilled = true } }
            // A tick for each page, up to a hundred around.
            .sensoryFeedback(.selection, trigger: Int(fraction * Double(min(100, max(1, pages))))) { _, _ in isTurning }
            .sensoryFeedback(.success, trigger: isAtEnd) { !$0 && $1 }
            .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityAction(.default, press)
            .accessibilityLabel("Place in the book").accessibilityValue("Page \(page) of \(pages)")
            .accessibilityAdjustableAction { way in
                turn(min(1, max(0, fraction + (way == .increment ? 0.05 : -0.05))))
                release()
            }
    }

    private func follow(_ drag: DragGesture.Value) {
        let x = drag.location.x - Self.size / 2, y = drag.location.y - Self.size / 2
        if angle == nil {
            guard hypot(drag.translation.width, drag.translation.height) > 8 else { return }
            // From where the finger came down: a quick one may only be told of once.
            let from = CGPoint(x: drag.startLocation.x - Self.size / 2, y: drag.startLocation.y - Self.size / 2)
            (angle, place) = (hypot(from.x, from.y) > 8 ? atan2(from.y, from.x) : atan2(y, x), fraction)
        }
        guard let last = angle else { return }
        // Too close to the middle, the smallest move is a large turn.
        guard hypot(x, y) > 8 else { return }
        let now = atan2(y, x)
        var step = now - last
        if step > .pi { step -= 2 * .pi } else if step < -.pi { step += 2 * .pi }
        angle = now
        place = min(1, max(0, place + step / (2 * .pi)))
        turn(place)
    }
}
