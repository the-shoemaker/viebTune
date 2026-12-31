import SwiftUI

/// Short messages at the bottom that go away by themselves.
struct Notice: View {
    /// How far it stays from the bottom of the window.
    var lift: CGFloat = 104
    @Bindable private var store = LibraryStore.shared

    var body: some View {
        ZStack {
            if let text = store.notice {
                HStack(spacing: 12) {
                    Text(text).multilineTextAlignment(.center)
                    if let offer = store.offer { Button(offer.title) { Haptics.tap(); store.notice = nil; offer.run() }.buttonStyle(.plain).fontWeight(.bold).padding(.vertical, 8).contentShape(Rectangle()).padding(.vertical, -8) }
                }
                    .font(.scaled(size: 13, weight: .medium))
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .glassEffect(.regular, in: .capsule)
                    .onTapGesture { store.notice = nil }
                    // Grows out of its own spot and shrinks back into it.
                    .transition(Platform.reduceMotion ? .opacity : AnyTransition(.blurReplace).combined(with: .scale(scale: 0.72)).combined(with: .opacity))
                    .id(text)
                    #if os(iOS)
                    .padding(.horizontal, 20)
                    #else
                    .padding(.bottom, lift)
                    #endif
                    .task(id: text) {
                        AccessibilityNotification.Announcement(text).post()
                        try? await Task.sleep(for: .seconds(store.offer == nil ? 5 : 8))
                        if !Task.isCancelled { store.notice = nil }
                    }
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: store.notice)
    }
}

/// What has to be confirmed before it happens. The same everywhere: what, what it means, and a red button that says it again.
struct Question {
    let title: String, message: String, verb: String
    /// Nothing is lost by it, so the button isn't red.
    var isHarmless = false
    /// A second way to go about it.
    var other: (title: String, run: @MainActor () -> Void)?
    let run: @MainActor () -> Void

