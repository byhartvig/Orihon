import SwiftUI
import WidgetKit

/// How far a book is read: a ring that fills with red, as big as the round buttons it stands among.
struct ProgressRing: View {
    var fraction: Double
    var size: CGFloat = 48
    /// Shown instead of the percentage, while someone looks for a page.
    var page: Int?
    var pages = 0

    var body: some View {
        ZStack {
            Circle().strokeBorder(HierarchicalShapeStyle.primary.opacity(0.1), lineWidth: 3)
            // Never less than a dot, so a book just begun shows it.
            Circle().inset(by: 1.5).trim(from: 0, to: min(1, max(0.005, fraction))).stroke(Color.ribbon, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90)).widgetAccentable()
            VStack(spacing: -1) {
                if let page {
                    Text(verbatim: "\(page)").font(.app(size * 0.3)).fontWeight(.semibold).contentTransition(.numericText(value: Double(page)))
                    Text("of \(pages)").font(.app(size * 0.16)).foregroundStyle(.secondary)
                } else {
                    Text(fraction.formatted(.percent.precision(.fractionLength(0)).locale(.app))).font(.app(size * 0.27)).fontWeight(.semibold).contentTransition(.numericText(value: fraction))
                }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
        }
        .frame(width: size, height: size)
        .dynamicTypeSize(.large)
    }
}
