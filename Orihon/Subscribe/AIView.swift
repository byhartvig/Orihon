import SwiftUI

/// The companies a reader can have a key to. The names are the server's own.
nonisolated enum AICompany: String, CaseIterable, Identifiable {
    case deepseek, openai, anthropic, gemini

    var id: Self { self }
    var name: String {
        switch self {
        case .deepseek: "DeepSeek"
        case .openai: "OpenAI"
        case .anthropic: "Anthropic"
        case .gemini: "Google Gemini"
        }
    }
    /// Where the server looks things up when this one is asked.
    var reads: LocalizedStringResource { self == .deepseek ? "Searches the web" : "Reads Wikipedia" }
    /// Who it is, in the middle of a sentence.
    var who: String {
        switch self {
        case .deepseek: String(localized: "DeepSeek, an AI company in China")
        case .openai: String(localized: "OpenAI, an AI company in the USA")
        case .anthropic: String(localized: "Anthropic, an AI company in the USA")
        case .gemini: String(localized: "Google, in the USA")
        }
    }
    /// The page where keys are made.
    var keys: URL {
        switch self {
        case .deepseek: URL(string: "https://platform.deepseek.com/api_keys")!
        case .openai: URL(string: "https://platform.openai.com/api-keys")!
        case .anthropic: URL(string: "https://platform.claude.com/settings/keys")!
        case .gemini: URL(string: "https://aistudio.google.com/apikey")!
        }
    }
    /// What most often stops a new key from working.
    var advice: LocalizedStringResource { self == .gemini ? "Turn on billing there too. Google asks for it in Europe." : "Your account there needs a little money on it." }

    /// Who the server asks. Before one could choose, it was always DeepSeek.
    static func who(_ ai: Plan.AI?) -> String { AICompany(rawValue: ai?.provider ?? "deepseek")?.who ?? ai?.name ?? "" }
}

/// Lets the reader use their own key to an AI: choose who, get a key, paste it. It is tried at once.
struct AIView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [AICompany] = []

    var body: some View {
        NavigationStack(path: $chosen) {
            Group {
                if let ai = library.plan?.ai, ai.isOwn { OwnKey(ai: ai).transition(.blurReplace) } else { companies.transition(.blurReplace) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onPaper()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .navigationDestination(for: AICompany.self) { company in KeyPage(company: company) { chosen = [] } }
        }
        .animation(.smooth, value: library.plan?.ai)
        .presentationDetents([.large])
        .task { await library.lookAtPlan() }
        .onAppear { if let copied = Testing.copied { UIPasteboard.general.string = copied } }
    }

    private var companies: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Choose your AI").font(.book(31, .title)).accessibilityAddTraits(.isHeader)
                Text("It finds missing covers and genres, and looks up what you underline.").font(.app(17)).lineSpacing(3).foregroundStyle(Color.quiet).padding(.top, 10)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(AICompany.allCases) { company in
                        Button { chosen = [company] } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: company.name).font(.app(18, .headline)).fontWeight(.semibold).foregroundStyle(Color.ink)
                                Text(company.reads).font(.app(14, .subheadline)).foregroundStyle(Color.quiet)
                            }
                            .frame(maxWidth: .infinity, minHeight: 92, alignment: .bottomLeading).padding(16).contentShape(.rect(cornerRadius: 24, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.tint(.surface).interactive(), in: .rect(cornerRadius: 24, style: .continuous))
                    }
                }
                .padding(.top, 30)
                Group {
                    if library.plan?.canFind == true { Text("DeepSeek already works without a key. With your own, you pay the company yourself.") } else { Text("You use your own key, and pay the company yourself.") }
                }
                .modifier(Aside()).padding(.top, 20)
            }
            .frame(maxWidth: 560, alignment: .leading).padding(.horizontal, 28).padding(.vertical, 12).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// Gets a key from one company, and tries it.
