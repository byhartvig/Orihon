import SwiftUI
import UniformTypeIdentifiers

/// "Orihon" among the apps one can share a page with. It keeps the page, says so for a moment, and is gone.
@objc(ShareController)
final class ShareController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let state = ShareState(), host = UIHostingController(rootView: ShareView(state: state))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task {
            let isKept = await keep()
            withAnimation(.bouncy(duration: 0.4)) { state.isKept = isKept }
            UINotificationFeedbackGenerator().notificationOccurred(isKept ? .success : .error)
            UIAccessibility.post(notification: .announcement, argument: String(localized: ShareView.words(isKept)))
            try? await Task.sleep(for: .seconds(isKept ? 1.1 : 2))
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private func keep() async -> Bool {
        let providers = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        // What Safari tells has the page in it, and the link hasn't.
        let isPage = { (provider: NSItemProvider) in provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) }
        for provider in providers.filter(isPage) + providers.filter({ !isPage($0) }) {
            if let page = await Self.page(in: provider), SavedPage.address(from: page.url) != nil, (try? page.keep()) != nil {
                SavedPage.tell()
                return true
            }
        }
        return false
    }

    private static func page(in provider: NSItemProvider) async -> SavedPage? {
        await withCheckedContinuation { done in
            if provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { @Sendable item, _ in
                    let said = (item as? [String: Any])?[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any]
                    done.resume(returning: (said?["url"] as? String).map { SavedPage(url: $0, html: said?["html"] as? String) })
                }
            } else if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in done.resume(returning: url.map { SavedPage(url: $0.absoluteString) }) }
            } else {
                done.resume(returning: nil)
            }
        }
    }
}

@Observable final class ShareState { var isKept: Bool? }

private struct ShareView: View {
    let state: ShareState

    static func words(_ isKept: Bool) -> LocalizedStringResource { isKept ? "On your shelf soon" : "There is no page to save" }

    var body: some View {
        VStack {
            if let isKept = state.isKept {
                Label { Text(Self.words(isKept)) } icon: { Image(systemName: isKept ? "checkmark" : "exclamationmark").fontWeight(.semibold) }
                    .font(.headline)
                    .padding(.horizontal, 24).frame(minHeight: 56)
                    .glassEffect(.regular, in: .capsule)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 48)
    }
}
