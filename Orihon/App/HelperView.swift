import SwiftUI

/// Who looks things up. Slid from one to the next like Apple's own switch; one without a key asks for it there and then.
struct HelperView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    /// What was asked for, once there is someone to do it.
    var then: (() -> Void)?
    @State private var helper = Helper.deepseek
    /// What the server says. Nil until it has.
    @State private var now: Helpers?
    @State private var key = ""
    @State private var isChanging = false
    @State private var problem: LocalizedStringKey?
    @State private var isWorking = false
    @State private var done = 0

    private var hasKey: Bool { now?.saved.contains(helper.rawValue) == true }
    private var isChosen: Bool { now?.chosen == helper.rawValue }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Look things up with", selection: $helper) { ForEach(Helper.allCases, id: \.self) { Text(verbatim: $0.name) } }
                        .pickerStyle(.segmented).controlSize(.large)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                Section {
                    if now == nil {
                        if problem == nil { ProgressView().frame(maxWidth: .infinity) }
                    } else if hasKey, !isChanging {
                        saved
                    } else {
                        HStack(spacing: 12) {
                            SecureField("Key", text: $key).textContentType(.none).submitLabel(.done).onSubmit(save)
                            if key.isEmpty {
                                PasteButton(payloadType: String.self) { texts in Task { @MainActor in paste(texts.first ?? "") } }
                                    .labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(.ink)
                            }
                        }
                        Link(destination: helper.keys) {
                            HStack {
                                Text("Get a key from \(helper.name)")
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.quiet)
                            }
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 10) {
                        if let problem { Text(problem).fontWeight(.medium).foregroundStyle(Color.ink).transition(.blurReplace) }
                        Text("The key is kept on your server. The book’s title and author, and what you look up, are sent to \(helper.name).").contentTransition(.opacity)
                    }
                }
                .listRowBackground(Color.surface)
            }
            .onPaper()
            .navigationTitle("Looking things up").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking { ProgressView() } else { Button("Save", systemImage: "checkmark", action: save).disabled(now == nil || (key.isEmpty && (!hasKey || isChanging))) }
                }
            }
        }
        .animation(.smooth(duration: 0.3), value: helper)
        .animation(.smooth(duration: 0.3), value: now)
        .animation(.smooth(duration: 0.3), value: isChanging)
        .animation(.smooth(duration: 0.3), value: problem)
        .sensoryFeedback(.selection, trigger: helper)
        .sensoryFeedback(.success, trigger: done)
        .sensoryFeedback(.error, trigger: problem) { $1 != nil }
        .presentationDetents([.medium, .large])
        .onChange(of: helper) { (key, problem, isChanging) = ("", nil, false) }
        .task {
            do {
                let found = try await library.helpers()
                helper = found.chosen.flatMap { Helper(rawValue: $0) } ?? helper
                now = found
            } catch ServerError.status(404) {
                problem = "Your server can’t do this"
            } catch {
                problem = "The server can’t be reached"
            }
        }
    }

    @ViewBuilder private var saved: some View {
        HStack {
            Text(isChosen ? "In use" : "Ready to use")
            Spacer()
            Image(systemName: isChosen ? "checkmark.circle.fill" : "checkmark.circle").foregroundStyle(isChosen ? Color.ink : Color.quiet).contentTransition(.symbolEffect(.replace))
        }
        .accessibilityElement(children: .combine)
        Button("Change the key") { isChanging = true }
        Button("Remove the key", role: .destructive, action: remove).foregroundStyle(Color.ink)
    }

    private func paste(_ text: String) {
        key = text
        save()
    }

    private func save() {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines), helper = helper
        guard !isWorking, !key.isEmpty || hasKey else { return }
        work {
            now = try await library.choose(helper, key: key)
            done += 1
            // Long enough to see who was chosen.
            try? await Task.sleep(for: .milliseconds(500))
            dismiss()
            then?()
        }
    }

    private func remove() {
        let helper = helper
        work { now = try await library.forget(helper) }
    }

    private func work(_ doing: @escaping () async throws -> Void) {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                try await doing()
                (key, isChanging) = ("", false)
            } catch ServerError.status(400) {
                problem = "\(helper.name) doesn’t accept the key"
            } catch {
                problem = "The key couldn’t be saved"
            }
        }
    }
}
