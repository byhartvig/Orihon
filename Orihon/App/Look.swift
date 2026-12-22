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
    static let ribbon = Color(light: 0xD8080C, dark: 0xE5191D)

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

extension UIColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The end of the ribbon in the icon: a soft bend and a slanted cut.
struct Ribbon: Shape {
    func path(in rect: CGRect) -> Path {
        let (w, h) = (rect.width, rect.height)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        return Path { path in
            path.move(to: at(0, 0))
            path.addLine(to: at(0.72, 0))
            path.addCurve(to: at(1, 0.9), control1: at(0.86, 0.36), control2: at(0.7, 0.6))
            path.addLine(to: at(0.34, 1))
            path.addCurve(to: at(0, 0), control1: at(0, 0.68), control2: at(0.18, 0.36))
            path.closeSubpath()
        }
    }
}

extension View {
    /// Lets the ribbon hang out below the cover of a book that is being read.
    func ribbon(_ isShown: Bool) -> some View {
        background(alignment: .bottomTrailing) {
            if isShown { Ribbon().fill(Color.ribbon).frame(width: 11, height: 26).padding(.trailing, 16).offset(y: 15).accessibilityHidden(true) }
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
