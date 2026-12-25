import SwiftUI
import UIKit

/// Asked by iOS each time the phone is turned. SwiftUI has nothing for it.
final class Turned: NSObject, UIApplicationDelegate {
    /// The way up the page is held. Nil when it may turn.
    static var held: UIInterfaceOrientationMask? {
        didSet {
            guard held != oldValue else { return }
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows {
                    var top = window.rootViewController
                    while let next = top?.presentedViewController { top = next }
                    top?.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
            }
        }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.held ?? .allButUpsideDown }
}

/// Keeps a book the way up it has while it is open, when the reader wants that.
struct Held: ViewModifier {
    let isHeld: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: isHeld, initial: true) { Turned.held = isHeld ? Self.now : nil }
            .onDisappear { Turned.held = nil }
    }

    private static var now: UIInterfaceOrientationMask {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return switch (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.effectiveGeometry.interfaceOrientation {
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: .portrait
        }
    }
}
