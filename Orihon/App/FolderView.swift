import SwiftUI

/// A collection of books as a folder of clear glass. The books stand in it and can be seen through its front, and their tops stick out.
struct FolderIcon: View {
    let books: [Book]
    /// Held over by a book that is about to be put in it.
    var isOpen = false
    static let width: CGFloat = 156

    var body: some View {
        let width = Self.width
        ZStack(alignment: .bottom) {
            FolderBack().fill(LinearGradient(colors: [Color(light: 0xE9E9E9, dark: 0x303030), Color(light: 0xD6D6D6, dark: 0x1F1F1F)], startPoint: .top, endPoint: .bottom))
                .frame(width: width, height: 118)
            // The first lies in front, a little askew like the others.
            ForEach(Array(books.prefix(3).enumerated().reversed()), id: \.element.id) { place, book in
                Cover(book: book)
                    .frame(width: 72)
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                    .rotationEffect(.degrees([-3, 5, -8][place] * (isOpen ? 1.6 : 1)), anchor: .bottom)
                    .offset(x: [-4, 34, -38][place], y: [-20, -26, -24][place] - (isOpen ? 14 : 0))
            }
            Color.clear
                .frame(width: width, height: 88)
                .glassEffect(.clear, in: .rect(cornerRadius: 20, style: .continuous))
                // The front leans towards the one who puts something in.
                .scaleEffect(x: isOpen ? 1.05 : 1, y: isOpen ? 0.88 : 1, anchor: .bottom)
        }
        .frame(width: width, height: 142, alignment: .bottom)
        .animation(.spring(duration: 0.35, bounce: 0.35), value: isOpen)
        .accessibilityHidden(true)
    }
}

/// The back of the folder, with its tab at the upper left.
private nonisolated struct FolderBack: Shape {
    func path(in rect: CGRect) -> Path {
        let corner: CGFloat = 18, tab = rect.width * 0.36, step: CGFloat = 13
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - corner))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + tab, y: rect.minY), radius: corner * 0.8)
        // The tab slopes gently down to the rest of the edge.
        path.addLine(to: CGPoint(x: rect.minX + tab, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.minX + tab + step * 2, y: rect.minY + step), control1: CGPoint(x: rect.minX + tab + step, y: rect.minY), control2: CGPoint(x: rect.minX + tab + step, y: rect.minY + step))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY + step), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: corner)
        path.closeSubpath()
        return path
    }
}

/// The folders side by side on the shelf. A cover can be dragged into one.
struct FolderRow: View {
    @Environment(Library.self) private var library
    let covers: Namespace.ID
    let open: (Folder) -> Void
    @State private var target: Folder.ID?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 22) {
                ForEach(library.folders) { folder in
                    Button { open(folder) } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            FolderIcon(books: library.books(in: folder), isOpen: target == folder.id).matchedTransitionSource(id: Step.folder(folder.id), in: covers)
                            Text(folder.name).font(.app(15, .subheadline)).fontWeight(.medium).lineLimit(1).padding(.leading, 4)
                        }
                        .frame(width: FolderIcon.width).contentShape(.rect)
                    }
                    .buttonStyle(CoverButton())
                    .dropDestination(for: String.self) { ids, _ in
                        let new = ids.filter { library.book($0)?.isPaper == false }
                        if !new.isEmpty { library.put(new, in: folder) }
                        return !new.isEmpty
                    } isTargeted: { isOver in
                        if isOver { target = folder.id } else if target == folder.id { target = nil }
                    }
                    .accessibilityLabel("\(folder.name), \(library.books(in: folder).count) books")
                }
            }
            .padding(.horizontal, 24)
        }
        .scrollIndicators(.hidden).scrollClipDisabled()
        .sensoryFeedback(.impact(weight: .light), trigger: target) { $1 != nil }
        .padding(.horizontal, -24)
    }
}

/// What is in a collection.
struct FolderPage: View {
    @Environment(Library.self) private var library
    let id: Folder.ID
    let shown: Book.ID?
    let covers: Namespace.ID
    let open: (Book.ID) -> Void
    @State private var isEditing = false
    @State private var isDeleting = false
    /// Whether the name has been rolled away, and stands in the bar instead.
    @State private var isPast = false

