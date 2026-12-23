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
    static let track = Color(light: 0xE4E4E4, dark: 0x333333)
    static let ink = Color(light: 0x141414, dark: 0xF2F2F2)
    static let quiet = Color(light: 0x6B6B6B, dark: 0xA0A0A0)
    /// Where the page lies when it isn't being read, and the round buttons on it.
    static let table = Color(light: 0xE7E7E7, dark: 0x181818)
    static let raised = Color(light: 0xFFFFFF, dark: 0x2E2E2E)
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

/// The one strong button on a page: solid ink with the page's colour for its text.
struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.app(16)).fontWeight(.semibold).foregroundStyle(Color.page)
            .padding(.horizontal, 24).frame(minHeight: 48)
            .background(Color.ink, in: .capsule)
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// A round button on the table beside the page.
struct RoundButton: View {
    let label: LocalizedStringKey
    let symbol: String
    /// As iOS draws its own buttons at the side of a closed iPhone Duo.
    let isInBar: Bool
    let action: () -> Void

    init(_ label: LocalizedStringKey, _ symbol: String, isInBar: Bool = false, action: @escaping () -> Void) { (self.label, self.symbol, self.isInBar, self.action) = (label, symbol, isInBar, action) }

    var body: some View {
        Button(action: action) {
            if isInBar {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(width: 48, height: 48).glassEffect(.regular.interactive(), in: .circle).contentShape(.circle)
            } else {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 44, height: 44).background(Color.raised, in: .circle).contentShape(.circle)
            }
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// One of a few choices, side by side in a rounded tray.
struct Choice<Value: Hashable>: View {
    let label: LocalizedStringKey
    @Binding var selection: Value
    let options: [(Value, LocalizedStringKey)]
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, name in
                Button { withAnimation(.snappy(duration: 0.22)) { selection = value } } label: {
                    Text(name).font(.app(14, .subheadline)).fontWeight(selection == value ? .semibold : .regular)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(selection == value ? Color.ink : Color.quiet)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 36)
                        .background { if selection == value { Capsule().fill(Color(light: 0xFFFFFF, dark: 0x3D3D3D)).matchedGeometryEffect(id: "chosen", in: space) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain).accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.track, in: .capsule)
        .accessibilityElement(children: .contain).accessibilityLabel(label)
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
