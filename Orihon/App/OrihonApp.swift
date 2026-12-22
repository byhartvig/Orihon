import SwiftUI

@main
struct OrihonApp: App {
    @State private var library = Library()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if library.isSignedIn { HomeView() } else { SignInView() }
            }
            .font(.app(16))
            .foregroundStyle(Color.ink)
            .tint(.accentColor)
            .environment(library)
        }
        .onChange(of: phase, initial: true) {
            if phase == .active { Task { await library.refresh() } }
        }
    }
}
