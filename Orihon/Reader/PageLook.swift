import CoreText
import SwiftUI
import UIKit

/// What a book is printed on: a colour, the colour of the text, and perhaps the feel of the paper.
enum Paper: String, Codable, CaseIterable {
    case auto, white, paper, fog, linen, sand, slate, night

    struct Print { var background: UInt32; var text: UInt32; var texture: String?; var isDark = false }

    func print(_ system: ColorScheme) -> Print {
        switch self {
        case .auto: system == .dark ? Self.night.print(system) : Self.white.print(system)
        case .white: Print(background: 0xFFFFFF, text: 0x1A1A1A)
        case .paper: Print(background: 0xF6F5F2, text: 0x242424, texture: "Grain")
        case .fog: Print(background: 0xEEEEEE, text: 0x1F1F1F)
        case .linen: Print(background: 0xEFEEEB, text: 0x262626, texture: "Linen")
        case .sand: Print(background: 0xF3EADB, text: 0x2E2A25, texture: "Grain")
        case .slate: Print(background: 0x2A2A2A, text: 0xDADADA, texture: "Grain", isDark: true)
        case .night: Print(background: 0x000000, text: 0xC4C4C4, isDark: true)
        }
    }

    var name: LocalizedStringKey {
        switch self {
        case .auto: "Automatic"
        case .white: "White"
        case .paper: "Paper"
        case .fog: "Fog"
        case .linen: "Linen"
        case .sand: "Sand"
        case .slate: "Slate"
        case .night: "Night"
        }
    }
}

/// The typefaces are in the app or on every iPhone, so nothing is fetched.
enum Typeface: String, Codable, CaseIterable {
    case book, literata, newYork, palatino, charter, grotesk, system, atkinson
    /// The one from the reader's own files.
    case own

    static var allCases: [Typeface] { [.book, .literata, .newYork, .palatino, .charter, .grotesk, .system, .atkinson] + (OwnTypeface.shared.family == nil ? [] : [.own]) }

    var name: String {
        switch self {
        case .book: String(localized: "The book’s")
        case .literata: "Literata"
        case .newYork: "New York"
        case .palatino: "Palatino"
        case .charter: "Charter"
        case .grotesk: "Grotesk"
        case .system: "San Francisco"
        case .atkinson: "Atkinson"
        case .own: OwnTypeface.shared.family ?? String(localized: "Your own")
        }
    }

    /// Nil leaves it to the book.
    var css: String? {
        switch self {
        case .book: nil
        case .literata: "\"Literata\", serif"
        case .newYork: "ui-serif, serif"
        case .palatino: "Palatino, serif"
        case .charter: "Charter, serif"
        case .grotesk: "\"Schibsted Grotesk\", sans-serif"
        case .system: "-apple-system, sans-serif"
        case .atkinson: "\"Atkinson\", sans-serif"
        case .own: "\"Own\", serif"
        }
    }

    func font(_ size: CGFloat) -> Font {
        switch self {
        case .book, .literata: .custom("Literata-Regular", fixedSize: size)
        case .newYork: .system(size: size, design: .serif)
        case .palatino: .custom("Palatino-Roman", fixedSize: size)
        case .charter: .custom("Charter-Roman", fixedSize: size)
        case .grotesk: .custom("SchibstedGrotesk-Regular", fixedSize: size)
        case .system: .system(size: size)
        case .atkinson: .custom("AtkinsonHyperlegibleNext-Regular", fixedSize: size)
        case .own: Font(uiFont(size, isBold: false) as CTFont)
        }
    }
}

extension Typeface {
    /// The same as `font`, for text that UIKit draws.
    func uiFont(_ size: CGFloat, isBold: Bool) -> UIFont {
        // The app's own typefaces have every weight in one file.
        func own(_ name: String) -> UIFont {
            let weight = [NSNumber(value: 0x7767_6874): NSNumber(value: isBold ? 600 : 400)]
            return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.name: name, UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): weight]), size: size)
        }
        func named(_ name: String) -> UIFont { UIFont(name: name, size: size) ?? .systemFont(ofSize: size) }
        let system = UIFont.systemFont(ofSize: size, weight: isBold ? .semibold : .regular)
        return switch self {
        case .book, .literata: own("Literata-Regular")
        case .newYork: system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? system
        case .palatino: named(isBold ? "Palatino-Bold" : "Palatino-Roman")
        case .charter: named(isBold ? "Charter-Bold" : "Charter-Roman")
        case .grotesk: own("SchibstedGrotesk-Regular")
        case .system: system
        case .atkinson: own("AtkinsonHyperlegibleNext-Regular")
        case .own: OwnTypeface.shared.uiFont(size, isBold: isBold) ?? system
        }
    }
}

/// How the pages of a book look. The same for all books.
struct PageLook: Equatable {
    enum Spacing: String, Codable { case book, tight, normal, airy }
    enum Margins: String, Codable { case narrow, normal, wide }
    enum Edges: String, Codable { case book, straight, loose }
    /// `leaf` is like paper.
    enum Turning: String, Codable { case slide, leaf, instant, scroll }
    /// What is lit while the rest of the page fades. Pressing for the next page goes to the next of them first.
    enum Guide: String, Codable, CaseIterable { case off, line, sentence, paragraph }
    /// What the foot of the page tells.
    enum Foot: String, Codable, CaseIterable { case page, percent, chapter, book, nothing }

