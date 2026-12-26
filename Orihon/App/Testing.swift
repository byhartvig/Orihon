import SwiftUI
import WidgetKit

/// What the test in the simulator can't wait for, or doesn't have. None of it is in the app people get.
enum Testing {
    #if DEBUG
    private static let values = ProcessInfo.processInfo.environment
    /// How long ten minutes are, in seconds.
    static let sitting = values["ORIHON_SITTING"].flatMap(Double.init)
    /// How many days it is later than today.
    static let days = values["ORIHON_DAYS"].flatMap(Int.init) ?? 0
    /// Whether what an earlier test left behind is thrown away.
    static let isFresh = values["ORIHON_FRESH"] != nil
    /// The pictures of a book, numbered from 0, to use instead of a camera.
    static let pages = values["ORIHON_PAGES"].flatMap { URL(string: $0) }
    /// The picture of a code to sign in with, instead of a camera.
    static let code = values["ORIHON_CODE"].flatMap { URL(string: $0) }
    /// What was underlined on a Kindle, as if the file had been chosen. The first of it is opened as a note in the book.
    static let clippings = values["ORIHON_CLIPPINGS"]
    /// A file with somebody else's notes, as if it had been opened.
    static let lent = values["ORIHON_LENT"].flatMap { Lent.read(Data($0.utf8)) }
    /// Who translates in the simulator, where Apple's own translator isn't.
    static let translations = values["ORIHON_TRANSLATIONS"].flatMap { URL(string: $0) }
    static func translated(_ texts: [String]) async throws -> [String] {
        guard let translations else { return [] }
        var request = URLRequest(url: translations)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(["texts": texts])
        return try JSONDecoder().decode([String].self, from: try await URLSession.shared.data(for: request).0)
    }
    /// Writes what happened to the test's own server, where the pictures are sent too.
    static func note(_ text: @autoclosure () -> String) {
        guard let server = values["ORIHON_NOTES"].flatMap({ URL(string: $0) }) else { return }
        var request = URLRequest(url: server)
        request.httpMethod = "POST"
        request.httpBody = Data(text().utf8)
        URLSession.shared.dataTask(with: request).resume()
    }
    /// Tells the test's server what keeps moving on the screen. Nothing should for long: it costs power.
    @MainActor static func watchForUnrest() async {
        guard values["ORIHON_NOTES"] != nil else { return }
        var before: Set<String> = [], told: Set<String> = []
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(8))
            var now: Set<String> = []
            for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }) { collect(window.layer, "", &now) }
            let lasting = now.intersection(before)
            before = now
            guard lasting != told else { continue }
            told = lasting
            note(lasting.isEmpty ? "at rest" : "still moving:\n" + lasting.sorted().prefix(12).joined(separator: "\n"))
        }
    }
    @MainActor private static func collect(_ layer: CALayer, _ path: String, _ found: inout Set<String>) {
        let name = String(describing: type(of: layer.delegate.map { $0 as Any } ?? layer)).prefix(60), path = String((path + "/" + name).suffix(260))
        for key in layer.animationKeys() ?? [] {
            guard let animation = layer.animation(forKey: key) else { continue }
            found.insert("\(key) \(type(of: animation)) \(animation.duration) s, \(animation.repeatCount) times, since \(animation.beginTime), hidden \(layer.isHidden), \(layer.bounds.size) \(path)")
        }
        for inner in layer.sublayers ?? [] { collect(inner, path, &found) }
    }
    /// The server that is subscribed to.
    static let service = values["ORIHON_SERVICE"].flatMap { URL(string: $0) }
    /// Whether the book that was open when iOS closed the app is opened again. Most tests begin at the shelf.
    static let reopens = values["ORIHON_NOTES"] == nil || values["ORIHON_REOPENS"] != nil
    /// What has just been copied when a key is asked for.
    static let copied = values["ORIHON_COPIED"]
    /// Shows the widgets instead of the app.
    static let showsWidgets = values["ORIHON_WIDGETS"] != nil
    /// Where the opening stands still, from 0 to 1.
    static let opening = values["ORIHON_OPENING"].flatMap(Double.init)
    /// How many seconds a leaf takes to turn.
    static let leaf = values["ORIHON_LEAF"].flatMap(Double.init)
    #else
    static let sitting: Double? = nil
    static let days = 0
    static let isFresh = false
    static let pages: URL? = nil
    static let code: URL? = nil
    static let clippings: String? = nil
    static let lent: Lent? = nil
    static let translations: URL? = nil
    static func translated(_ texts: [String]) async throws -> [String] { [] }
    static func note(_ text: @autoclosure () -> String) {}
    @MainActor static func watchForUnrest() async {}
    static let service: URL? = nil
    static let reopens = true
    static let copied: String? = nil
    static let showsWidgets = false
    static let opening: Double? = nil
    static let leaf: Double? = nil
    #endif
}

/// The widgets in the sizes they have on the Home Screen, with what the app has written down for them.
struct WidgetSamples: View {
    private let glance = Glance.read(), cover = Glance.cover()

    var body: some View {
        let line = Glance.line(of: glance.lines, on: Calendar.current.date(byAdding: .day, value: Testing.days, to: .now) ?? .now) { $0.madeAt }
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    sample(158, 158) { ReadingGlance(reading: glance.reading, cover: cover, family: .systemSmall) }
                    sample(158, 158) { LineGlance(line: line, family: .systemSmall) }
                }
                sample(330, 158) { ReadingGlance(reading: glance.reading, cover: cover, family: .systemMedium) }
                sample(330, 158) { LineGlance(line: line, family: .systemMedium) }
                sample(330, 158) { DaysGlance(glance: glance, date: .now, family: .systemMedium) }
                sample(158, 158) { DaysGlance(glance: glance, date: .now, family: .systemSmall) }
                HStack(spacing: 14) {
                    sample(158, 158) { ReadingGlance(reading: nil, cover: nil, family: .systemSmall) }
                    sample(158, 158) { LineGlance(line: nil, family: .systemSmall) }
                }
            }
            .padding(14).frame(maxWidth: .infinity)
        }
        .background(Color.table)
    }

    private func sample(_ width: CGFloat, _ height: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        content().padding(16).frame(width: width, height: height).background(Color.page).clipShape(.rect(cornerRadius: 24, style: .continuous))
    }
}