    var body: some View {
        if let folder = library.folder(id) {
            let books = library.books(in: folder)
            GeometryReader { proxy in
                let space = Space(proxy)
                ScrollView {
                    VStack(spacing: 0) {
                        if !books.isEmpty {
                            FolderIcon(books: books).padding(.bottom, 24)
                            Text(folder.name).font(.book(29, .title)).lineLimit(3).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                            Text(books.count == 1 ? "1 book" : "\(books.count) books").font(.app(16)).foregroundStyle(Color.ink.opacity(0.75)).padding(.top, 6)
                        }
                        BookGrid(books: books, shown: shown, covers: covers, folder: folder, open: open).padding(.top, 36)
                    }
                    .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 24)
                    // Reaches far up, so no edge of it is seen when the page is pulled down.
                    .background(alignment: .top) {
                        if let first = books.first { CoverGlow(book: first, height: 760).frame(width: space.size.width).offset(x: (space.safe.trailing - space.safe.leading) / 2, y: -300) }
                    }
                }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 200 } action: { isPast = $1 }
            }
            .background(Color.page)
            .overlay { if books.isEmpty { ContentUnavailableView("No books yet", systemImage: "folder") } }
            .navigationTitle(isPast || books.isEmpty ? folder.name : "").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Edit", systemImage: "pencil") { isEditing = true }
                        let away = library.books(in: folder).filter { $0.isReadable && !library.onPhone.contains($0.id) }
                        if !away.isEmpty { Button("Keep on this phone", systemImage: "arrow.down.to.line") { library.fetch(all: away) } }
                        Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
                    }
                }
            }
            .sheet(isPresented: $isEditing) { FolderForm(folder: folder) }
            .alert("Delete the collection?", isPresented: $isDeleting) {
                Button("Delete", role: .destructive) { library.delete(folder) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("The books stay on the shelf.") }
        }
    }
}

/// Covers next to each other, on the shelf and in a collection. A cover held down can be put in a collection, or be dragged there.
struct BookGrid: View {
    @Environment(Library.self) private var library
    let books: [Book]
    let shown: Book.ID?
    let covers: Namespace.ID
    var folder: Folder?
    let open: (Book.ID) -> Void
    private struct New: Identifiable { let id: Book.ID }
    @State private var new: New?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 150), spacing: 18)], spacing: 18) {
            ForEach(books) { book in
                Button { open(book.id) } label: {
                    Cover(book: book).modifier(Ring(isChosen: book.id == shown, radius: Cover.radius)).matchedTransitionSource(id: Step.book(book.id, from: folder?.id), in: covers).contentShape(.rect)
                }
                .buttonStyle(CoverButton())
                .contextMenu { if !book.isPaper { menu(book) } }
                // iOS draws what is dragged outside the page, where the library isn't known.
                .draggable(book.isPaper ? "" : book.id) { Cover(book: book).frame(width: 84).environment(library) }
                .scrollTransition { cover, phase in cover.scaleEffect(phase.isIdentity ? 1 : 0.94) }
                .accessibilityLabel("\(book.title), \(book.author)").accessibilityAddTraits(book.id == shown ? .isSelected : [])
            }
        }
        .sheet(item: $new) { FolderForm(folder: nil, chosen: [$0.id]) }
    }

    @ViewBuilder private func menu(_ book: Book) -> some View {
        if let folder {
            Button("Take out of \(folder.name)", systemImage: "folder.badge.minus") { library.take([book.id], outOf: folder) }
        }
        let others = library.folders.filter { $0.id != folder?.id && !$0.books.contains(book.id) }
        Menu("Add to collection", systemImage: "folder.badge.plus") {
            ForEach(others) { other in Button(other.name) { library.put([book.id], in: other) } }
            Button("New collection", systemImage: "plus") { new = New(id: book.id) }
        }
    }
}

/// The name of a collection and the books in it.
struct FolderForm: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    /// Nil for a new one.
    let folder: Folder?
    @State private var name: String
    @State private var chosen: [Book.ID]
    @State private var problem: LocalizedStringResource?
    @State private var isWorking = false
    @FocusState private var isNaming: Bool

    init(folder: Folder?, chosen: [Book.ID] = []) {
        self.folder = folder
        _name = State(initialValue: folder?.name ?? "")
        _chosen = State(initialValue: folder?.books ?? chosen)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    TextField("Name", text: $name).font(.book(28, .title)).focused($isNaming).submitLabel(.done)
                    if let problem { Text(problem).font(.app(15, .subheadline)).fontWeight(.medium) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 120), spacing: 16)], spacing: 16) {
                        ForEach(library.books.filter { !$0.isPaper }) { book in pick(book) }
                    }
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.immediately)
            .onPaper()
            .navigationTitle(folder == nil ? "New collection" : "Edit collection").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                // As a confirmation iOS would fill it with black.
                ToolbarItem(placement: .topBarTrailing) {
                    if isWorking { ProgressView() } else { Button("Save", systemImage: "checkmark", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || chosen.isEmpty) }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
        .onAppear { if folder == nil { isNaming = true } }
    }

    private func pick(_ book: Book) -> some View {
        let isChosen = chosen.contains(book.id)
        return Button { if isChosen { chosen.removeAll { $0 == book.id } } else { chosen.append(book.id) } } label: {
            Cover(book: book)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.page).frame(width: 26, height: 26)
                        .background(Color.ink, in: .circle).padding(7).scaleEffect(isChosen ? 1 : 0.4).opacity(isChosen ? 1 : 0)
                }
                .opacity(isChosen ? 1 : 0.55)
                .animation(.spring(duration: 0.3, bounce: 0.4), value: isChosen)
        }
        .buttonStyle(CoverButton())
        .accessibilityLabel("\(book.title), \(book.author)").accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func save() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            problem = await library.save(folder, name: name.trimmingCharacters(in: .whitespacesAndNewlines), books: chosen)
            if problem == nil { dismiss() }
        }
    }
}