    static let sizes = Array(stride(from: 70, through: 250, by: 5))

    var size = 100
    var typeface = Typeface.book
    var paper = Paper.auto
    var isBold = false
    /// More air between the letters and the words, which some read better with.
    var isSpaced = false
    var spacing = Spacing.book
    var margins = Margins.normal
    var edges = Edges.book
    var turning = Turning.slide
    var foot = Foot.page
    var guide = Guide.off

    /// What reader.js needs. Its names are the ones in `look` there.
    func values(_ system: ColorScheme) -> [String: Any] {
        let print = paper.print(system)
        return [
            "size": size, "font": typeface.css ?? "", "own": typeface == .own ? OwnTypeface.shared.values : [], "bold": isBold, "spaced": isSpaced, "text": String(format: "#%06x", print.text), "dark": print.isDark,
            "line": ["tight": 1.35, "normal": 1.6, "airy": 1.9][spacing.rawValue] ?? 0,
            "align": ["straight": "justify", "loose": "start"][edges.rawValue] ?? "", "turning": turning.rawValue, "guide": guide.rawValue,
        ]
    }
}

/// A look put together to be good from the start. Choosing one keeps how pages are turned, what is lit and what the foot tells.
struct Theme: Identifiable {
    let id: String
    let name: LocalizedStringKey
    let change: (inout PageLook) -> Void

    static let all = [
        Theme(id: "original", name: "Original") { $0.set(.book, .auto, 100, spacing: .book, margins: .normal, edges: .book) },
        Theme(id: "calm", name: "Calm") { $0.set(.literata, .paper, 110, spacing: .airy, margins: .wide, edges: .loose) },
        Theme(id: "classic", name: "Classic") { $0.set(.palatino, .linen, 105, spacing: .normal, margins: .normal, edges: .straight) },
        Theme(id: "clean", name: "Clean") { $0.set(.grotesk, .fog, 100, spacing: .normal, margins: .normal, edges: .loose) },
        Theme(id: "clear", name: "Clear") { $0.set(.atkinson, .white, 125, spacing: .airy, margins: .narrow, edges: .loose, isSpaced: true) },
        Theme(id: "evening", name: "Evening") { $0.set(.charter, .slate, 110, spacing: .normal, margins: .normal, edges: .straight) },
        Theme(id: "night", name: "Night") { $0.set(.newYork, .night, 110, spacing: .airy, margins: .normal, edges: .loose) },
    ]

    /// A look nobody has given a name is the reader's own.
    static func name(of look: PageLook) -> LocalizedStringKey { all.first { $0.applied(to: look) == look }?.name ?? "Yours" }

    func applied(to look: PageLook) -> PageLook {
        var look = look
        change(&look)
        return look
    }
}

private extension PageLook {
    mutating func set(_ typeface: Typeface, _ paper: Paper, _ size: Int, spacing: Spacing, margins: Margins, edges: Edges, isSpaced: Bool = false) {
        (self.typeface, self.paper, self.size, isBold, self.isSpaced, self.spacing, self.margins, self.edges) = (typeface, paper, size, false, isSpaced, spacing, margins, edges)
    }
}

/// Lets a `PageLook` be kept with `@AppStorage`. It is not `Codable` itself: that would make the two call each other for ever.
extension PageLook: RawRepresentable {
    /// Without this, Swift compares the stored texts, and those needn't be the same for the same look.
    static func == (a: PageLook, b: PageLook) -> Bool {
        (a.size, a.typeface, a.paper, a.isBold, a.spacing) == (b.size, b.typeface, b.paper, b.isBold, b.spacing)
            && (a.margins, a.edges, a.turning, a.foot) == (b.margins, b.edges, b.turning, b.foot) && (a.guide, a.isSpaced) == (b.guide, b.isSpaced)
    }

    private struct Stored: Codable {
        var size: Int, typeface: Typeface, paper: Paper, isBold: Bool, spacing: Spacing, margins: Margins, edges: Edges, turning: Turning, foot: Foot
        /// Optional, so a look kept by an older version can still be read.
        var guide: Guide?, isSpaced: Bool?
    }

    init?(rawValue: String) {
        guard let s = try? JSONDecoder().decode(Stored.self, from: Data(rawValue.utf8)) else { return nil }
        self.init(size: s.size, typeface: s.typeface, paper: s.paper, isBold: s.isBold, isSpaced: s.isSpaced ?? false, spacing: s.spacing, margins: s.margins, edges: s.edges, turning: s.turning, foot: s.foot, guide: s.guide ?? .off)
    }

    var rawValue: String {
        let stored = Stored(size: size, typeface: typeface, paper: paper, isBold: isBold, spacing: spacing, margins: margins, edges: edges, turning: turning, foot: foot, guide: guide, isSpaced: isSpaced)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(stored)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

/// The paper behind the text.
struct PaperView: View {
    let print: Paper.Print

    var body: some View {
        Color(hex: print.background).overlay {
            if let texture = print.texture {
                Image(texture).resizable(resizingMode: .tile).foregroundStyle(print.isDark ? Color.white : Color.black).opacity(print.isDark ? 0.05 : 0.055)
            }
        }
        .accessibilityHidden(true)
    }
}
