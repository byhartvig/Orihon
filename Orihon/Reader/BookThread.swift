import SwiftUI

/// The thread in a tube of glass, in the strip at the side of a closed iPhone Duo. Read, the tube is thin and only shows the place.
/// With the controls it grows as wide as the buttons iOS puts there, and gets a lens with the page number to pull.
struct BookThread: View {
    let fraction: Double
    let starts: [Double]
    let page: Int
    let pages: Int
    let isSlider: Bool
    /// While the finger moves, and when it is lifted.
    let slide: (Double) -> Void
    let release: () -> Void
    @GestureState private var isHeld = false

    private var inset: CGFloat { isSlider ? 24 : 9 }
    private var chapter: Int { starts.count { $0 <= fraction } }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            GlassEffectContainer(spacing: 12) {
                ZStack(alignment: .top) {
                    BookProgress(fraction: fraction, starts: starts, width: isSlider ? 6 : 4, inset: inset, gap: isSlider ? 24 : 0)
                        .frame(width: isSlider ? 44 : 14, height: height)
                        .glassEffect(.regular, in: .capsule)
                    if isSlider {
                        Text(verbatim: "\(page)").font(.app(14)).fontWeight(.semibold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            .contentTransition(.numericText(value: Double(page)))
                            .padding(.horizontal, 5).frame(width: isHeld ? 60 : 52, height: isHeld ? 42 : 36)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .offset(y: BookProgress.y(fraction, height: height, inset: inset) - (isHeld ? 21 : 18))
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                .frame(width: proxy.size.width, height: height, alignment: .top)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).updating($isHeld) { _, isHeld, _ in isHeld = true }
                .onChanged { slide(BookProgress.place($0.location.y, height: height, inset: inset)) }
                .onEnded { _ in release() })
        }
        .animation(.spring(duration: 0.35, bounce: 0.25), value: isHeld)
        .animation(.smooth(duration: 0.3), value: isHeld ? 0 : fraction)
        .animation(.snappy(duration: 0.2), value: page)
        // A tick for each chapter that is passed.
        .sensoryFeedback(.selection, trigger: chapter) { _, _ in isHeld }
        .dynamicTypeSize(.large)
        .accessibilityElement().accessibilityLabel("Place in the book").accessibilityValue("Page \(page) of \(pages)")
        .accessibilityAdjustableAction { way in
            slide(min(1, max(0, fraction + (way == .increment ? 0.05 : -0.05))))
            release()
        }
        // Read, the strip turns the page as the rest of it does.
        .allowsHitTesting(isSlider)
    }
}
