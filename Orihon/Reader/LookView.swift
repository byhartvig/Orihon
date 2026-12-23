import SwiftUI
import UIKit

/// How a book looks. The page has become a card, and beside it lies the same page in other looks, as when one chooses a lock screen.
/// Below is one wheel for everything else: the words say what it turns, as in the camera.
struct LookView: View {
    @Binding private var look: PageLook
    /// Whether the phone is light or dark. The look itself decides that for everything drawn here.
    let system: ColorScheme
    /// The text on the page now, by paragraph.
    let text: [String]
    let foot: String
    let page: CGSize
    /// The empty space around the text in a look.
    let margins: (PageLook) -> EdgeInsets
    let places: Places
    let done: () -> Void

    /// Where the cards and the wheels are. On a table they are on each their side of the fold.
    struct Places: Equatable { var cards: CGRect, wheels: CGRect, scale: CGFloat }

    @State private var cards: [PageLook]
    @State private var chosen: Int
    @State private var setting = 0

    init(look: Binding<PageLook>, system: ColorScheme, text: [String], foot: String, page: CGSize, margins: @escaping (PageLook) -> EdgeInsets, places: Places, done: @escaping () -> Void) {
        _look = look
        (self.system, self.text, self.foot, self.page, self.margins, self.places, self.done) = (system, text, foot, page, margins, places, done)
        let themes = Theme.all.map { $0.applied(to: look.wrappedValue) }
        let isTheme = themes.contains(look.wrappedValue)
        _cards = State(initialValue: isTheme ? themes : [look.wrappedValue] + themes)
        _chosen = State(initialValue: themes.firstIndex(of: look.wrappedValue) ?? 0)
    }

    private var card: CGSize { CGSize(width: page.width * places.scale, height: page.height * places.scale) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ZStack {
                    Text(name(of: look)).font(.app(17, .headline)).fontWeight(.semibold).contentTransition(.opacity).accessibilityIdentifier("look")
                    RoundButton("Done", "checkmark", action: done).frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 16)
                }
                .frame(height: 44)
                Spacer(minLength: 0)
                carousel
                Spacer(minLength: 0)
            }
            .frame(width: places.cards.width, height: places.cards.height).offset(x: places.cards.minX, y: places.cards.minY)
            VStack(spacing: 6) {
                wheel.id(setting)
                Wheel("Setting", index: $setting, count: Setting.allCases.count, width: 104) { Text(Setting.allCases[$0].name) } item: { index, isChosen in
                    Text(Setting.allCases[index].name).fontWeight(isChosen ? .semibold : .regular).foregroundStyle(isChosen ? .primary : .secondary)
                }
            }
            .font(.app(15, .subheadline))
            .frame(width: places.wheels.width, height: places.wheels.height).offset(x: places.wheels.minX, y: places.wheels.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .onChange(of: chosen) { withAnimation(.easeOut(duration: 0.25)) { look = cards[chosen] } }
    }

    private func name(of look: PageLook) -> LocalizedStringKey { Theme.all.first { $0.applied(to: look) == look }?.name ?? "Yours" }

    // MARK: Cards

    private var carousel: some View {
        Reel(index: $chosen, count: cards.count, step: card.width + 18, height: card.height) { index in
            let look = cards[index]
            Button { if index == chosen { done() } else { chosen = index } } label: {
                PageCard(look: look, print: look.paper.print(system), text: text, foot: foot, page: page, margins: margins(look), scale: places.scale)
            }
            .buttonStyle(.plain).accessibilityLabel(name(of: look)).accessibilityAddTraits(index == chosen ? .isSelected : [])
        }
        .sensoryFeedback(.selection, trigger: chosen)
    }

    // MARK: Wheels

    private enum Setting: CaseIterable {
        case size, typeface, paper, lines, margins, weight, edge, turning

        var name: LocalizedStringKey {
            switch self {
            case .size: "Size"
            case .typeface: "Typeface"
            case .paper: "Paper"
            case .lines: "Lines"
            case .margins: "Margins"
            case .weight: "Weight"
            case .edge: "Edge"
            case .turning: "Turning pages"
            }
        }
    }

    @ViewBuilder private var wheel: some View {
        switch Setting.allCases[setting] {
        case .size:
            let sizes = PageLook.sizes
            VStack(spacing: 2) {
                Text(Double(look.size) / 100, format: .percent).monospacedDigit().accessibilityHidden(true)
                Wheel("Size", index: turn(\.size, sizes), count: sizes.count, width: 11, height: 36) { Text(Double(sizes[$0]) / 100, format: .percent) } item: { index, isChosen in
                    Capsule().frame(width: 2, height: isChosen ? 34 : sizes[index].isMultiple(of: 25) ? 18 : 11).opacity(isChosen ? 1 : 0.35)
                }
            }
        case .typeface:
            Wheel("Typeface", index: turn(\.typeface, Typeface.allCases), count: Typeface.allCases.count, width: 128) { Text(verbatim: Typeface.allCases[$0].name) } item: { index, isChosen in
                let typeface = Typeface.allCases[index]
                Text(verbatim: typeface.name).font(typeface == .book ? .custom("SchibstedGrotesk-Regular", fixedSize: 19) : typeface.font(20)).opacity(isChosen ? 1 : 0.45)
            }
        case .paper:
            Wheel("Paper", index: turn(\.paper, Paper.allCases), count: Paper.allCases.count, width: 62) { Text(Paper.allCases[$0].name) } item: { index, isChosen in
                PaperDot(paper: Paper.allCases[index], system: system).frame(width: 40, height: 40).modifier(Ring(isChosen: isChosen, radius: 20))
            }
        case .lines: words("Lines", \.spacing, [(.book, "The book’s"), (.tight, "Tight"), (.normal, "Normal"), (.airy, "Airy")])
        case .margins: words("Margins", \.margins, [(.narrow, "Narrow"), (.normal, "Normal"), (.wide, "Wide")])
        case .weight: words("Weight", \.isBold, [(false, "Normal"), (true, "Bold")])
        case .edge: words("Edge", \.edges, [(.book, "The book’s"), (.straight, "Straight"), (.loose, "Loose")])
        case .turning: words("Turning pages", \.turning, [(.slide, "Slide"), (.instant, "At once"), (.scroll, "Scroll")])
        }
    }

    private func words<Value: Equatable>(_ label: LocalizedStringKey, _ part: WritableKeyPath<PageLook, Value>, _ options: [(Value, LocalizedStringKey)]) -> some View {
        Wheel(label, index: turn(part, options.map(\.0)), count: options.count, width: 112) { Text(options[$0].1) } item: { index, isChosen in
            Text(options[index].1).font(.app(20, .title3)).opacity(isChosen ? 1 : 0.45)
        }
    }

    /// Turning the wheel changes the card in the middle. How pages are turned isn't part of a theme, so there it goes for all of them.
    private func turn<Value: Equatable>(_ part: WritableKeyPath<PageLook, Value>, _ values: [Value]) -> Binding<Int> {
        Binding { values.firstIndex(of: look[keyPath: part]) ?? 0 } set: { index in
            cards[chosen][keyPath: part] = values[index]
            look = cards[chosen]
            for card in cards.indices { cards[card].turning = look.turning }
        }
    }
}

