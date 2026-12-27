import StoreKit
import SwiftUI

/// The library one subscribes to: how full it is, and the ways to change or leave it.
struct AccountView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var isManaging = false
    @State private var isGrowing = false
    @State private var isLeaving = false
    @State private var isWorking = false
    @State private var password = ""
    @State private var problem: LocalizedStringResource?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Email", value: library.username)
                    if let plan = library.plan {
                        LabeledContent("Used", value: plan.room.map { $0 > 0 ? String(localized: "\(size(plan.used)) of \(size($0))") : size(plan.used) } ?? size(plan.used))
                    }
                    if library.plan?.needsMore == true { Button("Get more room") { isGrowing = true } }
                    if library.plan?.seller == "apple" { Button("Change or cancel") { isManaging = true } }
                } footer: {
                    if library.plan?.room == 0 { Text("Your subscription has ended. You can still read your books, but not add any.").modifier(Aside()) }
                }
                // The owner of a server hasn't bought it, and deletes it where it is.
                if library.plan?.seller != nil {
                    Section { Button("Delete account", role: .destructive) { isLeaving = true }.disabled(isWorking) }
                }
            }
            .onPaper(.surface)
            .navigationTitle("Account").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { if isWorking { ProgressView() } else { Button("Done", systemImage: "checkmark") { dismiss() } } } }
        }
        .presentationDetents([.medium, .large])
        .task { await library.lookAtPlan() }
        .sheet(isPresented: $isGrowing) {
            SubscriptionStoreView(productIDs: [Service.larger])
                .tint(.ink)
                .subscriptionStorePolicyDestination(url: Service.terms, for: .termsOfService)
                .subscriptionStorePolicyDestination(url: Service.privacy ?? Service.terms, for: .privacyPolicy)
                .storeButton(.visible, for: .policies)
                .onInAppPurchaseCompletion { _, result in
                    guard case .success(.success(let found)) = result, case .verified(let transaction) = found else { return }
                    await library.tellBought(found.jwsRepresentation)
                    await transaction.finish()
                    isGrowing = false
                }
        }
        .manageSubscriptionsSheet(isPresented: $isManaging)
        .onChange(of: isManaging) {
            guard !isManaging else { return }
            Task { if let bought = await Service.bought() { await library.tellBought(bought) } }
        }
        .alert("Delete your account?", isPresented: $isLeaving) {
            SecureField("Password", text: $password)
            Button("Delete", role: .destructive, action: leave)
            Button("Cancel", role: .cancel) { password = "" }
        } message: {
            Text(library.plan?.seller == "apple" ? "Your books, your notes and everything else in your library are deleted. This can’t be undone. Your subscription is with Apple and goes on until you cancel it." : "Your books, your notes and everything else in your library are deleted. This can’t be undone.")
        }
        .alert("Your account wasn’t deleted", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { if let problem { Text(problem) } }
    }

    private func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(.app)) }

    private func leave() {
        let word = password
        (password, isWorking) = ("", true)
        Task {
            problem = await library.deleteAccount(word)
            isWorking = false
        }
    }
}

/// Asks once, before the server sends anything about the books to an AI.
struct MayFind: ViewModifier {
    @Environment(Library.self) private var library
    @State private var isAsking = false

    private static var isCovered: Bool {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.contains { $0.presentedViewController != nil }
    }

    func body(content: Content) -> some View {
        content
            .task(id: library.isService || library.keepsReading) {
                await library.lookAtPlan()
                guard library.isService, library.plan?.asksToFind == true else { return }
                // Not on top of anything: a question that is put while the purchase is still being put away never comes up.
                repeat { try? await Task.sleep(for: .seconds(1)) } while !Task.isCancelled && Self.isCovered
                if !Task.isCancelled { isAsking = true }
            }
            .alert("Find missing covers and genres?", isPresented: $isAsking) {
                Button("Allow") { Task { _ = await library.setFinds(true) } }
                Button("Don’t allow", role: .cancel) { Task { _ = await library.setFinds(false) } }
            } message: { Text(FindPrivacy.text(library.plan?.ai)) }
    }
}

enum FindPrivacy {
    static func text(_ ai: Plan.AI?) -> LocalizedStringResource { "The title and author of books that lack them are sent to \(AICompany.who(ai))." }
}