    @MainActor static func removeDownload(_ item: Item, then: @escaping @MainActor () -> Void = {}) -> Question {
        Question(title: say("Remove the download of “\(item.title)”?"), message: say("The music stays on your server."), verb: say("Remove")) { Haptics.drop(); withAnimation { Downloads.shared.remove(item) }; then() }
    }
}

struct Asks: ViewModifier {
    @Binding var question: Question?
    func body(content: Content) -> some View {
        content.alert(question?.title ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { q in
            if let other = q.other { Button(other.title, action: other.run) }
            Button(q.verb, role: q.isHarmless ? nil : .destructive, action: q.run)
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
    }
}

extension View {
    func asks(_ question: Binding<Question?>) -> some View { modifier(Asks(question: question)) }
}

/// A button that asks first.
struct AskButton<Label: View>: View {
    let question: Question
    @ViewBuilder let label: Label
    @State private var asked: Question?
    var body: some View { Button(role: .destructive) { asked = question } label: { label }.asks($asked) }
}
extension AskButton where Label == Text {
    init(_ title: String, _ question: Question) { self.init(question: question) { Text(title) } }
}

/// The big red ones at the end of a form.
struct DeleteButton: View {
    let title: String, question: Question
    var body: some View {
        AskButton(question: question) {
            Text(title).fontWeight(.semibold).foregroundStyle(.red).frame(maxWidth: .infinity)
                #if os(iOS)
                .frame(height: 50)
                #else
                .frame(height: 34)
                #endif
                .background(.red.opacity(0.14), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }
}

/// New playlist, rename and delete dialogs.
struct Prompts: ViewModifier {
    /// Below the big player, which shows them itself while it's open: only one place at a time can.
    /// Asked in here and not by the page: opening or closing the player would build that anew, just when the finger lets go.
    var isPage = false
    private var active: Bool { !isPage || !nav.stage }
    @Bindable private var nav = Navigator.shared
    @State private var name = ""
    private var store: LibraryStore { .shared }

    private var isBlank: Bool { LibraryStore.name(name) == nil }
    // The name stays in the question while it goes away.
    private var renames: String { if case .rename(let p) = nav.prompt, p.kind == .collection { say("Rename Collection") } else { say("Rename Playlist") } }
    private var deletes: String { if case .delete(let p) = nav.prompt { say("Delete “\(p.title)”?") } else { say("Delete This?") } }

    private func shown(_ match: @escaping (Navigator.Prompt) -> Bool) -> Binding<Bool> {
        Binding(get: { active && nav.prompt.map(match) ?? false }, set: { if !$0, active { nav.prompt = nil } })
    }

    func body(content: Content) -> some View {
        folders(content)
            .onChange(of: nav.prompt?.id) {
                switch nav.prompt {
                case .rename(let p): name = p.title
                case .renameFolder(let f): name = f.name
                case .newPlaylist(_, _, let wanted, _): name = wanted
                case nil: break
                default: name = ""
                }
            }
            .alert("New Playlist", isPresented: shown { if case .newPlaylist = $0 { true } else { false } }, presenting: nav.prompt) { prompt in
                TextField("Name", text: $name)
                Button("Create") { if case .newPlaylist(let tracks, let home, _, let folder) = prompt { store.createPlaylist(name, tracks: tracks, on: home, in: folder) } }.disabled(isBlank)
                Button("Cancel", role: .cancel) {}
            }
            .alert("New Collection", isPresented: shown { if case .newCollection = $0 { true } else { false } }, presenting: nav.prompt) { prompt in
                TextField("Name", text: $name)
                Button("Create") { if case .newCollection(let item) = prompt { store.createCollection(name, with: item) } }.disabled(isBlank)
                Button("Cancel", role: .cancel) {}
            }
            .alert(renames, isPresented: shown { if case .rename = $0 { true } else { false } }, presenting: nav.prompt) { prompt in
                TextField("Name", text: $name)
                Button("Rename") { if case .rename(let p) = prompt { store.rename(p, to: name) } }.disabled(isBlank)
                Button("Cancel", role: .cancel) {}
            }
            .alert(deletes, isPresented: shown { if case .delete = $0 { true } else { false } }, presenting: nav.prompt) { prompt in
                Button("Delete", role: .destructive) { if case .delete(let p) = prompt {
                    let gone: Route? = Route(p)
                    nav.path.removeAll { $0 == gone }
                    if nav.section == gone { nav.section = p.kind == .collection ? (p.subtype == "artist" ? .artistCollections : .albumCollections) : .playlists }
                    store.delete(p)
                } }
                Button("Cancel", role: .cancel) {}
            } message: { prompt in
                if case .delete(let p) = prompt { Text(p.kind == .playlist && Downloads.shared.state(of: p) != .none ? "It’s removed from your server, for all your devices, and so is its download here. The music stays." : "It’s removed from your server, for all your devices. The music stays.") }
            }
            .modifier(Asks(question: Binding(get: { if active, case .ask(let q) = nav.prompt { q } else { nil } }, set: { if $0 == nil, active { nav.prompt = nil } })))
            .modifier(PlaylistSheets(active: active))
            .modifier(SongInfoSheet(active: active))
            .sheet(isPresented: Binding(get: { active && nav.addsJellyfin }, set: { if !$0, active { nav.addsJellyfin = false } })) { JellyfinSignIn() }
    }

    /// On their own, as the compiler gives up on all of them together.
    private func folders(_ content: Content) -> some View {
        content
            .alert("New Folder", isPresented: shown { if case .newFolder = $0 { true } else { false } }, presenting: nav.prompt) { prompt in
                TextField("Name", text: $name)
                Button("Create") {
                    guard case .newFolder(let list) = prompt, let name = LibraryStore.name(name) else { return }
                    let id = PlaylistFolders.shared.make(name, with: list?.ratingKey)
                    if list == nil { nav.open(.playlistFolder(id: id)) }
                }.disabled(isBlank)
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                if SettingsSync.shared.isOn { Text("It’s the same on all your devices.") }
                else { Text("Folders are kept on this \(Platform.device). To have them on all your devices, turn on the sync under Settings › Servers.") }
            }
            .alert("Rename Folder", isPresented: shown { if case .renameFolder = $0 { true } else { false } }, presenting: nav.prompt) { prompt in
                TextField("Name", text: $name)
                Button("Rename") { if case .renameFolder(let f) = prompt, let name = LibraryStore.name(name) { PlaylistFolders.shared.rename(f.id, to: name) } }.disabled(isBlank)
                Button("Cancel", role: .cancel) {}
            }
    }
}

/// Before the first sign-in, or when no server can be found. Always dark, in the colours of the icon.
struct WelcomeView: View {
    private var store: LibraryStore { .shared }
    @State private var asked: Question?
    private var signOut: Question { Question(title: say("Sign out?"), message: say("Downloads, history and everything else that belongs to your sign-in is removed from this \(Platform.device). Your music stays on the server."), verb: say("Sign Out")) { store.signOut() } }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let size = min(geo.size.width * 1.12, geo.size.height * 0.94)
                Record().frame(width: size, height: size).position(x: geo.size.width / 2, y: geo.size.height * 0.5)
            }
            VStack(spacing: 10) {
                Text(AppInfo.name).font(.scaled(size: 36, weight: .bold))
                Text(line).font(.scaled(size: 16)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                buttons.padding(.top, 18)
            }
            .contentTransition(.opacity)
            .animation(.smooth(duration: 0.3), value: store.phase)
            .frame(maxWidth: 340)
            .padding(.horizontal, 30)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [Color(red: 0.21, green: 0.135, blue: 0.155), Color(red: 0.075, green: 0.045, blue: 0.055)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .asks($asked)
        #if os(iOS)
        .overlay(alignment: .top) { Notice().padding(.top, 12) }
        #endif
        #if os(macOS)
        // Up to the top edge, with only the window buttons on it. The empty item gives the bar the same height as the library's.
        .toolbar { ToolbarItem { Color.clear.frame(width: 1, height: 1) }.sharedBackgroundVisibility(.hidden) }
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #endif
    }

    private var line: String {
        switch store.phase {
        case .signedOut, .ready: say("The music on your own server.")
        case .waitingForSignIn: Platform.name == "iOS" ? say("Waiting for your approval…") : say("Approve the sign-in in your browser, then come back here.")
        case .failed(let reason): reason
        case .connecting: say("Connecting to your server…")
        }
    }

    /// The same height in every state, so the record stays where it is.
    @ViewBuilder private var buttons: some View {
        VStack(spacing: 12) {
            switch store.phase {
            case .signedOut:
                Button { store.beginSignIn() } label: { wide(say("Sign In with Plex")) }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
                Button { Navigator.shared.addsJellyfin = true } label: { wide(say("Connect to Jellyfin…")) }.buttonStyle(QuietButton())
            case .waitingForSignIn:
                ProgressView().controlSize(.small).frame(maxHeight: .infinity)
                Button { store.cancelSignIn() } label: { wide(say("Cancel")) }.buttonStyle(QuietButton())
            case .failed:
                Button { store.isSignedIn ? store.start() : store.beginSignIn() } label: { wide(say("Try Again")) }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
                Menu {
                    if store.isSignedIn { Button("Sign Out…", role: .destructive) { asked = signOut } }
                    if store.hasPlex || !store.isSignedIn { Button("Connect to Jellyfin…") { Navigator.shared.addsJellyfin = true } }
                    else { Button("Sign In with Plex") { store.beginSignIn() } }
                    if !store.isSignedIn { Button("Back") { store.cancelSignIn() } }
                } label: { wide(say("Other Options")) }.buttonStyle(QuietButton()).menuIndicator(.hidden)
            case .connecting, .ready: ProgressView().controlSize(.small).frame(maxHeight: .infinity)
            }
        }
        .fontWeight(.semibold)
        .frame(height: Platform.name == "iOS" ? 104 : 80)
    }

    private func wide(_ text: String) -> some View { Text(text).frame(maxWidth: Platform.name == "iOS" ? .infinity : 200) }
}

/// The record of the icon, big and slowly turning under a light that stands still.
struct Record: View {
    /// Off for a picture of it, which would cut the shadow off.
    var hasShadow = true
    @State private var began = Date.now
    @State private var stopped: Date?
    #if os(macOS)
    /// Left open behind another window, it would keep the Mac busy for nobody.
    @Environment(\.controlActiveState) private var window
    private var turns: Bool { window != .inactive && !Platform.reduceMotion }
    #else
    private var turns: Bool { !Platform.reduceMotion }
    #endif

    var body: some View {
        // So slow that thirty pictures a second are plenty.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !turns)) { now in
            record(turned: ((stopped ?? now.date).timeIntervalSince(began) * 9).truncatingRemainder(dividingBy: 360))
        }
        .accessibilityHidden(true)
        // Goes on where it stood.
        .onChange(of: turns, initial: true) {
            if !turns { stopped = stopped ?? .now } else if let since = stopped { began += Date.now.timeIntervalSince(since); stopped = nil }
        }
    }

    private func record(turned: Double) -> some View {
        ZStack {
            // Drawn twice as big: turned at its own size, the fine grooves would look dotted.
            GeometryReader { g in
                disc.frame(width: g.size.width * 2, height: g.size.height * 2).scaleEffect(0.5).rotationEffect(.degrees(turned)).position(x: g.size.width / 2, y: g.size.height / 2)
            }
            AngularGradient(stops: [.init(color: .white.opacity(0), location: 0), .init(color: .white.opacity(0.55), location: 0.11), .init(color: .white.opacity(0), location: 0.2),
                                    .init(color: .black.opacity(0.16), location: 0.36), .init(color: .white.opacity(0), location: 0.52), .init(color: .white.opacity(0.55), location: 0.61),
                                    .init(color: .white.opacity(0), location: 0.7), .init(color: .black.opacity(0.16), location: 0.86), .init(color: .white.opacity(0), location: 1)], center: .center)
                .blendMode(.sourceAtop)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(hasShadow ? 0.35 : 0), radius: 40, y: 22)
    }

    private var disc: some View {
        Canvas { context, size in
            let k = min(size.width, size.height) / 100, middle = CGPoint(x: 50 * k, y: 50 * k)
            func ring(_ outer: CGFloat, _ inner: CGFloat) -> Path {
                var path = Path()
                path.addArc(center: middle, radius: outer * k, startAngle: .degrees(-68), endAngle: .degrees(248), clockwise: false)
                path.addArc(center: middle, radius: inner * k, startAngle: .degrees(248), endAngle: .degrees(-68), clockwise: true)
                path.closeSubpath()
                return path
            }
            context.fill(ring(49, 9), with: .color(Color(red: 0.937, green: 0.902, blue: 0.847)))
            // Grooves, with the quieter gaps between songs.
            for i in 0..<34 where ![7, 15, 24].contains(i) {
                let r = 21 + CGFloat(i) * 0.79
                var line = Path()
                line.addArc(center: middle, radius: r * k, startAngle: .degrees(-68), endAngle: .degrees(248), clockwise: false)
                context.stroke(line, with: .color(Color(red: 0.141, green: 0.086, blue: 0.102).opacity(0.1)), lineWidth: max(1, 0.2 * k))
            }
            var triangle = Path()
            triangle.move(to: CGPoint(x: 36 * k, y: 2 * k)); triangle.addLine(to: CGPoint(x: 64 * k, y: 2 * k)); triangle.addLine(to: CGPoint(x: 50 * k, y: 35 * k))
            triangle.closeSubpath()
            context.fill(triangle, with: .color(Color(red: 0.27, green: 0.33, blue: 0.47)))
        }
    }
}

struct JellyfinSignIn: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("jellyfinAddress") private var address = ""
    @State private var name = ""
    @State private var password = ""
    @State private var code: String?
    @State private var problem: String?
    @State private var work: Task<Void, Never>?
    private enum Field { case address, name, password }
    @FocusState private var field: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address", text: $address, prompt: Text("192.168.1.5 or music.example.com"))
                        #if os(iOS)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled().submitLabel(.next).focused($field, equals: .address).onSubmit { field = .name }
                    TextField("Name", text: $name).textContentType(.username).autocorrectionDisabled().submitLabel(.next).focused($field, equals: .name).onSubmit { field = .password }
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Password", text: $password).textContentType(.password).submitLabel(.go).focused($field, equals: .password).onSubmit(signIn)
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) }
                    else if let code { Text("Enter **\(code)** under Quick Connect in another Jellyfin app.").font(.body) }
                }
                Section {
                    Button("Use Quick Connect Instead") {
                        run { try await JellyfinAccount.quickConnect(address) { code = $0 } }
                    }
                    .disabled(address.isEmpty || work != nil)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Connect to Jellyfin")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if work != nil { ProgressView().controlSize(.small) } else { Button("Sign In", action: signIn).disabled(address.isEmpty || name.isEmpty) }
                }
            }
        }
        #if os(macOS)
        .frame(width: 440, height: 330)
        #endif
        .onAppear { field = address.isEmpty ? .address : .name }
        .onChange(of: problem) { if let problem { AccessibilityNotification.Announcement(problem).post() } }
        .onDisappear { work?.cancel() }
    }

    private func signIn() { run { try await JellyfinAccount.signIn(address, name: name, password: password) } }

    private func run(_ ask: @escaping () async throws -> MusicServer) {
        guard work == nil, !address.isEmpty else { return }
        problem = nil; code = nil
        work = Task {
            do {
                let server = try await ask()
                guard !Task.isCancelled else { return }
                dismiss()
                Task { await LibraryStore.shared.add(server) }
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
            work = nil
        }
    }
}