/// A row that follows the finger and comes to rest with one thing in the middle, which is the chosen one.
private struct Reel<Item: View>: View {
    @Binding var index: Int
    let count: Int
    let step: CGFloat
    let height: CGFloat
    let item: (Int) -> Item
    /// What is in the middle now, also between two.
    @State private var position: CGFloat
    /// What was in the middle when the finger took hold.
    @State private var start: CGFloat?

    init(index: Binding<Int>, count: Int, step: CGFloat, height: CGFloat, @ViewBuilder item: @escaping (Int) -> Item) {
        _index = index
        (self.count, self.step, self.height, self.item) = (count, step, height, item)
        _position = State(initialValue: CGFloat(index.wrappedValue))
    }

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { item($0).frame(width: step, height: height) }
            }
            .offset(x: (proxy.size.width - step) / 2 - position * step)
            .frame(width: proxy.size.width, height: height, alignment: .leading)
            .contentShape(.rect)
            .highPriorityGesture(drag)
        }
        .frame(height: height)
        .onChange(of: index) { if start == nil, position != CGFloat(index) { withAnimation(.snappy) { position = CGFloat(index) } } }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { drag in
                let from = start ?? position + drag.translation.width / step
                start = from
                let wanted = from - drag.translation.width / step, last = CGFloat(count - 1)
                // Past the ends it only follows a little.
                position = wanted < 0 ? wanted / 3 : wanted > last ? last + (wanted - last) / 3 : wanted
                let nearest = nearest(to: position)
                if index != nearest { index = nearest }
            }
            .onEnded { drag in
                let end = nearest(to: (start ?? position) - drag.predictedEndTranslation.width / step)
                start = nil
                withAnimation(.smooth(duration: 0.35)) { position = CGFloat(end) }
                if index != end { index = end }
            }
    }

    private func nearest(to position: CGFloat) -> Int { Int(min(CGFloat(count - 1), max(0, position.rounded()))) }
}

/// The same wheel turns sizes, typefaces, papers and words.
private struct Wheel<Item: View>: View {
    let label: LocalizedStringKey
    @Binding var index: Int
    let count: Int
    let width: CGFloat
    let height: CGFloat
    let value: (Int) -> Text
    let item: (Int, Bool) -> Item

