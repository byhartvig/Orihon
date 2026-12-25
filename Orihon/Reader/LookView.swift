import SwiftUI
import UIKit

/// How a book looks. The page has become a card, and beside it lies the same page in other looks, as when one chooses a lock screen.
/// Everything else there is to set is in `LookForm`.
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

    /// Where the cards are, and the settings: beside them when there is room, and otherwise in a sheet of a certain height.
    struct Places: Equatable { var cards: CGRect, form: CGRect?, sheet: CGFloat, scale: CGFloat }

    @State private var cards: [PageLook]
    @State private var chosen: Int?
    @Environment(\.accessibilityReduceMotion) private var isStill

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
        let depth = isStill ? 0.0 : 1
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(cards.indices, id: \.self) { index in
                    let look = cards[index]
                    Button { if index == chosen { done() } else { withAnimation(.snappy) { chosen = index } } } label: {
                        PageCard(look: look, print: look.paper.print(system), text: text, foot: foot, page: page, margins: margins(look), scale: places.scale)
                    }
                    .buttonStyle(CoverButton()).accessibilityLabel(Theme.name(of: look)).accessibilityAddTraits(index == chosen ? .isSelected : [])
                    // The cards beside the chosen one stand a little back and turn towards it.
                    .scrollTransition(.interactive, axis: .horizontal) { card, phase in
                        card.scaleEffect(1 - 0.08 * depth * abs(phase.value)).rotation3DEffect(.degrees(-10 * depth * phase.value), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $chosen, anchor: .center)
        .contentMargins(.horizontal, max(0, (places.cards.width - card.width) / 2), for: .scrollContent)
        .scrollIndicators(.hidden).scrollClipDisabled()
        .frame(width: places.cards.width, height: card.height)
        // Room for the shadows, but not so much that a card slides in under the clock of a closed iPhone Duo.
        .clipShape(Rectangle().inset(by: -20))
        .offset(x: places.cards.minX, y: places.cards.midY - card.height / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sensoryFeedback(.selection, trigger: chosen)
        .onChange(of: chosen) { if let chosen, look != cards[chosen] { look = cards[chosen] } }
        // What is set in the form changes the card in the middle. How one reads isn't part of a theme, so that goes for all of them.
        .onChange(of: look) {
            guard let chosen, cards[chosen] != look else { return }
            withAnimation(.easeOut(duration: 0.2)) { cards[chosen] = look }
            for card in cards.indices { (cards[card].turning, cards[card].guide) = (look.turning, look.guide) }
        }
    }
}

/// Every setting for the page, in Apple's own form. A new setting is a new row here.
struct LookForm: View {
    @Binding var look: PageLook
    /// Nil when the book is in the reader's own language.
    let isTranslated: Binding<Bool>?
    @Binding var isHandsFree: Bool
    @Binding var tempo: Int
    /// Nil on phones where the book has the whole screen already.
    let focus: Binding<Bool>?
    /// Whether the page stays as it is when the phone is turned, as in bed. Nil on an iPhone Duo, whose screens have each their own way up.
    let isHeld: Binding<Bool>?
    let done: () -> Void
    @State private var isAddingTypeface = false
    @State private var isNoTypeface = false

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    Stepper(value: $look.size, in: PageLook.sizes.first!...PageLook.sizes.last!, step: 5) {
                        LabeledContent("Size") { Text(Double(look.size) / 100, format: .percent.locale(.app)).monospacedDigit().contentTransition(.numericText(value: Double(look.size))).animation(.snappy, value: look.size) }
                    }
                    Picker("Typeface", selection: $look.typeface) { ForEach(Typeface.allCases, id: \.self) { Text(verbatim: $0.name) } }
                    Button("Add a typeface") { isAddingTypeface = true }
                    Picker("Paper", selection: $look.paper) { ForEach(Paper.allCases, id: \.self) { Text($0.name) } }
                    Toggle("Bold text", isOn: $look.isBold)
                    Toggle("Spaced letters", isOn: $look.isSpaced)
                }
                Section {
                    Picker("Reading guide", selection: $look.guide) {
                        Text("Off").tag(PageLook.Guide.off)
                        Text("Line").tag(PageLook.Guide.line)
                        Text("Sentence").tag(PageLook.Guide.sentence)
                        Text("Paragraph").tag(PageLook.Guide.paragraph)
                    }
                } footer: { Text("The rest of the page fades. Tap to go on.").modifier(Aside()) }
                if let isTranslated {
                    Section { Toggle("Translation", isOn: isTranslated) } footer: { Text("Your own language under each paragraph.").modifier(Aside()) }
                }
                Section {
                    Toggle("Hands-free", isOn: $isHandsFree.animation())
                    if isHandsFree {
                        Stepper(value: $tempo, in: 50...200, step: 10) {
                            LabeledContent("Tempo") { Text(Double(tempo) / 100, format: .percent.locale(.app)).monospacedDigit().contentTransition(.numericText(value: Double(tempo))).animation(.snappy, value: tempo) }
                        }
                    }
                } footer: { Text("The pages turn by themselves, as fast as you read.").modifier(Aside()) }
                if let focus {
                    Section { Toggle("Focus", isOn: focus) } footer: { Text("The book fills the whole screen while you read.").modifier(Aside()) }
                }
                if let isHeld {
                    Section { Toggle("Lock rotation", isOn: isHeld) } footer: { Text("The page stays as it is when you lie down.").modifier(Aside()) }
                }
                Section {
                    Picker("Line spacing", selection: $look.spacing) {
                        Text("The book’s").tag(PageLook.Spacing.book)
                        Text("Tight").tag(PageLook.Spacing.tight)
                        Text("Normal").tag(PageLook.Spacing.normal)
                        Text("Airy").tag(PageLook.Spacing.airy)
                    }
                    Picker("Margins", selection: $look.margins) {
                        Text("Narrow").tag(PageLook.Margins.narrow)
                        Text("Normal").tag(PageLook.Margins.normal)
                        Text("Wide").tag(PageLook.Margins.wide)
                    }
                    Picker("Text edge", selection: $look.edges) {
                        Text("The book’s").tag(PageLook.Edges.book)
                        Text("Straight").tag(PageLook.Edges.straight)
                        Text("Loose").tag(PageLook.Edges.loose)
                    }
                    Picker("Turning pages", selection: $look.turning) {
                        Text("Slide").tag(PageLook.Turning.slide)
                        Text("Like paper").tag(PageLook.Turning.leaf)
                        Text("At once").tag(PageLook.Turning.instant)
                        Text("Scroll").tag(PageLook.Turning.scroll)
                    }
                }
            }.listRowBackground(Color.page) }
            .onPaper(.surface)
            .fileImporter(isPresented: $isAddingTypeface, allowedContentTypes: OwnTypeface.kinds, allowsMultipleSelection: true) { result in
                guard case .success(let files) = result, !files.isEmpty else { return }
                if OwnTypeface.shared.add(files) { look.typeface = .own } else { isNoTypeface = true }
            }
            .alert("The file isn’t a typeface", isPresented: $isNoTypeface) { Button("OK") {} }
            .toolbar {
                ToolbarItem(placement: .principal) { Text(Theme.name(of: look)).font(.app(17, .headline)).fontWeight(.semibold).contentTransition(.opacity).accessibilityIdentifier("look") }
                ToolbarItem(placement: .topBarTrailing) { Button("Done", systemImage: "checkmark", action: done) }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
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
    func cardShadow(_ isShown: Bool = true) -> some View { shadow(color: .black.opacity(isShown ? 0.12 : 0), radius: isShown ? 18 : 0, y: isShown ? 8 : 0) }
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
            // A hint of the guide, not the exact line.
            all.append(NSAttributedString(string: (index > 0 ? "\n" : "") + paragraph, attributes: [
                .font: look.typeface.uiFont(size, isBold: look.isBold), .foregroundColor: UIColor(hex: color).withAlphaComponent(look.guide != .off && index > 0 ? 0.32 : 1), .paragraphStyle: index > 0 ? style : first, .kern: look.isSpaced ? size * 0.12 : 0,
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
