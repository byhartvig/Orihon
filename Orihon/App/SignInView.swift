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
        Form {
            Section {
                field("Server address", text: $address, .address)
                    .textContentType(.URL).keyboardType(.URL)
                field("Username", text: $username, .username)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textContentType(.password).focused($focus, equals: .password).submitLabel(.go)
            } header: {
                Text(verbatim: "Orihon").font(.book(40, .largeTitle)).foregroundStyle(Color.ink).textCase(nil).frame(maxWidth: .infinity).padding(.vertical, 20)
            } footer: {
                if let problem { Text(problem).fontWeight(.medium).foregroundStyle(Color.ink) }
            }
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
        .frame(maxWidth: 480).frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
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
