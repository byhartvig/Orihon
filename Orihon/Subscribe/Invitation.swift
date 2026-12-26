import SwiftUI

/// Shows what a library is, to someone who has begun to read without one. Only at a good moment: when a book has just been put away, or
/// more of one's own have come on the shelf. Never the first time the app is opened, a week apart at least, and three times in all.
struct Invitation: ViewModifier {
    @Environment(Library.self) private var library
    let isReading: Bool
    @AppStorage("invitedAt") private var last = 0.0
    @AppStorage("invitations") private var count = 0
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .onChange(of: isReading) { if !isReading { invite() } }
            .onChange(of: library.adding == nil) { if library.adding == nil { invite() } }
            .sheet(isPresented: $isShown) { SubscribeView() }
    }

    private func invite() {
        guard isTime else { return }
        Task {
            // The book is put away first.
            try? await Task.sleep(for: .seconds(0.9))
            guard isTime, !isReading else { return }
            (last, count, isShown) = (Date.now.timeIntervalSince1970, count + 1, true)
        }
    }

    private var isTime: Bool {
        guard Service.address != nil, library.isHere, !isShown, count < 3, Date.now.timeIntervalSince1970 - last > 7 * 86400 else { return false }
        // There is something to lose: ten minutes of reading, or books of one's own.
        return Testing.invites || library.secondsHere >= 600 || library.ownCount >= 3
    }
}

/// What stands above the plans: the reader's own book with its ribbon, and what a library gives it.
struct LibraryPitch: View {
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let book: Book?
    let isLow: Bool
    let restore: () -> Void
    @State private var isHanging = false

    var body: some View {
        VStack(spacing: 0) {
            // Beside each other where there isn't height enough for one above the other.
            let isBeside = isLow && book != nil, top = isBeside ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 0))
            top {
                if let book {
                    Cover(book: book).frame(width: isLow ? 84 : 132)
                        .background(alignment: .bottomTrailing) { Ribbon(height: isLow ? 50 : 74).padding(.trailing, isLow ? 9 : 14).offset(y: isHanging ? isLow ? 30 : 46 : -20) }
                        .shadow(color: .black.opacity(0.16), radius: 22, y: 12)
                        .padding(.bottom, isLow ? 30 : 62)
                } else { Ribbon(height: 84).padding(.bottom, 22) }
                VStack(alignment: isBeside ? .leading : .center, spacing: 10) {
                    Text("Take your books with you").font(.book(isLow ? 25 : 31, .title)).accessibilityAddTraits(.isHeader)
                    Text(verbatim: now).font(.app(16)).foregroundStyle(Color.quiet)
                }
                .multilineTextAlignment(isBeside ? .leading : .center)
            }
            VStack(alignment: .leading, spacing: isLow ? 12 : 16) {
                gain("Safe if you lose your phone", "iphone.slash")
                gain("Same page on the web", "book.pages")
                gain("Search inside every book", "text.magnifyingglass")
                gain("Still yours if you stop", "books.vertical")
            }
            .padding(.top, isLow ? 8 : 28)
            Button("Restore purchases", action: restore).buttonStyle(.plain).font(.app(15)).foregroundStyle(Color.quiet).frame(minHeight: 44).padding(.top, 12)
        }
        // Apple's page gives it less height than it needs when it is low, and lets it be rolled. Without this the cover gives way.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 28).padding(.top, isLow ? 4 : 20).padding(.bottom, 20).frame(maxWidth: .infinity)
        .task {
            guard !reduceMotion else { return isHanging = true }
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.spring(duration: 0.7, bounce: 0.45)) { isHanging = true }
        }
    }

    private func gain(_ text: LocalizedStringKey, _ symbol: String) -> some View {
        Label { Text(text).font(.app(16)).fontWeight(.medium).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 28) }
    }

    /// Only what is true of this reader.
    private var now: String {
        let seconds = library.secondsHere, count = library.ownCount
        if seconds >= 600 { return String(localized: "You have read for \(Pace.text(Double(seconds) / 60)). For now it is only on this phone.") }
        return count > 1 ? String(localized: "Your \(count) books are only on this phone.") : String(localized: "For now they are only on this phone.")
    }
}
