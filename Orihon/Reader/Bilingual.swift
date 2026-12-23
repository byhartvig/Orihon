import SwiftUI
@preconcurrency import Translation

/// Keeps a translation under each paragraph, made on the phone by Apple's own translator. It asks by itself before it fetches a language.
struct Bilingual: ViewModifier {
    let page: ReaderPage
    /// The language of the translation. Nil when there is to be none.
    let language: Locale.Language?
    let failed: () -> Void
    @State private var languages: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        content
            .onChange(of: page.isOpen ? language : nil, initial: true) { _, language in
                if Testing.translations != nil { return }
                languages = language.map { TranslationSession.Configuration(source: Locale.Language(identifier: page.language), target: $0) }
                if language == nil { page.translate(into: nil) }
            }
            .translationTask(languages) { lent in
                nonisolated(unsafe) let session = lent
                guard let language else { return }
                await translate(into: language) { texts in
                    nonisolated(unsafe) let asked = texts.map { TranslationSession.Request(sourceText: $0, clientIdentifier: nil) }
                    return try await session.translations(from: asked).map(\.targetText)
                }
            }
            // The simulator has no translator.
            .task(id: page.isOpen ? language : nil) {
                guard Testing.translations != nil, page.isOpen else { return }
                guard let language else { return page.translate(into: nil) }
                await translate(into: language, Testing.translated)
            }
    }

    private func translate(into language: Locale.Language, _ translate: ([String]) async throws -> [String]) async {
        let waiting = page.untranslated()
        page.translate(into: language)
        for await words in waiting {
            guard let said = try? await translate(words.texts) else {
                if !Task.isCancelled { failed() }
                return
            }
            page.translated(words.id, said)
        }
    }

    /// The first of the reader's languages that isn't the book's, when the phone knows how to translate into it.
    static func language(for book: String) async -> Locale.Language? {
        let own = Locale.Language(identifier: book)
        guard let code = own.languageCode, code.isISOLanguage else { return nil }
        for language in Locale.preferredLanguages.map(Locale.Language.init(identifier:)) + (Testing.translations == nil ? [] : [Locale.Language(identifier: "da")]) where language.languageCode != code {
            if Testing.translations != nil { return language }
            if await LanguageAvailability().status(from: own, to: language) != .unsupported { return language }
        }
        return nil
    }

    /// The books that are read with a translation, by their ids.
    static func isKept(for book: String) -> Bool { UserDefaults.standard.stringArray(forKey: "translated")?.contains(book) == true }
    static func keep(_ isOn: Bool, for book: String) {
        let others = (UserDefaults.standard.stringArray(forKey: "translated") ?? []).filter { $0 != book }
        UserDefaults.standard.set(isOn ? others + [book] : others, forKey: "translated")
    }
}
