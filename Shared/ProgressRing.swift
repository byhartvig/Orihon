import SwiftUI
import WidgetKit

/// How far a book is read: a ring that fills with red, as big as the round buttons it stands among.
struct ProgressRing: View {
    var fraction: Double
    var size: CGFloat = 48

    var body: some View {
        ZStack {
            Circle().strokeBorder(HierarchicalShapeStyle.primary.opacity(0.1), lineWidth: 3)
            // Never less than a dot, so a book just begun shows it.
            Circle().inset(by: 1.5).trim(from: 0, to: min(1, max(0.005, fraction))).stroke(Color.ribbon, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90)).widgetAccentable()
            Text(fraction.formatted(.percent.precision(.fractionLength(0)).locale(.app)))
                .font(.app(size * 0.27)).fontWeight(.semibold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
                .contentTransition(.numericText(value: fraction))
        }
        .frame(width: size, height: size)
        .dynamicTypeSize(.large)
    }
}
