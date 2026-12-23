import SwiftUI

/// How far a book is read: a red thread from the top to where one is, and from there a dot for each chapter that is left.
/// It is only the thread. What it lies in is up to the place it is shown: Liquid Glass beside the page, a quiet groove in the widgets.
struct BookProgress: View {
    var fraction: Double
    /// Where the chapters begin, from 0 to 1.
    var starts: [Double] = []
    var width: CGFloat = 4
    /// From the ends of the tube to the ends of the thread.
    var inset: CGFloat = 6
    /// Kept free above and below the place, for what shows it.
    var gap: CGFloat = 0

    var body: some View {
        ZStack {
            ChapterDots(starts: starts, place: fraction, size: width * 0.75, inset: inset, gap: gap).fill(HierarchicalShapeStyle.primary.opacity(0.3))
            Strand(place: fraction, width: width, inset: inset, gap: gap).fill(Color.ribbon)
        }
    }

    /// How far down a place is.
    nonisolated static func y(_ place: Double, height: CGFloat, inset: CGFloat) -> CGFloat { inset + min(1, max(0, place)) * max(0, height - 2 * inset) }
    /// The place at a height, the other way around.
    nonisolated static func place(_ y: CGFloat, height: CGFloat, inset: CGFloat) -> Double { min(1, max(0, (y - inset) / max(1, height - 2 * inset))) }
}

/// SwiftUI may ask for these two on another thread while they move.
nonisolated private struct Strand: Shape {
    var place: Double
    var width: CGFloat
    var inset: CGFloat
    var gap: CGFloat
    var animatableData: AnimatablePair<Double, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(place, .init(width, .init(inset, gap))) }
        set { (place, width, inset, gap) = (newValue.first, newValue.second.first, newValue.second.second.first, newValue.second.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        let top = min(inset, rect.width / 2) - width / 2, end = BookProgress.y(place, height: rect.height, inset: inset) + (gap > 0 ? -gap : width / 2)
        // Never less than a dot, so a book just begun shows it.
        guard end - top >= width else { return gap > 0 ? Path() : Path(ellipseIn: CGRect(x: rect.midX - width / 2, y: rect.minY + top, width: width, height: width)) }
        return Path(roundedRect: CGRect(x: rect.midX - width / 2, y: rect.minY + top, width: width, height: end - top), cornerRadius: width / 2)
    }
}

nonisolated private struct ChapterDots: Shape {
    var starts: [Double]
    var place: Double
    var size: CGFloat
    var inset: CGFloat
    var gap: CGFloat
    var animatableData: AnimatablePair<Double, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(place, .init(size, .init(inset, gap))) }
        set { (place, size, inset, gap) = (newValue.first, newValue.second.first, newValue.second.second.first, newValue.second.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var last = BookProgress.y(place, height: rect.height, inset: inset) + gap
        // The end of the book is a dot too. Chapters so short that their dots would touch share one.
        for start in starts.filter({ $0 > 0 && $0 < 0.999 }).sorted() + [1] {
            let y = BookProgress.y(start, height: rect.height, inset: inset)
            guard y - last >= size * 2.5 else { continue }
            path.addEllipse(in: CGRect(x: rect.midX - size / 2, y: rect.minY + y - size / 2, width: size, height: size))
            last = y
        }
        return path
    }
}
