import AppIntents

/// Opens the book being read, from Control Centre, the Lock Screen or the Action button. iOS only opens an app from there with an
/// intent of this kind, known to both the app and its widgets.
struct OpenCurrentBook: OpenIntent {
    enum Place: String, AppEnum {
        case book
        static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
        static let caseDisplayRepresentations: [Place: DisplayRepresentation] = [.book: "Your book"]
    }

    static let title: LocalizedStringResource = "Open your book"
    /// In Shortcuts there is one with a better name already.
    static let isDiscoverable = false
    @Parameter(title: "Place", default: .book) var target: Place

    /// What the app does. The widgets never run this.
    @MainActor static var open: () -> Void = {}

    @MainActor func perform() async throws -> some IntentResult {
        Self.open()
        return .result()
    }
}
