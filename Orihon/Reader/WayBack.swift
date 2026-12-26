import SwiftUI

/// What a book shows when it has lain for weeks: the last that was read, who was there, and what was underlined just before. It is only the
/// book's own words and the reader's lines, and nothing from later in the book. Every way out leads into the book.
struct WayBack: View {
    let book: Book
    let page: ReaderPage
    /// Where the reading stopped. Behind this the book lies open where the last scene begins.
    let place: ReaderPage.Position
    let recall: ReaderPage.Recall
    let print: Paper.Print
    let isOpenBook: Bool
    /// Goes to the place, or to the beginning of the scene.
    let go: (_ isPlace: Bool) -> Void
    @Environment(Library.self) private var library
    @State private var name: String?
    @State private var met: [ReaderPage.Met] = []

    /// The two that are nearest before the place. Words by themselves say nothing here.
    static func lines(_ all: [Underline], before place: ReaderPage.Position) -> [Underline] {
        Array(all.filter { $0.isPlaced && !$0.isWord && $0.fraction <= place.fraction }.suffix(2))
    }

    var body: some View {
        Group {
            if isOpenBook {
                HStack(spacing: 0) {
                    column { last }
                    column { around }.safeAreaInset(edge: .bottom) { buttons }
                }
            } else {
                column {
                    last
                    around
                }
                .safeAreaInset(edge: .bottom) { buttons }
            }
        }
        .background { PaperView(print: print).ignoresSafeArea() }
        .task(id: name) {
            guard let name else { return }
            let found = await page.met(name, before: place.location)
            if !Task.isCancelled { withAnimation(.smooth) { met = found } }
        }
    }

    private func column(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34, content: content)
                .frame(maxWidth: 480, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, isOpenBook ? 48 : 30).padding(.vertical, 40)
        }
        .scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(.center, for: .alignment)
    }

    @ViewBuilder private var last: some View {
        if let words = recall.last, !words.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if !place.chapter.isEmpty { Text(place.chapter).font(.app(14, .subheadline)).opacity(0.6).lineLimit(2) }
                Text(words).font(.book(22, .title3)).lineSpacing(7)
                // This is how far one had come.
                Ribbon(height: 34)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var around: some View {
        if let names = recall.names, !names.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(names, id: \.self) { one in
                            Button(one) { withAnimation(.smooth) { (name, met) = (one == name ? nil : one, []) } }
                                .fontWeight(one == name ? .semibold : .regular).accessibilityHint("Tells where they were met").accessibilityAddTraits(one == name ? .isSelected : [])
                        }
                    }
                    .font(.app(15, .subheadline)).buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
                }
                .scrollIndicators(.hidden).scrollClipDisabled().scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                ForEach(met) { place in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(place.id == met.first?.id ? "First · \(place.label)" : "Latest · \(place.label)").font(.app(13, .footnote)).opacity(0.6).lineLimit(1)
                        Text(place.text).font(.book(16)).lineSpacing(3)
                    }
                    .accessibilityElement(children: .combine).transition(.blurReplace)
                }
            }
        }
        ForEach(Self.lines(library.lines(in: book), before: place)) { line in
            VStack(alignment: .leading, spacing: 8) {
                Text(line.text).font(.book(17)).underline(color: .ribbon).lineSpacing(6).lineLimit(4)
                if !line.note.isEmpty { Text(line.note).font(.app(15, .subheadline)).opacity(0.6).lineLimit(3) }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            Button { go(true) } label: { Text("Continue").frame(maxWidth: .infinity) }.buttonStyle(StrongButton()).accessibilitySortPriority(1)
            Button("Read the last scene again") { go(false) }.buttonStyle(.plain).font(.app(16)).opacity(0.7).frame(minHeight: 44)
        }
        .frame(maxWidth: 340).padding(.horizontal, 30).padding(.top, 12).padding(.bottom, 12).frame(maxWidth: .infinity)
        .background {
            // The words sink into the paper before they come to the buttons.
            let paper = Color(hex: print.background)
            VStack(spacing: 0) {
                LinearGradient(colors: [paper.opacity(0), paper], startPoint: .top, endPoint: .bottom).frame(height: 28)
                paper
            }
            .padding(.top, -28).ignoresSafeArea().allowsHitTesting(false)
        }
    }
}
