import PhotosUI
import SwiftUI

/// What is known about a book, to be corrected. Bogreol and Audiobookshelf both keep it.
struct EditBookView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State private var details: BookDetails
    @State private var photo: PhotosPickerItem?
    @State private var cover: UIImage?
    @State private var problem: LocalizedStringResource?
    @State private var isWorking = false

    init(book: Book) {
        self.book = book
        _details = State(initialValue: BookDetails(book))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let choice = CoverChoice(book: book, cover: cover)
                    PhotosPicker(selection: $photo, matching: .images) { choice }
                    .buttonStyle(.plain)
                }
                .listRowBackground(Color.clear)
                Section {
                    row("Title", $details.title)
                    row("Author", $details.author)
                    row("Series", $details.series)
                    row("Number", $details.number).keyboardType(.decimalPad)
                } footer: {
                    if let problem { Text(problem).modifier(Aside()) } else { Text("Separate several authors with commas").modifier(Aside()) }
                }
                Section("Description") { TextField("Description", text: $details.about, axis: .vertical).lineLimit(3...12) }
            }
            .scrollDismissesKeyboard(.interactively)
            .onPaper(.surface)
            .navigationTitle("Edit details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    if isWorking { ProgressView() } else { Button("Save", systemImage: "checkmark", action: save).disabled(details.title.trimmingCharacters(in: .whitespaces).isEmpty) }
                }
            }
        }
        .onChange(of: photo) {
            Task {
                guard let data = try? await photo?.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                // A photo is far larger than any cover is shown.
                let scale = min(1, 1600 / max(image.size.width, image.size.height))
                cover = await image.byPreparingThumbnail(ofSize: CGSize(width: image.size.width * scale, height: image.size.height * scale))
            }
        }
    }

    private func row(_ label: LocalizedStringKey, _ text: Binding<String>) -> some View {
        LabeledContent(label) { TextField(label, text: text).multilineTextAlignment(.trailing) }
    }

    private func save() {
        isWorking = true
        Task {
            defer { isWorking = false }
            problem = await library.change(book, to: details, cover: cover?.jpegData(compressionQuality: 0.85))
            if problem == nil { dismiss() }
        }
    }
}

/// Made beforehand, because Apple's picker doesn't promise to draw it on the main thread.
private struct CoverChoice: View {
    let book: Book
    let cover: UIImage?

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if let cover {
                    Color.clear.aspectRatio(2 / 3, contentMode: .fit).overlay { Image(uiImage: cover).resizable().scaledToFill() }.clipShape(.rect(cornerRadius: Cover.radius, style: .continuous))
                } else {
                    Cover(book: book)
                }
            }
            .frame(width: 120)
            Text("Choose a cover").font(.app(15, .subheadline)).foregroundStyle(Color.quiet)
        }
        .frame(maxWidth: .infinity)
    }
}
