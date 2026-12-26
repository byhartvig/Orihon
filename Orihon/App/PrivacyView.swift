import SwiftUI

/// Where everything is, and what is sent on. Whoever wants to know more about a line here can see it in the code.
struct PrivacyView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lookUp") private var mayLookUp: Bool?
    /// What was just chosen, until the server has answered.
    @State private var finds: Bool?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Notes, lines and bookmarks", value: phone)
                    LabeledContent("How fast you read", value: phone)
                    LabeledContent("Books and your place in them", value: library.isHere ? phone : server)
                    if library.isSignedIn { LabeledContent("Web pages you save", value: server) }
                    if library.keepsReading { LabeledContent("When you read", value: server) }
                    if let policy = Service.privacy { Link("Privacy policy", destination: policy) }
                } footer: { Text("No ads, and nothing follows you.") }
                if let plan = library.plan, plan.canFind == true {
                    Section {
                        Toggle("Find missing covers and genres", isOn: Binding { finds ?? plan.finds ?? false } set: { isOn in
                            finds = isOn
                            Task {
                                _ = await library.setFinds(isOn)
                                finds = nil
                            }
                        })
                    } footer: { Text(FindPrivacy.text) }
                }
                if library.canLookUp {
                    Section {
                        Toggle("Look up what you underline", isOn: Binding { mayLookUp == true } set: { mayLookUp = $0 })
                    } footer: {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(LookUpPrivacy.text)
                            // On a server of one's own it is chosen there.
                            if !library.isService { Text("Your server may also ask DeepSeek for covers and genres that are missing. It sends the title and the author.") }
                        }
                    }
                }
            }
            .onPaper(.surface)
            .navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done", systemImage: "checkmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task { await library.lookAtPlan() }
    }

    private var phone: String { String(localized: "On this phone") }
    private var server: String { library.isService ? String(localized: "In your library") : String(localized: "On your server") }
}

enum LookUpPrivacy {
    static let text: LocalizedStringResource = "The passage, the words around it, the title and the author are sent through your server to DeepSeek, an AI company in China. Nothing else is."
}
