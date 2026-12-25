import SwiftUI

/// Where everything is, and what is sent on. Whoever wants to know more about a line here can see it in the code.
struct PrivacyView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lookUp") private var mayLookUp: Bool?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Notes, lines and bookmarks", value: phone)
                    LabeledContent("How fast you read", value: phone)
                    LabeledContent("Books and your place in them", value: server)
                    LabeledContent("Web pages you save", value: server)
                    if library.keepsReading { LabeledContent("When you read", value: server) }
                } footer: { Text("No ads, and nothing follows you.") }
                if library.canLookUp {
                    Section {
                        Toggle("Look up what you underline", isOn: Binding { mayLookUp == true } set: { mayLookUp = $0 })
                    } footer: {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(LookUpPrivacy.text)
                            Text("Your server also asks DeepSeek for covers and genres that are missing. It sends the title and the author.")
                        }
                    }
                }
            }
            .onPaper(.surface)
            .navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done", systemImage: "checkmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var phone: String { String(localized: "On this phone") }
    private var server: String { String(localized: "On your server") }
}

enum LookUpPrivacy {
    static let text: LocalizedStringResource = "The passage, the words around it, the title and the author are sent to DeepSeek through your server. Nothing else is."
}
