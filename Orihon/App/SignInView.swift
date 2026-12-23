import SwiftUI

struct SignInView: View {
    private enum Field { case address, username, password }

    @Environment(Library.self) private var library
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var problem: LocalizedStringKey?
    @State private var isWorking = false
    @FocusState private var focus: Field?
    /// Set when the login has run out and only the password is needed.
    var again = false
    var done: () -> Void = {}

    var body: some View {
        GeometryReader { proxy in
            let space = Space(proxy)
            if space.isSpread {
                // The book on the left page, and what there is to fill in on the right.
                HStack(spacing: space.bookFold?.width ?? 0) {
                    book(200).frame(maxWidth: .infinity, maxHeight: .infinity)
                    form(withBook: false)
                }
            } else {
                form(withBook: true)
            }
        }
        .background(Color.page)
        .onSubmit {
            switch focus {
            case .address: focus = .username
            case .username: focus = .password
            default: signIn()
            }
        }
        .onAppear {
            guard again else { return }
            address = library.address?.absoluteString ?? ""
            username = library.username
            focus = .password
        }
    }

    /// The picture of the app's icon, as it lies on the Home Screen.
    private func book(_ size: CGFloat) -> some View {
        Image(.book).resizable().frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.225, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.14), radius: size * 0.16, y: size * 0.09)
            .accessibilityLabel("Orihon").accessibilityAddTraits(.isImage)
    }

    private func form(withBook: Bool) -> some View {
        Form {
            Section {
                field("Server address", text: $address, .address)
                    .textContentType(.URL).keyboardType(.URL)
                field("Username", text: $username, .username)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textContentType(.password).focused($focus, equals: .password).submitLabel(.go)
            } header: {
                // It makes room for the keyboard.
                if withBook { book(focus == nil ? 128 : 72).frame(maxWidth: .infinity).padding(.top, focus == nil ? 48 : 8).padding(.bottom, focus == nil ? 44 : 24) }
            } footer: {
                if let problem { Text(problem).font(.app(15, .subheadline)).fontWeight(.medium).foregroundStyle(Color.ink).padding(.top, 4).transition(.blurReplace) }
            }
            .listRowBackground(Color.surface)
            Section {
                Button(action: signIn) {
                    ZStack {
                        Text("Sign in").opacity(isWorking ? 0 : 1)
                        if isWorking { ProgressView().tint(.page) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(InkButton())
                .disabled(isWorking || address.isEmpty || username.isEmpty || password.isEmpty)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: 440).frame(maxWidth: .infinity)
        .animation(.smooth(duration: 0.35), value: focus == nil)
        .animation(.smooth(duration: 0.25), value: problem)
        .sensoryFeedback(.error, trigger: problem) { $1 != nil }
    }

    private func field(_ label: LocalizedStringKey, text: Binding<String>, _ field: Field) -> some View {
        TextField(label, text: text)
            .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: field).submitLabel(.next)
    }

    private func signIn() {
        guard !isWorking, !password.isEmpty else { return }
        guard let url = Server.address(from: address) else {
            problem = "That isn’t a web address"
            return
        }
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                try await library.signIn(address: url, username: username, password: password)
                done()
            } catch ServerError.wrongLogin {
                problem = "Wrong username or password"
            } catch ServerError.status(429) {
                problem = "Too many attempts. Try again in a few minutes"
            } catch ServerError.notAServer {
                problem = "There is no Bogreol or Audiobookshelf at that address"
            } catch {
                problem = "The server can’t be reached"
            }
        }
    }
}
