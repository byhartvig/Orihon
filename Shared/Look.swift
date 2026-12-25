import SwiftUI

/// The app itself is white, light grey and near-black. Red is the ribbon in the icon and means one thing: this is how far you have read.
/// Schibsted Grotesk is the app's own voice; Literata is for books: their titles and their text.
extension Font {
    static func app(_ size: CGFloat, _ style: Font.TextStyle = .body) -> Font { .custom("SchibstedGrotesk-Regular", size: size, relativeTo: style) }
    static func book(_ size: CGFloat, _ style: Font.TextStyle = .body) -> Font { .custom("Literata-Regular", size: size, relativeTo: style) }
}

extension Color {
    static let page = Color(light: 0xFFFFFF, dark: 0x0D0D0D)
    static let surface = Color(light: 0xF4F4F4, dark: 0x1C1C1C)
    static let ink = Color(light: 0x141414, dark: 0xF2F2F2)
    static let button = Color(light: 0xE6E6E6, dark: 0x303030)
    /// The empty page one signs in on, and what there is to fill in on it.
    static let blank = Color(light: 0xF5F5F5, dark: 0x111111)
    static let field = Color(light: 0xFFFFFF, dark: 0x1E1E1E)
    static let quiet = Color(light: 0x6B6B6B, dark: 0xA0A0A0)
    /// Where the page lies when it isn't being read.
    static let table = Color(light: 0xE7E7E7, dark: 0x181818)
    static let ribbon = Color(light: 0xD8080C, dark: 0xE5191D)

    /// SwiftUI may ask for the colour on another thread while something moves. Bound to the main thread, the app would stop there.
    nonisolated init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
    nonisolated init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

extension UIColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The ribbon, cut out of the icon.
struct Ribbon: View {
    let height: CGFloat

    var body: some View {
        Image(.ribbon).resizable().scaledToFit().frame(height: height)
            .shadow(color: .black.opacity(0.22), radius: 1.5, x: -0.5, y: 1)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Lets the ribbon hang out below the cover of a book that is being read.
    func ribbon(_ isShown: Bool) -> some View {
        background(alignment: .bottomTrailing) {
            if isShown { Ribbon(height: 46).padding(.trailing, 10).offset(y: 31) }
        }
    }
}

/// The one strong button on a page: Apple's own, very light grey, or very dark grey on a dark phone. Tinted glass would turn
/// white on a white page, so the glass lies behind the colour, and gives when it is pressed.
struct StrongButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) { configuration.label.font(.app(16)).fontWeight(.semibold).foregroundStyle(Color.ink) }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).tint(.button)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// What is said below or beside something, in the same small and quiet letters everywhere.
struct Aside: ViewModifier {
    func body(content: Content) -> some View { content.font(.app(13, .footnote)).foregroundStyle(Color.quiet) }
}

/// A cover gives a little under the finger.
struct CoverButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1).animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}

/// A round button of Liquid Glass, for the places iOS has no bar for.
struct RoundButton: View {
    let label: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    init(_ label: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) { (self.label, self.symbol, self.action) = (label, symbol, action) }

    var body: some View {
        Button(action: action) { Image(systemName: symbol).fontWeight(.medium).frame(width: 22, height: 22) }
            .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).accessibilityLabel(label)
    }
}

extension View {
    /// Lays paper between a sheet's glass and the words on it, so what is behind only shines through faintly and doesn't disturb the reading.
    /// The glass itself is still Apple's: a background of the sheet's own would take its edge away.
    func onPaper(_ paper: Color = .page) -> some View {
        scrollContentBackground(.hidden).background { paper.opacity(0.8).ignoresSafeArea() }
    }
}

/// Marks the chosen one with a ring a little outside it. Light papers get a hairline, or they would vanish on a light table.
struct Ring: ViewModifier {
    let isChosen: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
            .overlay { if isChosen { RoundedRectangle(cornerRadius: radius + 4, style: .continuous).strokeBorder(Color.primary, lineWidth: 2).padding(-4) } }
    }
}

nonisolated extension Locale {
    /// The app is in English on every phone, and so are its numbers, lists and names of languages.
    static let app = Locale(identifier: "en")
}
