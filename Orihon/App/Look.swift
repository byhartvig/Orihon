import SwiftUI

/// Schibsted Grotesk is the app's own voice; Literata is for books: their titles and their text.
extension Font {
    static func app(_ size: CGFloat, _ style: Font.TextStyle = .body) -> Font { .custom("SchibstedGrotesk-Regular", size: size, relativeTo: style) }
    static func book(_ size: CGFloat, _ style: Font.TextStyle = .body) -> Font { .custom("Literata-Regular", size: size, relativeTo: style) }
}

extension Color {
    static let page = Color(light: 0xFFFFFF, dark: 0x141414)
    static let surface = Color(light: 0xF5F5F5, dark: 0x1F1F1F)
    static let track = Color(light: 0xDEDEDE, dark: 0x3A3A3A)
    static let ink = Color(light: 0x171717, dark: 0xEDEDED)
    static let quiet = Color(light: 0x666666, dark: 0xA3A3A3)

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

extension UIColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// How the pages of a book look.
struct PageLook: Equatable {
    enum Typeface: String, Codable, CaseIterable { case book, serif, sans }
    enum Paper: String, Codable, CaseIterable { case auto, light, warm, dark }

    static let sizes = 70...250

    var size = 100
    var typeface = Typeface.book
    var paper = Paper.auto

    func isDark(_ system: ColorScheme) -> Bool { paper == .dark || paper == .auto && system == .dark }
    func background(_ system: ColorScheme) -> UInt32 { paper == .warm ? 0xF7F1E6 : isDark(system) ? 0x141414 : 0xFFFFFF }
    func text(_ system: ColorScheme) -> UInt32 { paper == .warm ? 0x262626 : isDark(system) ? 0xDEDEDE : 0x171717 }
    func scheme(_ system: ColorScheme) -> ColorScheme { isDark(system) ? .dark : .light }
}

/// Lets a `PageLook` be kept with `@AppStorage`.
extension PageLook: RawRepresentable {
    private struct Stored: Codable { var size: Int; var typeface: Typeface; var paper: Paper }

    init?(rawValue: String) {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: Data(rawValue.utf8)) else { return nil }
        self.init(size: stored.size, typeface: stored.typeface, paper: stored.paper)
    }

    var rawValue: String {
        let data = try? JSONEncoder().encode(Stored(size: size, typeface: typeface, paper: paper))
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
