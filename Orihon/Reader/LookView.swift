import SwiftUI

/// Everything about how a book looks. The page behind changes at once.
struct LookView: View {
    @Environment(\.colorScheme) private var system
    @Binding var look: PageLook
    @State private var showsMore = false
    /// How tall the panel is where it comes up from below. It starts low, so the page can be seen changing.
    @State private var height = Self.low
    private static let low = PresentationDetent.height(410)

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                themes
                size
                typefaces
                papers
                if showsMore { more } else {
                    Button("More choices") { withAnimation(.snappy) {
                        showsMore = true
                        height = .large
                    } }
                        .font(.app(15, .subheadline)).fontWeight(.medium).foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(.rect).buttonStyle(.plain)
                }
            }
            .padding(.vertical, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.ink)
        .font(.app(15, .subheadline))
        .sensoryFeedback(.selection, trigger: look)
        .presentationDetents([Self.low, .large], selection: $height)
        .presentationBackgroundInteraction(.enabled(upThrough: Self.low))
        .presentationBackground(Color.surface)
        .presentationCornerRadius(32)
    }

    private func row(spacing: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView(.horizontal) { HStack(spacing: spacing, content: content).padding(.horizontal, 20).padding(.vertical, 3) }
            .scrollIndicators(.hidden).padding(.vertical, -3)
    }

    private var themes: some View {
        row(spacing: 10) {
            ForEach(Theme.all) { theme in
                let result = theme.applied(to: look), print = result.paper.print(system), isChosen = result == look
                Button { look = result } label: {
                    VStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: "Aa").font(result.typeface.font(26)).fontWeight(result.isBold ? .bold : .regular)
                            // Three lines of text, as far apart and as wide as the theme sets them.
                            VStack(alignment: result.edges == .straight ? .center : .leading, spacing: result.spacing == .airy ? 6 : 4) {
                                ForEach([1, result.edges == .straight ? 1 : 0.86, 0.6], id: \.self) { width in
                                    Capsule().frame(width: 52 * width, height: 2).frame(width: 52, alignment: .leading).opacity(0.45)
                                }
                            }
                        }
                        .foregroundStyle(Color(hex: print.text))
                        .frame(width: 84, height: 96)
                        .background { PaperView(print: print) }
                        .clipShape(.rect(cornerRadius: 20, style: .continuous))
                        .modifier(Ring(isChosen: isChosen, radius: 20))
                        Text(theme.name).font(.app(13, .footnote)).fontWeight(isChosen ? .semibold : .regular).foregroundStyle(isChosen ? Color.ink : Color.quiet)
                    }
                }
                .buttonStyle(.plain).accessibilityLabel(theme.name).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private var size: some View {
        HStack(spacing: 0) {
            step("Smaller text", 15, -10)
            Text(Double(look.size) / 100, format: .percent).monospacedDigit().contentTransition(.numericText()).frame(maxWidth: .infinity)
            step("Larger text", 24, 10)
        }
        .background(Color.track, in: .capsule)
        .padding(.horizontal, 20)
    }

    private func step(_ label: LocalizedStringKey, _ size: CGFloat, _ by: Int) -> some View {
        let next = look.size + by
        return Button { withAnimation(.snappy) { look.size = next } } label: {
            Text(verbatim: "A").font(.custom("Literata-Regular", fixedSize: size)).frame(width: 96, height: 48).contentShape(.capsule)
        }
        .buttonStyle(.plain).buttonRepeatBehavior(.enabled).disabled(!PageLook.sizes.contains(next)).opacity(PageLook.sizes.contains(next) ? 1 : 0.3).accessibilityLabel(label)
    }

    private var typefaces: some View {
        row(spacing: 8) {
            ForEach(Typeface.allCases, id: \.self) { typeface in
                let isChosen = look.typeface == typeface
                Button { look.typeface = typeface } label: {
                    Text(verbatim: typeface.name).font(typeface == .book ? .custom("SchibstedGrotesk-Regular", fixedSize: 16) : typeface.font(17))
                        .foregroundStyle(isChosen ? Color.page : Color.ink)
                        .padding(.horizontal, 18).frame(height: 44)
                        .background(isChosen ? Color.ink : Color.track, in: .capsule)
                }
                .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private var papers: some View {
        row(spacing: 12) {
            ForEach(Paper.allCases, id: \.self) { paper in
                let isChosen = look.paper == paper
                Button { look.paper = paper } label: {
                    Group {
                        if paper == .auto {
                            // Light by day and dark by night.
                            HStack(spacing: 0) { Color.white; Color.black }.rotationEffect(.degrees(45)).scaleEffect(1.5)
                        } else {
                            PaperView(print: paper.print(system))
                        }
                    }
                    .frame(width: 44, height: 44).clipShape(.circle).modifier(Ring(isChosen: isChosen, radius: 22))
                }
                .buttonStyle(.plain).accessibilityLabel(paper.name).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: 18) {
            setting("Line spacing") { Choice(label: "Line spacing", selection: $look.spacing, options: [(.book, "The book’s"), (.tight, "Tight"), (.normal, "Normal"), (.airy, "Airy")]) }
            setting("Margins") { Choice(label: "Margins", selection: $look.margins, options: [(.narrow, "Narrow"), (.normal, "Normal"), (.wide, "Wide")]) }
            setting("Edge of the text") { Choice(label: "Edge of the text", selection: $look.edges, options: [(.book, "The book’s"), (.straight, "Straight"), (.loose, "Loose")]) }
            setting("Weight") { Choice(label: "Weight", selection: $look.isBold, options: [(false, "Normal"), (true, "Bold")]) }
            setting("Turning pages") { Choice(label: "Turning pages", selection: $look.turning, options: [(.slide, "Slide"), (.instant, "At once"), (.scroll, "Scroll")]) }
        }
        .padding(.horizontal, 20)
    }

    private func setting(_ label: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.app(14, .subheadline)).fontWeight(.medium).padding(.leading, 4).accessibilityHidden(true)
            content()
        }
    }
}

/// Marks the chosen one with a ring a little outside it. Light papers get a hairline, or they would vanish on a white panel.
private struct Ring: ViewModifier {
    let isChosen: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.ink.opacity(0.12), lineWidth: 0.5) }
            .overlay { if isChosen { RoundedRectangle(cornerRadius: radius + 3, style: .continuous).strokeBorder(Color.ink, lineWidth: 2).padding(-3) } }
    }
}
