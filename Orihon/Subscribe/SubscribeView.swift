import StoreKit
import SwiftUI

/// Buys a library with Apple's own page, and makes it.
struct SubscribeView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    /// What was bought, signed by Apple, and the email of its library if there is one already.
    private struct Bought: Equatable { var signed: String; var email: String? }
    @State private var bought: Bought?
    @State private var isLooking = true
    @State private var isUnreachable = false
    @State private var hasNothing = false

    var body: some View {
        NavigationStack {
            Group {
                if let bought { LibraryForm(signed: bought.signed, email: bought.email) { dismiss() }.transition(.blurReplace) } else if isLooking { ProgressView() } else if isUnreachable {
                    ContentUnavailableView {
                        Label("The server can’t be reached", systemImage: "wifi.slash")
                    } actions: { Button("Try again") { Task { await look() } } }
                } else { shop.transition(.blurReplace) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.page)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .animation(.smooth, value: bought)
        .interactiveDismissDisabled(bought != nil)
        .task {
            await look()
            // Restored, or bought on another device.
            for await _ in Product.SubscriptionInfo.Status.updates where bought == nil { await look() }
        }
    }

    /// The one being read, or the first with a cover.
    private var book: Book? { library.current ?? library.books.first(where: \.hasCover) }

    private var shop: some View {
        // An iPhone Duo is low, closed and open. The prices are always in sight at the bottom, so what is above them has to give way.
        GeometryReader { proxy in
            SubscriptionStoreView(productIDs: Service.offered) {
                LibraryPitch(book: book, isLow: proxy.size.height < 720) { Task { await restore() } }.containerBackground(for: .subscriptionStoreHeader) {
                    ZStack(alignment: .top) {
                        Color.page
                        if let book { CoverGlow(book: book, height: 520) }
                    }
                }
            }
        }
        .tint(.ink)
        .subscriptionStoreControlStyle(.compactPicker, placement: .bottomBar)
        .subscriptionStorePolicyDestination(url: Service.terms, for: .termsOfService)
        .subscriptionStorePolicyDestination(url: Service.privacy ?? Service.terms, for: .privacyPolicy)
        .storeButton(.visible, for: .policies)
        // As large as the button that buys, if Apple draws it. It is a line below what a library gives instead.
        .storeButton(.hidden, for: .cancellation, .restorePurchases)
        .alert("No subscription was found", isPresented: $hasNothing) { Button("OK") {} }
        .onInAppPurchaseCompletion { _, result in
            // Finished when the library is there, or the next time the app is opened. Until then nothing is lost.
            if case .success(.success(let transaction)) = result { await show(transaction.jwsRepresentation) }
        }
    }

    private func look() async {
        guard bought == nil else { return }
        if let signed = await Service.bought() { await show(signed) }
        isLooking = false
    }

    private func restore() async {
        // Stopped by the reader: then there is nothing to tell.
        guard (try? await AppStore.sync()) != nil else { return }
        await look()
        hasNothing = bought == nil && !isUnreachable
    }

    private func show(_ signed: String) async {
        guard let address = Service.address else { return }
        do {
            let email = try await Server.subscribe(at: address, signed)
            (bought, isUnreachable) = (Bought(signed: signed, email: email), false)
        } catch { isUnreachable = true }
        isLooking = false
    }
}

/// The email and password of a library that was just bought. It is also how one gets in again without the password: with the subscription.
private struct LibraryForm: View {
    @Environment(Library.self) private var library
    let signed: String
    /// Of the library that is there already.
    let email: String?
    let done: () -> Void
    @State private var written = ""
    @State private var password = ""
    @State private var problem: LocalizedStringKey?
    @State private var isWorking = false
    /// The password was wrong, and the subscription is enough to choose another.
    @State private var isForgotten = false

    var body: some View {
        Form {
            Section {
                if let email { LabeledContent("Email", value: email) } else {
                    TextField("Email", text: $written).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.next)
                }
                SecureField(email != nil && !isForgotten ? "Password" : "New password", text: $password)
                    // Not `.newPassword`: the phone's own suggestion took the letters away again while they were written, all but the last.
                    .textContentType(.password).submitLabel(.go).onSubmit(go)
            } header: {
                Text(email == nil ? "Your library is ready" : "Welcome back").font(.book(28, .title)).foregroundStyle(Color.ink).textCase(nil).padding(.bottom, 12)
            } footer: {
                Group {
                    if let problem { Text(problem).font(.app(15, .subheadline)).fontWeight(.medium).foregroundStyle(Color.ink) } else {
                        Text(email == nil ? "Sign in with them on the web and on your other devices." : "Your subscription already has a library.").modifier(Aside())
                    }
                }
                .padding(.top, 4)
            }
            Section {
                VStack(spacing: 12) {
                    Button(action: go) {
                        ZStack {
                            Text(email == nil ? "Open the library" : "Sign in").opacity(isWorking ? 0 : 1)
                            if isWorking { ProgressView().tint(.ink) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StrongButton())
                    .disabled(isWorking || password.isEmpty || email == nil && written.isEmpty)
                    if email != nil, !isForgotten {
                        Button("Choose a new password") { (isForgotten, password, problem) = (true, "", nil) }.fontWeight(.medium).frame(minHeight: 44)
                    }
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
        }
        .onPaper(.surface)
        .animation(.smooth(duration: 0.25), value: problem).animation(.smooth, value: isForgotten)
        .sensoryFeedback(.error, trigger: problem) { $1 != nil }
        .sensoryFeedback(.success, trigger: library.isService) { $1 }
    }

    private func go() {
        guard !isWorking, !password.isEmpty, let address = Service.address else { return }
        let name = email ?? written.trimmingCharacters(in: .whitespaces)
        (isWorking, problem) = (true, nil)
        Task {
            defer { isWorking = false }
            do {
                if email == nil { _ = try await Server.subscribe(at: address, signed, email: name, password: password) } else if isForgotten { _ = try await Server.subscribe(at: address, signed, password: password) }
                await library.enter(try await Server.signIn(address: address, username: name, password: password))
                done()
            } catch ServerError.wrongLogin {
                problem = "Wrong password"
            } catch ServerError.status(400) {
                problem = "Write an email, and a password of at least 8 characters"
            } catch ServerError.status(402) {
                problem = "Your subscription has ended"
            } catch ServerError.status(409) {
                problem = "There is already a library with that email"
            } catch ServerError.status(429) {
                problem = "Too many attempts. Try again in a few minutes"
            } catch {
                problem = "The server can’t be reached"
            }
        }
    }
}
