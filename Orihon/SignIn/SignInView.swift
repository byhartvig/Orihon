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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHanging = false
    @State private var isScanning = false
    /// Where this and the button are on the screen, and where the scanner opens from.
    @State private var frame = CGRect.zero
    @State private var button = CGRect.zero
    @State private var from = UnitPoint.center
    /// Set when the login has run out and only the password is needed.
    var again = false
    /// Goes straight to what there is to fill in.
    var asks = false
    /// The reader has chosen to sign in, and not just to begin.
    @State private var isAsked = false
    /// To a server of one's own, when the app also has one to subscribe to.
    @State private var usesOwn = Service.address == nil
    private var showsForm: Bool { isAsked || asks || again }
    /// To another library, when there are notes on the phone.
    @State private var other: Server.SignedIn?
    var done: () -> Void = {}

    var body: some View {
        GeometryReader { proxy in
            let space = Space(proxy)
            ZStack(alignment: .topLeading) {
                Color.blank.ignoresSafeArea()
                Group {
                    if showsForm { form(space) } else { welcome(space) }
                }
                .transition(.blurReplace)
                // An open book: the ribbon on the left page, and what there is to fill in on the right.
                .padding(.leading, space.isSpread ? space.size.width / 2 - space.safe.leading : 0)
            }
            .overlay(alignment: .topLeading) {
                // Above the name, which stands in the middle of what the camera leaves free.
                ribbon(space).position(x: space.isSpread ? space.size.width * 0.25 : (space.size.width + space.safe.leading - space.safe.trailing) / 2, y: BookmarkRibbon.size.height / 2)
                    .frame(width: space.size.width, height: space.size.height).offset(x: -space.safe.leading, y: -space.safe.top)
            }
            .overlay(alignment: .topLeading) {
                if isAsked, !asks {
                    RoundButton("Back", "chevron.left") {
                        focus = nil
                        withAnimation(.smooth) { (isAsked, problem) = (false, nil) }
                    }
                    .padding(.leading, 16).padding(.top, 8).transition(.opacity)
                }
            }
            .overlay(alignment: .topLeading) {
                // The iris is laid around what is in here, so this is what must be moved.
                ZStack {
                    if isScanning {
                        ScanView(space: space) { withAnimation(.smooth(duration: 0.4)) { isScanning = false } } done: { done() }
                            .transition(reduceMotion ? .opacity : .modifier(active: Iris(open: 0, from: from), identity: Iris(open: 1, from: from)))
                    }
                }
                .frame(width: space.size.width, height: space.size.height).offset(x: -space.safe.leading, y: -space.safe.top)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        }
        .statusBarHidden(isScanning)
        .modifier(OtherLibrary(login: $other, done: done))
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
        // It falls out of the book by its own weight.
        .task(id: isHanging) {
            guard !isHanging else { return }
            try? await Task.sleep(for: .milliseconds(again ? 300 : 700))
            isHanging = true
        }
    }

    /// How far down the ribbon hangs. It makes room for the keyboard.
    private func length(_ space: Space) -> Double {
        if space.isSpread { return min(300, space.size.height * 0.42) }
        return space.safe.top + (focus != nil ? 28 : space.size.height > 780 ? 170 : 96)
    }

    /// The same ribbon as in the books, and it can be pulled here too. Pushed up, it falls down again.
    private func ribbon(_ space: Space) -> some View {
        let long = length(space)
        return BookmarkRibbon(isMarked: isHanging, isAway: false, tip: 0, long: long, deep: min(320, long + 90), left: 0, width: 22, fraction: 0) { isHanging = $0 } sit: { _ in }
            .accessibilityHidden(true)
    }

    /// The first there is to see: a book to read at once, or the library one has.
    private func welcome(_ space: Space) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text("Orihon").font(.book(44, .largeTitle)).accessibilityAddTraits(.isHeader)
            Text("A quiet place to read").foregroundStyle(Color.quiet)
            Spacer()
            Button {
                Task {
                    await library.begin()
                    // The book opens at once: there is only one to choose.
                    library.wanted = Library.classic
                }
            } label: { Text("Start reading").frame(maxWidth: .infinity) }.buttonStyle(StrongButton())
            Button { withAnimation(.smooth) { isAsked = true } } label: { Text("Sign in").font(.app(16)).fontWeight(.medium).frame(maxWidth: .infinity) }
                .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
        }
        .padding(.horizontal, 24).padding(.bottom, 24).frame(maxWidth: 440).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func form(_ space: Space) -> some View {
        Form {
            Section {
                if again {
                    // The notes on the phone belong to this library.
                    LabeledContent("Server address", value: library.address?.host() ?? address)
                    LabeledContent("Username", value: username)
                } else {
                    if usesOwn { field("Server address", text: $address, .address).textContentType(.URL).keyboardType(.URL) }
                    field(usesOwn ? "Username" : "Email", text: $username, .username)
                        .textContentType(.username)
                }
                SecureField("Password", text: $password)
                    .textContentType(.password).focused($focus, equals: .password).submitLabel(.go)
            } footer: {
                Group {
                    if let problem { Text(problem).font(.app(15, .subheadline)).fontWeight(.medium).foregroundStyle(Color.ink).transition(.blurReplace) } else if !again {
                        if usesOwn { Text("Orihon reads the books on your own Bogreol or Audiobookshelf.").modifier(Aside()) } else {
                            Button("Use your own server") { withAnimation(.smooth) { usesOwn = true } }.font(.app(15, .subheadline)).fontWeight(.medium).foregroundStyle(Color.ink).frame(minHeight: 44)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .listRowBackground(Color.field)
            Section {
                VStack(spacing: 12) {
                    Button(action: signIn) {
                        ZStack {
                            Text("Sign in").opacity(isWorking ? 0 : 1)
                            if isWorking { ProgressView().tint(.ink) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StrongButton())
                    .disabled(isWorking || usesOwn && !again && address.isEmpty || username.isEmpty || password.isEmpty)
                    Button { scan(space) } label: { Label("Scan code", systemImage: "qrcode.viewfinder").font(.app(16)).fontWeight(.medium).frame(maxWidth: .infinity) }
                        .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { button = $0 }
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
        }
        .contentMargins(.top, space.isSpread ? max(24, space.size.height * 0.24 - space.safe.top) : length(space) - space.safe.top + 36, for: .scrollContent)
        .scrollContentBackground(.hidden).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: 440).frame(maxWidth: .infinity)
        .animation(.smooth(duration: 0.35), value: focus == nil)
        .animation(.smooth(duration: 0.25), value: problem)
        .sensoryFeedback(.error, trigger: problem) { $1 != nil }
    }

    /// The camera opens out of the button.
    private func scan(_ space: Space) {
        focus = nil
        let width = max(1, space.size.width), height = max(1, space.size.height)
        from = UnitPoint(x: (button.midX - frame.minX + space.safe.leading) / width, y: (button.midY - frame.minY + space.safe.top) / height)
        withAnimation(.smooth(duration: 0.55)) { isScanning = true }
    }

    private func field(_ label: LocalizedStringKey, text: Binding<String>, _ field: Field) -> some View {
        TextField(label, text: text)
            .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: field).submitLabel(.next)
    }

    private func signIn() {
        guard !isWorking, !password.isEmpty else { return }
        guard let url = again ? library.address : usesOwn ? Server.address(from: address) : Service.address else {
            problem = "That isn’t a web address"
            return
        }
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                let login = try await Server.signIn(address: url, username: username, password: password)
                if library.losesNotes(login) { return other = login }
                await library.enter(login)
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

/// Asks before the notes on the phone are deleted, which they are when one goes to another library.
struct OtherLibrary: ViewModifier {
    @Environment(Library.self) private var library
    @Binding var login: Server.SignedIn?
    var done: () -> Void = {}

    func body(content: Content) -> some View {
        content.alert("Go to another library?", isPresented: Binding { login != nil } set: { if !$0 { login = nil } }, presenting: login) { login in
            Button("Delete and go on", role: .destructive) {
                Task {
                    await library.enter(login)
                    done()
                }
            }
            Button("Cancel", role: .cancel) { Task { await login.server.signOut() } }
        } message: { _ in Text(library.hasOwn ? "Your notes and some of your books are only on this phone and are deleted." : "Your notes are only on this phone and are deleted.") }
    }
}

/// The iPhone's own camera can read the code too. Then the app asks first, for the link may come from anywhere.
struct SignInByLink: ViewModifier {
    @Environment(Library.self) private var library
    @State private var link: SignInLink?
    @State private var other: Server.SignedIn?
    @State private var problem: LocalizedStringResource?

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard let link = SignInLink(url.absoluteString) else { return }
                // Going to another library would delete the notes kept for this one.
                if library.isSignedIn, !library.needsLogin { problem = "Sign out first to go to another library" } else { self.link = link }
            }
            .alert("Sign in to \(link?.name ?? "")?", isPresented: Binding { link != nil } set: { if !$0 { link = nil } }, presenting: link) { link in
                Button("Sign in") { signIn(link) }
                Button("Cancel", role: .cancel) {}
            }
            .modifier(OtherLibrary(login: $other))
            .alert("You aren’t signed in", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { if let problem { Text(problem) } }
    }

    private func signIn(_ link: SignInLink) {
        Task {
            do {
                let login = try await Server.signIn(link)
                if library.losesNotes(login) { other = login } else { await library.enter(login) }
            } catch ServerError.wrongLogin { problem = "The code has expired. Make a new one" } catch { problem = "The server can’t be reached" }
        }
    }
}
