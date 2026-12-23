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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Key for DeepSeek").font(.app(22, .title2)).fontWeight(.semibold)
                Text("Make a key at [platform.deepseek.com](https://platform.deepseek.com/api_keys) and paste it here.").font(.app(16))
                SecureField("Key", text: $key).textContentType(.none).submitLabel(.done).onSubmit(save).modifier(FieldLook())
                if let problem { Text(problem).font(.app(15, .subheadline)).fontWeight(.medium) }
                Text("The key is kept on your own server. The book’s title and author, and what you look up, are sent to DeepSeek.").font(.app(14, .subheadline)).foregroundStyle(Color.quiet)
                Button(action: save) {
                    ZStack {
                        Text("Save").opacity(isWorking ? 0 : 1)
                        if isWorking { ProgressView().tint(.page) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(InkButton()).disabled(isWorking || key.isEmpty).padding(.top, 4)
            }
            .frame(maxWidth: 420).padding(26).padding(.top, 10).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.page)
        .presentationCornerRadius(32)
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
