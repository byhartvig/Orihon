import SwiftUI

/// What the space the app has looks like: its size, what covers its edges, and the fold when an iPhone Duo is partly folded.
struct Space: Equatable {
    var size = CGSize.zero
    var safe = EdgeInsets()
    /// The part of the screen that bends. Nil when the phone is flat, closed or can't fold.
    var fold: CGRect?

    init() {}

    init(_ proxy: GeometryProxy) {
        safe = proxy.safeAreaInsets
        size = CGSize(width: proxy.size.width + safe.leading + safe.trailing, height: proxy.size.height + safe.top + safe.bottom)
        if #available(iOS 27.1, *), let region = proxy.reservedRegions(kind: .division).first(where: \.isActive) {
            fold = region.frame.offsetBy(dx: safe.leading, dy: safe.top)
        }
    }

    /// What the camera covers now. A view is only told of what lies on top of itself, so this one must fill the screen.
    static func camera(_ screen: GeometryProxy) -> CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        return screen.reservedRegions(kind: .occlusion).filter(\.isActive).map(\.frame).reduce(nil as CGRect?) { $0?.union($1) ?? $1 }
    }

    /// Wide enough for two pages next to each other, as in an open book.
    var isSpread: Bool { size.width >= 700 && size.width > size.height }

    /// An iPhone Duo keeps one side free for its camera, the clock and the buttons. Phones without a fold do the same on both sides, or not at all.
    var hasSide: Bool { abs(safe.trailing - safe.leading) > 40 }

    /// Folded like a book, with the fold running down between the two pages.
    var bookFold: CGRect? { fold.flatMap { $0.height > $0.width ? $0 : nil } }
    /// Folded like a laptop, standing on a table.
    var tableFold: CGRect? { fold.flatMap { $0.width > $0.height ? $0 : nil } }
}
