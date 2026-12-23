import SwiftUI

/// How far a book is read, as a thread that runs down beside it: red as far as one has come, with a small gap between the chapters.
struct BookProgress: View {
    var fraction: Double
    /// Where the chapters begin, from 0 to 1.
    var starts: [Double] = []
    var width: CGFloat = 3

    var body: some View {
        ZStack {
            Strands(starts: starts, end: 1).fill(HierarchicalShapeStyle.primary.opacity(0.14))
            Strands(starts: starts, end: fraction).fill(Color.ribbon)
        }
        .frame(width: width)
    }
}

/// SwiftUI may ask for the path on another thread while it moves.
nonisolated struct Strands: Shape {
    var starts: [Double]
    var end: Double
    var animatableData: Double { get { end } set { end = newValue } }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let marks = Self.marks(starts, height: rect.height), read = min(1, max(0, end)) * rect.height
        for (top, next) in zip(marks, marks.dropFirst()) where read > top {
            let bottom = min(read, next == rect.height ? next : next - 3)
            // The first bit of a chapter is a dot.
            let strand = CGRect(x: rect.minX, y: rect.minY + top, width: rect.width, height: max(min(rect.width, next - top), bottom - top))
            path.addRoundedRect(in: strand, cornerSize: CGSize(width: rect.width / 2, height: rect.width / 2))
        }
        return path
    }

    /// Where the strands begin, and the end of the last. Chapters too short to be seen go with the one before.
    static func marks(_ starts: [Double], height: CGFloat) -> [CGFloat] {
        var marks: [CGFloat] = [0]
        for start in starts.sorted() where start * height - marks.last! >= 12 && (1 - start) * height >= 12 { marks.append(start * height) }
        return marks + [height]
    }
}
