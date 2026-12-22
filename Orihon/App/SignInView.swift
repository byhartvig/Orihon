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
        ScrollView {
            VStack(spacing: 12) {
                Text(verbatim: "Orihon").font(.book(40, .largeTitle)).padding(.bottom, 20)
                field("Server address", text: $address, .address)
                    .textContentType(.URL).keyboardType(.URL)
                field("Username", text: $username, .username)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textContentType(.password).focused($focus, equals: .password).submitLabel(.go).modifier(FieldLook())
                if let problem {
                    Text(problem).font(.app(15, .subheadline)).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
                Button(action: signIn) {
                    ZStack {
                        Text("Sign in").opacity(isWorking ? 0 : 1)
                        if isWorking { ProgressView() }
                    }
                    .fontWeight(.semibold).frame(maxWidth: .infinity).frame(height: 32)
                }
                .buttonStyle(.glassProminent)
                .disabled(isWorking || address.isEmpty || username.isEmpty || password.isEmpty)
                .padding(.top, 8)
            }
            .frame(maxWidth: 360)
            .padding(24)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center) { height, _ in height }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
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

    private func field(_ label: LocalizedStringKey, text: Binding<String>, _ field: Field) -> some View {
        TextField(label, text: text)
            .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: field).submitLabel(.next).modifier(FieldLook())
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

private struct FieldLook: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 16).frame(height: 50).background(Color.surface, in: .rect(cornerRadius: 14, style: .continuous))
    }
}
