import SwiftUI

@main
struct OrihonApp: App {
    @UIApplicationDelegateAdaptor private var turned: Turned
    @State private var library = Library.shared
    @Environment(\.scenePhase) private var phase

    init() {
        // Shared beside the app, or by somebody who was here before the page was. Otherwise it is found when the app is opened.
        Self.listen()
        Task { await Testing.watchForUnrest() }
        if Service.address != nil { Task { await Service.listen(for: .shared) } }
    }

    private nonisolated static func listen() {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in if UIApplication.shared.applicationState != .background { Library.shared.save() } }
        }, SavedPage.word as CFString, nil, .deliverImmediately)
    }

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
            } else {
                library.leave()
                library.tellWidgets()
            }
        }
    }

    /// A book opened here from another app, before there is a shelf for it.
    private func begin(with file: URL) {
        guard file.isFileURL else { return }
        Task {
            await library.begin()
            library.add([file])
        }
    }

    private func window(_ first: Book.ID?) -> some View {
        Group {
            if Testing.showsWidgets { WidgetSamples() } else if library.isOpen { HomeView(first: first) } else { SignInView().onOpenURL(perform: begin) }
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
