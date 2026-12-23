import SwiftUI

/// The key the server needs to find things out. It is asked for the first time it is missing, and kept on the server.
struct KeyView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    /// What was asked for, once there is a key.
    let then: () -> Void
    @State private var key = ""
    @State private var problem: LocalizedStringKey?
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Key", text: $key).textContentType(.none).submitLabel(.done).onSubmit(save)
                } footer: {
                    VStack(alignment: .leading, spacing: 10) {
                        if let problem { Text(problem).fontWeight(.medium).foregroundStyle(Color.ink) }
                        Text("Make a key at [platform.deepseek.com](https://platform.deepseek.com/api_keys) and paste it here.")
                        Text("The key is kept on your own server. The book’s title and author, and what you look up, are sent to DeepSeek.")
                    }
                }
            }
            .onPaper(.surface)
            .navigationTitle("Key for DeepSeek").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    if isWorking { ProgressView() } else { Button("Save", systemImage: "checkmark", action: save).disabled(key.isEmpty) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard !isWorking, !key.isEmpty else { return }
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                try await library.setKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
                then()
            } catch ServerError.status(400) {
                problem = "DeepSeek doesn’t accept the key"
            } catch {
                problem = "The key couldn’t be saved"
            }
        }
    }
}
