import SwiftUI

@main
struct OrihonApp: App {
    @State private var library = Library.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        Group {
            WindowGroup { window(nil) }
            // Another one on an open iPhone Duo, with a book in it. iOS decides where it is, and one can place them side by side.
            WindowGroup(for: Book.ID.self) { book in window(book.wrappedValue) }
        }
        .onChange(of: phase, initial: true) {
            Testing.note("the app is \(phase)")
            if phase == .active {
                Task {
                    await library.refresh()
                    library.save()
                }
            } else { library.tellWidgets() }
        }
    }

    private func window(_ first: Book.ID?) -> some View {
        Group {
            if Testing.showsWidgets { WidgetSamples() } else if library.isSignedIn { HomeView(first: first) } else { SignInView() }
        }
        .font(.app(16))
        .modifier(Opening())
        .modifier(SignInByLink())
        .foregroundStyle(Color.ink)
        .tint(.ink)
        .environment(library)
        .environment(\.locale, .app)
    }
}
