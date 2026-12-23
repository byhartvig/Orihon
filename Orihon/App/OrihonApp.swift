import SwiftUI

@main
struct OrihonApp: App {
    @State private var library = Library.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if Testing.showsWidgets { WidgetSamples() } else if library.isSignedIn { HomeView() } else { SignInView() }
            }
            .font(.app(16))
            .modifier(Opening())
            .modifier(SignInByLink())
            .foregroundStyle(Color.ink)
            .tint(.ink)
            .environment(library)
            .environment(\.locale, .app)
        }
        .onChange(of: phase, initial: true) {
            if phase == .active { Task { await library.refresh() } } else { library.tellWidgets() }
        }
    }
}
