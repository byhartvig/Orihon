import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// A page that is being turned like paper: a picture of what one leaves, and one of what one comes to. The book itself has
/// already gone on underneath.
@Observable
final class Leaf {
    let old: UIImage
    /// Comes a moment later.
    var new: UIImage?
    /// Whether it goes from the right to the left, as the next page does in most books.
    let toLeft: Bool
    /// How far over it has come, from 0 to 1.
    var progress = 0.0

    init(old: UIImage, toLeft: Bool) { (self.old, self.toLeft) = (old, toLeft) }
}

/// Lies over the page while one is turned. An open book turns the leaf over its fold, and otherwise it goes over the edge.
struct LeafView: View {
    let leaf: Leaf
    let print: Paper.Print
    let isSpread: Bool

    var body: some View {
        GeometryReader { proxy in
            LeafPages(progress: leaf.progress, old: leaf.old, new: leaf.new, toLeft: leaf.toLeft, print: print, isSpread: isSpread, size: proxy.size)
        }
        .accessibilityHidden(true)
    }
}

private struct LeafPages: View, Animatable {
    var progress: Double
    let old: UIImage
    let new: UIImage?
    let toLeft: Bool
    let print: Paper.Print
    let isSpread: Bool
    let size: CGSize

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isSpread { spread } else { single }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// The old leaf stands until the new one has come down over it. Beneath the leaf the book shows what comes.
    @ViewBuilder private var spread: some View {
        let isOver = progress >= 0.5, lift = sin(progress * .pi)
        half(old, onRight: !toLeft).offset(x: toLeft ? 0 : size.width / 2)
        shade(onRight: toLeft).opacity(isOver ? 0 : 0.28 * (1 - progress * 2))
        if !isOver {
            half(old, onRight: toLeft).overlay { Color.black.opacity(0.16 * lift) }
                .rotation3DEffect(.degrees((toLeft ? -180 : 180) * progress), axis: (0, 1, 0), anchor: toLeft ? .leading : .trailing, perspective: 0.35)
                .offset(x: toLeft ? size.width / 2 : 0)
        } else if let new {
            half(new, onRight: !toLeft).overlay { Color.black.opacity(0.1 * lift) }
                .rotation3DEffect(.degrees((toLeft ? 180 : -180) * (1 - progress)), axis: (0, 1, 0), anchor: toLeft ? .trailing : .leading, perspective: 0.35)
                .offset(x: toLeft ? 0 : size.width / 2)
        }
    }

    /// One page: the next is under the leaf that goes, and the one before comes back over what one leaves.
    @ViewBuilder private var single: some View {
        let away = toLeft ? progress : 1 - progress, lift = sin(min(1, away) * .pi)
        if !toLeft { whole(old) }
        Color.black.opacity(0.22 * (1 - away))
        if let image = toLeft ? old : new {
            whole(image).overlay { Color.black.opacity(0.14 * lift) }
                .rotation3DEffect(.degrees(-96 * away), axis: (0, 1, 0), anchor: .leading, perspective: 0.35)
                .opacity(away > 0.98 ? 0 : 1)
        }
    }

    private func whole(_ image: UIImage) -> some View {
        ZStack {
            PaperView(print: print)
            Image(uiImage: image).resizable()
        }
        .frame(width: size.width, height: size.height)
    }

    /// Half of an open book, still at the left edge.
    private func half(_ image: UIImage, onRight: Bool) -> some View {
        whole(image).offset(x: onRight ? -size.width / 2 : 0).frame(width: size.width / 2, height: size.height, alignment: .leading).clipped()
    }

    /// What the leaf keeps the light from, darkest at the fold.
    private func shade(onRight: Bool) -> some View {
        LinearGradient(colors: [.black, .clear], startPoint: onRight ? .leading : .trailing, endPoint: onRight ? .trailing : .leading)
            .frame(width: size.width / 2, height: size.height).offset(x: onRight ? size.width / 2 : 0)
    }
}

/// A finger that takes hold of the page and moves to the side. It only watches: the words under it are the web view's.
final class LeafDrag: UIGestureRecognizer {
    /// Whether pages turn like this now.
    var isOn: () -> Bool = { false }
    /// Which side was taken hold of, how far over it has come, and whether it is to go on when it is let go.
    var onHold: (String) -> Void = { _ in }
    var onMove: (Double) -> Void = { _ in }
    var onRelease: (Bool) -> Void = { _ in }
    private var from: CGPoint?, start: TimeInterval = 0
    /// Which way it goes, once that is known.
    private var isToLeft: Bool?
    private var last = (at: 0.0, time: 0.0, speed: 0.0)

    init() {
        super.init(target: nil, action: nil)
        (cancelsTouchesInView, delaysTouchesBegan, delaysTouchesEnded) = (false, false, false)
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard isOn(), from == nil, event.allTouches?.count == 1, let touch = touches.first else { return letGo(goes: false) }
        (from, start, isToLeft) = (touch.location(in: view), event.timestamp, nil)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let from, let touch = touches.first, let width = view?.bounds.width, width > 0 else { return }
        let now = touch.location(in: view), dx = now.x - from.x, dy = now.y - from.y
        if isToLeft == nil {
            guard max(abs(dx), abs(dy)) > 10 else { return }
            // Held for a while, it chooses words.
            guard abs(dx) > abs(dy) * 1.5, event.timestamp - start < 0.35 else { return self.from = nil }
            isToLeft = dx < 0
            last = (0, event.timestamp, 0)
            onHold(dx < 0 ? "right" : "left")
        }
        let at = min(1, max(0, (isToLeft == true ? -dx : dx) / (width * 0.8)))
        last = (at, event.timestamp, (at - last.at) / max(0.001, event.timestamp - last.time))
        onMove(at)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { letGo(goes: last.speed > 0.6 || last.at > 0.4 && last.speed > -0.6) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { letGo(goes: false) }

    private func letGo(goes: Bool) {
        if isToLeft != nil { onRelease(goes) }
        (from, isToLeft) = (nil, nil)
        state = .failed
    }
}