    init(_ label: LocalizedStringKey, index: Binding<Int>, count: Int, width: CGFloat, height: CGFloat = 54, value: @escaping (Int) -> Text, @ViewBuilder item: @escaping (Int, Bool) -> Item) {
        (self.label, self.count, self.width, self.height, self.value, self.item) = (label, count, width, height, value, item)
        _index = index
    }

    var body: some View {
        Reel(index: $index, count: count, step: width, height: height) { index in
            item(index, index == self.index).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: width, height: height).contentShape(.rect)
                .onTapGesture { self.index = index }
        }
        // It fades out towards the sides, like something round.
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.28), .init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
        .animation(.easeOut(duration: 0.12), value: index)
        .sensoryFeedback(.selection, trigger: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value(index))
        .accessibilityAdjustableAction { index = min(count - 1, max(0, index + ($0 == .increment ? 1 : -1))) }
    }
}

private struct PaperDot: View {
    let paper: Paper
    let system: ColorScheme

    var body: some View {
        Group {
            if paper == .auto {
                // Light by day and dark by night.
                HStack(spacing: 0) { Color.white; Color.black }.rotationEffect(.degrees(45)).scaleEffect(1.5)
            } else {
                PaperView(print: paper.print(system))
            }
        }
        .clipShape(.circle)
    }
}

// MARK: The page as a card

/// The words on the page as they will be in a look: set at their real size and then made smaller, so the lines break as in the book.
private struct PageCard: View {
    let look: PageLook
    let print: Paper.Print
    let text: [String]
    let foot: String
    let page: CGSize
    let margins: EdgeInsets
    let scale: CGFloat

    var body: some View {
        PrintedText(look: look, color: print.text, text: text, scale: scale)
            .padding(.top, margins.top * scale).padding(.bottom, margins.bottom * scale)
            .padding(.leading, margins.leading * scale).padding(.trailing, margins.trailing * scale)
            .frame(width: page.width * scale, height: page.height * scale)
            .overlay(alignment: .bottom) {
                Text(verbatim: foot).font(.custom("SchibstedGrotesk-Regular", fixedSize: 12 * scale)).foregroundStyle(Color(hex: print.text).opacity(0.55)).padding(.bottom, margins.bottom * scale * 0.42)
            }
            .background { PaperView(print: print) }
            .clipShape(.rect(cornerRadius: ReaderView.cardRadius, style: .continuous))
            .cardShadow()
    }
}

extension View {
    /// So a light page can be seen on a light table.
    func cardShadow(_ isShown: Bool = true) -> some View { shadow(color: .black.opacity(isShown ? 0.12 : 0), radius: 18, y: 8) }
}

/// SwiftUI can't set text straight at both edges, so UIKit draws it.
private struct PrintedText: UIViewRepresentable {
    let look: PageLook
    let color: UInt32
    let text: [String]
    let scale: CGFloat

    func makeUIView(context: Context) -> Sheet { Sheet() }

    func updateUIView(_ view: Sheet, context: Context) {
        let size = 16 * CGFloat(look.size) / 100
        view.line = (size * ([.tight: 1.35, .normal: 1.6, .airy: 1.9][look.spacing] ?? 1.55)).rounded()
        view.scale = scale
        let style = NSMutableParagraphStyle()
        (style.minimumLineHeight, style.maximumLineHeight) = (view.line, view.line)
        style.firstLineHeadIndent = size * 1.2
        style.alignment = look.edges == .loose ? .natural : .justified
        style.hyphenationFactor = look.edges == .loose ? 0 : 1
        let first = style.mutableCopy() as! NSMutableParagraphStyle
        first.firstLineHeadIndent = 0
        let all = NSMutableAttributedString()
        for (index, paragraph) in text.enumerated() {
            all.append(NSAttributedString(string: (index > 0 ? "\n" : "") + paragraph, attributes: [
                .font: look.typeface.uiFont(size, isBold: look.isBold), .foregroundColor: UIColor(hex: color), .paragraphStyle: index > 0 ? style : first,
            ]))
        }
        guard view.text != all else { return }
        view.text = all
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Sheet, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    final class Sheet: UIView {
        var text = NSAttributedString() { didSet { setNeedsDisplay() } }
        var line: CGFloat = 24
        var scale: CGFloat = 1 { didSet { if scale != oldValue { setNeedsDisplay() } } }

        init() {
            super.init(frame: .zero)
            isOpaque = false
            contentMode = .redraw
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func draw(_ rect: CGRect) {
            guard let context = UIGraphicsGetCurrentContext(), scale > 0 else { return }
            context.scaleBy(x: scale, y: scale)
            // Only whole lines, as on a page.
            let sheet = CGRect(x: 0, y: 0, width: bounds.width / scale, height: (bounds.height / scale / line).rounded(.down) * line)
            context.clip(to: sheet)
            text.draw(with: CGRect(x: 0, y: 0, width: sheet.width, height: 10_000), options: .usesLineFragmentOrigin, context: nil)
        }
    }
}