private struct KeyPage: View {
    @Environment(Library.self) private var library
    @AppStorage("lookUp") private var mayLookUp: Bool?
    let company: AICompany
    /// The key is kept.
    let done: () -> Void
    @State private var isTrying = false
    @State private var problem: LocalizedStringResource?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                Text(verbatim: company.name).font(.book(31, .title)).accessibilityAddTraits(.isHeader)
                step(1, "Get a key", company.advice) {
                    Link(destination: company.keys) { Label("Open their page", systemImage: "arrow.up.right").font(.app(16)).fontWeight(.medium) }
                        .buttonStyle(.glass).controlSize(.large)
                }
                step(2, "Come back and paste it", nil) {
                    ZStack(alignment: .leading) {
                        // Apple's own, so nothing is read from what was copied before it is pressed. It writes in white.
                        PasteButton(payloadType: String.self) { @Sendable copied in
                            Task { @MainActor in if let key = copied.first { await attempt(key) } }
                        }
                        .buttonBorderShape(.capsule).controlSize(.large).tint(Color(light: 0x3A3A3A, dark: 0x4C4C4C))
                        .opacity(isTrying ? 0 : 1).disabled(isTrying)
                        if isTrying {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Trying it…").font(.app(16)).foregroundStyle(Color.quiet)
                            }
                            .transition(.blurReplace)
                        }
                    }
                    .frame(minHeight: 50)
                    if let problem { Text(problem).font(.app(16)).fontWeight(.medium).fixedSize(horizontal: false, vertical: true).transition(.blurReplace) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("When you paste it, you allow this: The title and author of your books, and what you underline with the words around it, are sent through your server to \(company.who).")
                    if library.isService { Text("Your key is kept encrypted in your library, and you can remove it at any time.") } else { Text("Your key is kept on your server, and you can remove it at any time.") }
                }
                .modifier(Aside())
            }
            .frame(maxWidth: 560, alignment: .leading).padding(.horizontal, 28).padding(.vertical, 12).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onPaper()
        .animation(.smooth(duration: 0.3), value: isTrying)
        .sensoryFeedback(.error, trigger: problem != nil) { _, isWrong in isWrong }
    }

    private func step(_ number: Int, _ title: LocalizedStringKey, _ advice: LocalizedStringResource?, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(verbatim: "\(number)").font(.book(20)).foregroundStyle(Color.quiet).frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.app(18, .headline)).fontWeight(.semibold)
                    if let advice { Text(advice).font(.app(15, .subheadline)).foregroundStyle(Color.quiet) }
                }
                content()
            }
        }
    }

    private func attempt(_ key: String) async {
        guard !isTrying else { return }
        (isTrying, problem) = (true, nil)
        let wrong = await library.setKey(key, of: company)
        (isTrying, problem) = (false, wrong)
        guard wrong == nil else { return }
        mayLookUp = true
        done()
    }
}

/// The key that is kept: that it works, or what is wrong with it.
private struct OwnKey: View {
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("lookUp") private var mayLookUp: Bool?
    let ai: Plan.AI
    @State private var isShown = false
    @State private var isRemoving = false
    @State private var isWorking = false
    @State private var hasFailed = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: ai.problem == nil ? "checkmark" : "exclamationmark").font(.system(size: 30, weight: .medium)).frame(width: 84, height: 84)
                .glassEffect(.regular.tint(.surface), in: .circle)
                .scaleEffect(isShown ? 1 : 0.6).opacity(isShown ? 1 : 0).padding(.bottom, 16).accessibilityHidden(true)
            Text(ai.problem == nil ? "\(ai.name ?? "") is ready" : "Your key has stopped working").font(.book(28, .title)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            if let problem = ai.problem { Text(verbatim: problem).font(.app(16)).foregroundStyle(Color.quiet).multilineTextAlignment(.center) }
            if let ending = ai.ending { Text("The key ends in \(ending)").font(.app(16)).foregroundStyle(Color.quiet) }
            Button("Remove the key") { isRemoving = true }.font(.app(16)).fontWeight(.medium).buttonStyle(.glass).controlSize(.large).disabled(isWorking).padding(.top, 26)
        }
        .padding(.horizontal, 28).padding(.bottom, 40)
        .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.4).delay(0.15)) { isShown = true } }
        .sensoryFeedback(.success, trigger: isShown) { _, isShown in isShown && ai.problem == nil }
        .alert("Remove the key?", isPresented: $isRemoving) {
            Button("Remove", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: { Text("It is deleted from your server. You can then choose another.") }
        .alert("The key wasn’t removed", isPresented: $hasFailed) { Button("OK") {} } message: { Text("The server can’t be reached") }
    }

    private func remove() {
        isWorking = true
        Task {
            // Another company would be asked from now on, and that is for the reader to allow again.
            if await library.removeKey() { mayLookUp = nil } else { hasFailed = true }
            isWorking = false
        }
    }
}
