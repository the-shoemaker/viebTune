#if !STORE
import SwiftUI

/// Under search results: what Lidarr can fetch that isn't in your library yet.
struct RequestShelf: View {
    let text: String
    /// Nothing was found in the library either: then this says so when Lidarr has nothing.
    var alone = false
    private var lidarr: Lidarr { .shared }
    private var store: LibraryStore { .shared }
    @AppStorage("coverWidth") private var size = CoverSize.standard
    @State private var found: Lidarr.Results?
    @State private var looked = false
    @State private var signsIn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if lidarr.state == .needsSignIn {
                HStack(spacing: 10) {
                    Image(systemName: "lock").foregroundStyle(.secondary)
                    Text("Sign in to Lidarr to find music that isn’t in your library.").foregroundStyle(.secondary)
                    Button("Sign In…") { signsIn = true }.buttonStyle(SoftButton(small: true))
                }
                .font(.scaled(size: 13))
                .padding(.horizontal, pageMargin)
                .frame(maxWidth: .infinity, alignment: alone ? .center : .leading)
                .frame(minHeight: alone ? 240 : 0)
            } else if let found, !found.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Not in Your Library").font(.scaled(size: 19, weight: .bold))
                    Text("From Lidarr").font(.scaled(size: 13, weight: .medium)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, pageMargin)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(found.artists + found.albums) { one in
                            RequestCard(found: one, width: size.shelf) { Task { await lidarr.request(one) } }
                        }
                    }
                    .padding(.horizontal, pageMargin)
                    #if os(macOS)
                    .padding(.bottom, 12)
                    #endif
                }
                #if os(iOS)
                .scrollClipDisabled()
                #endif
            } else if !looked {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking in Lidarr…").foregroundStyle(.secondary) }
                    .font(.scaled(size: 13)).padding(.horizontal, pageMargin)
                    .frame(maxWidth: .infinity, alignment: alone ? .center : .leading)
                    .frame(minHeight: alone ? 240 : 0)
            } else if alone {
                ContentUnavailableView.search(text: text).frame(minHeight: 320)
            }
        }
        .animation(.smooth(duration: 0.3), value: found?.albums.map(\.id))
        .sheet(isPresented: $signsIn) { LidarrSignIn() }
        .task(id: "\(text)|\(lidarr.isConnected)") {
            looked = false
            // Lidarr asks MusicBrainz, which takes a moment: only once typing stops.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            let result = await lidarr.find(text, leavingOut: (store.albums ?? [], store.artists ?? []))
            guard !Task.isCancelled else { return }
            found = result; looked = true
        }
        // Downloads move on while you look.
        .task(id: lidarr.waits) {
            while lidarr.waits, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                await lidarr.loadQueue()
            }
        }
        .alert("Couldn’t Request", isPresented: Binding(get: { lidarr.lastError != nil }, set: { _ in }), actions: { Button("OK") { lidarr.clearError() } }, message: { Text(lidarr.lastError ?? "") })
    }
}

/// A picture from Lidarr or the Cover Art Archive: the first that loads, faded in.
struct RemoteCover: View {
    let urls: [URL]
    var isArtist = false
    var corner: CGFloat = 10
    @State private var image: PlatformImage?

    var body: some View {
        // The picture lies on top instead of beside: a tall one would otherwise make the whole cover taller.
        Rectangle().fill(.primary.opacity(0.07)).overlay {
            if let image {
                #if os(macOS)
                Image(nsImage: image).resizable().scaledToFill().transition(.opacity)
                #else
                Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
                #endif
            } else {
                Image(systemName: isArtist ? "music.mic" : "music.note").font(.scaled(size: 26, weight: .light)).foregroundStyle(.tertiary)
            }
        }
        .clipShape(isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: corner, style: .continuous)))
        .task(id: urls) {
            guard image == nil else { return }
            let found = await Lidarr.shared.picture(urls)
            withAnimation(.easeOut(duration: 0.25)) { image = found }
        }
    }
}

/// A cover from Lidarr with its request button underneath.
struct RequestCard: View {
    let found: Lidarr.Found
    let width: CGFloat
    let request: () -> Void
    private var lidarr: Lidarr { .shared }
    private var isArtist: Bool { found.kind == .artist }

    var body: some View {
        VStack(alignment: isArtist ? .center : .leading, spacing: 2) {
            RemoteCover(urls: found.covers, isArtist: isArtist)
            .aspectRatio(1, contentMode: .fit)
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            .padding(.bottom, 6)
            Text(found.title).font(.scaled(size: 13, weight: .medium)).lineLimit(1)
            Text(isArtist ? say("Artist") : found.artist).font(.scaled(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            Text(facts).font(.scaled(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            // A whole artist is a lot: asked first, in a bubble that comes out of the button itself.
            RequestButton(progress: lidarr.progress(of: found), isArtist: isArtist, asksFirst: isArtist && found.lidarrID == nil ? found.title : nil, room: width, action: request).padding(.top, 6)
        }
        .frame(width: width, alignment: isArtist ? .center : .leading)
        .accessibilityElement(children: .combine)
    }

    private var facts: String {
        if isArtist { return say("All albums") }
        let text = [found.year, found.type].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        return text.isEmpty ? " " : text
    }
}

/// Says where a request stands. It keeps its width through all of it, and never gets wider than its cover.
private struct RequestButton: View {
    let progress: Lidarr.Progress
    let isArtist: Bool
    /// The artist's name, when pressing should ask before requesting everything.
    var asksFirst: String? = nil
    /// How wide the cover above is.
    let room: CGFloat
    let action: () -> Void
    @State private var asking = false
    #if os(macOS)
    private static let widest: CGFloat = 108
    private var size: CGFloat { 11.5 }
    #else
    private static let widest: CGFloat = 128
    private var size: CGFloat { room < 110 ? 12 : 13 }
    #endif

    var body: some View {
        Button { if asksFirst != nil { asking = true } else { action() } } label: {
            ZStack {
                if progress == .asking { ProgressView().controlSize(.mini).transition(swap) }
                else {
                    HStack(spacing: 4) {
                        Image(systemName: symbol).font(.scaled(size: size - 1, weight: .semibold))
                        // Under small covers the sign alone says it.
                        if room >= 84 { Text(title).monospacedDigit().contentTransition(.numericText(value: share ?? 0)) }
                    }
                    .fixedSize()
                    // The percentage counts up in place, everything else changes as a whole.
                    .id(symbol).transition(swap)
                }
            }
        }
        .buttonStyle(RequestPill(width: min(room, Self.widest), size: size, share: share))
        .disabled(!canAsk)
        .animation(.smooth(duration: 0.35), value: progress)
        .help(help)
        .accessibilityLabel(spoken)
        .confirmationDialog("Request everything by \(asksFirst ?? "")?", isPresented: $asking, titleVisibility: .visible) {
            Button("Request All Albums") { action() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Lidarr looks for all their albums, and new ones when they come out.") }
        .task { // for screenshots: VIEBTUNE_SHOW="search:juniper askall" presses the artist's button, "requestall" requests everything shown
            guard AppInfo.isDemo, let steps = AppInfo.env["VIEBTUNE_SHOW"] else { return }
            if asksFirst != nil, steps.contains("askall") { try? await Task.sleep(for: .seconds(2)); asking = true }
            if canAsk, steps.contains("requestall") { try? await Task.sleep(for: .seconds(4)); action() }
        }
    }

    private var swap: AnyTransition { Platform.reduceMotion ? .opacity : AnyTransition(.blurReplace) }
    private var share: Double? { if case .downloading(let share) = progress { share } else { nil } }
    private var canAsk: Bool { progress == .none || progress == .failed }
    private var title: String {
        switch progress {
        case .none: say("Request")
        case .asking: say("Requesting")
        case .requested: say("Requested")
        case .downloading(let share): "\(Int(share * 100)) %"
        case .done: say("Soon")
        case .failed: say("Try Again")
        }
    }
    private var spoken: String {
        switch progress {
        case .downloading: say("Downloading, \(title)")
        case .done: say("Downloaded, coming soon")
        default: title
        }
    }
    private var symbol: String {
        switch progress {
        case .none: "plus"
        case .asking, .requested: "checkmark"
        case .downloading: "arrow.down"
        case .done: "clock"
        case .failed: "arrow.clockwise"
        }
    }
    private var help: String {
        switch progress {
        case .none: isArtist ? say("Ask Lidarr for all their albums") : say("Ask Lidarr for this album")
        case .requested: say("Lidarr is looking for it")
        case .downloading: say("Lidarr is downloading it")
        case .done: say("Downloaded. Your server shows it once it has looked at the music folder.")
        default: ""
        }
    }
}

/// Soft like the other small buttons, but as wide as it's told, and it fills up while something downloads.
private struct RequestPill: ButtonStyle {
    let width: CGFloat
    let size: CGFloat
    let share: Double?
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    #if os(macOS)
    private let height: CGFloat = 24
    #else
    private let height: CGFloat = 30
    #endif

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.scaled(size: size, weight: .medium))
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .lineLimit(1)
            .frame(width: width, height: height)
            .background(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: width * min(max(share ?? 0, 0), 1)) }
            .background(.primary.opacity(configuration.isPressed ? 0.16 : hovering && isEnabled ? 0.12 : 0.08))
            .clipShape(Capsule())
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

// MARK: - Settings

/// Connecting Lidarr, step by step: where it is and its key; then, if Cloudflare is in front, getting past it.
struct RequestSettings: View {
    private var lidarr: Lidarr { .shared }
    @AppStorage("lidarrTyped") private var address = ""
    @State private var key = ""
    @State private var tokenID = ""
    @State private var tokenSecret = ""
    @State private var signsIn = false
    @State private var leaving = false
    @FocusState private var focus: Field?
    private enum Field { case address, key, tokenID, tokenSecret }

    var body: some View {
        PartPage("Requests") {
            if !lidarr.isOn { connect }
            else if lidarr.state == .needsSignIn { gate }
            else { connected }
        }
        // On the page: the row that asks goes away along with what it disconnects.
        .confirmationDialog("Disconnect Lidarr?", isPresented: $leaving) {
            Button("Disconnect", role: .destructive) { lidarr.disconnect() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Search stops showing music that isn’t in your library. What you requested keeps downloading in Lidarr.") }
        .sheet(isPresented: $signsIn) { LidarrSignIn() }
    }

    private var disconnect: some View { PartAction("Disconnect Lidarr", "Disconnect…", destroys: true) { leaving = true }.spot("Disconnect") }

    // Step one: where it is.
    @ViewBuilder private var connect: some View {
        PartCard("Connect Lidarr", note: "With Lidarr, search also shows music that isn’t on your server yet, and you can ask for it. Lidarr downloads it into your music folder, and your server picks it up.") {
            SetupField(title: "Address", note: "As you open Lidarr in a browser, like lidarr.example.com or 192.168.1.5:8686.") {
                TextField("Address", text: $address, prompt: Text(verbatim: "lidarr.example.com"))
                    .focused($focus, equals: .address).submitLabel(.next).onSubmit { focus = .key }
                    #if os(iOS)
                    .keyboardType(.URL).textInputAutocapitalization(.never).textContentType(.URL)
                    #endif
            } tap: { focus = .address }
            .spot("Address")
            SetupField(title: "API Key", note: "In Lidarr under Settings › General › Security.") {
                HStack(spacing: 8) {
                    SecureField("API Key", text: $key, prompt: Text("32 letters and numbers"))
                        .focused($focus, equals: .key).submitLabel(.go).onSubmit(start)
                    PasteInto(text: $key)
                }
            } tap: { focus = .key }
            .spot("API Key")
        }
        VStack(alignment: .leading, spacing: 12) {
            Button(action: start) {
                HStack(spacing: 8) {
                    if lidarr.state == .checking { ProgressView().controlSize(.small) }
                    Text(lidarr.state == .checking ? "Connecting…" : "Connect")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButton())
            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || key.trimmingCharacters(in: .whitespaces).isEmpty || lidarr.state == .checking)
            if case .failed(let why) = lidarr.state { SetupProblem(text: why).padding(.horizontal, PartStyle.inset) }
        }
    }

    // Step two, only with Cloudflare or the like in front.
    @ViewBuilder private var gate: some View {
        PartCard(lidarr.address) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield").font(.title3).foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cloudflare is in front of Lidarr").fontWeight(.semibold)
                    Text("Lidarr answers, but Cloudflare wants you to sign in first. Do it once in a small browser, and \(AppInfo.name) keeps the pass.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            Button { signsIn = true } label: { Text("Sign In with Browser").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButton()).padding(.vertical, 5)
                .spot("Sign In with Browser")
        }
        PartCard("Or Without a Browser", note: "A Cloudflare Access service token never runs out. Create one under Zero Trust › Access › Service Auth, and allow it in your Lidarr application’s policy.") {
            SetupField(title: "Client ID", note: nil) {
                TextField("Client ID", text: $tokenID, prompt: Text(verbatim: "….access"))
                    .focused($focus, equals: .tokenID).submitLabel(.next).onSubmit { focus = .tokenSecret }
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            } tap: { focus = .tokenID }
            .spot("Client ID")
            SetupField(title: "Client Secret", note: nil) {
                HStack(spacing: 8) {
                    SecureField("Client Secret", text: $tokenSecret).focused($focus, equals: .tokenSecret).submitLabel(.go).onSubmit(useToken)
                    PasteInto(text: $tokenSecret)
                }
            } tap: { focus = .tokenSecret }
            .spot("Client Secret")
            PartAction("Use Service Token", "Connect", action: useToken).disabled(tokenID.isEmpty || tokenSecret.isEmpty)
            if lidarr.lastTokenFailed { SetupProblem(text: say("Cloudflare doesn’t let this token through. Check that your Lidarr application allows it (Service Auth).")) }
        }
        PartCard { disconnect }
    }

    // Done: where it goes, and in what quality.
    @ViewBuilder private var connected: some View {
        @Bindable var lidarr = lidarr
        PartCard("Lidarr") {
            LabeledContent("Address", value: lidarr.address).spot("Address")
            LabeledContent("Status") {
                switch lidarr.state {
                case .connected(let version): PartStatus(say("Connected") + (version.isEmpty ? "" : " · " + version), .good)
                case .checking: PartStatus("Checking…", .busy)
                case .failed(let why): PartStatus(why, .problem)
                default: EmptyView()
                }
            }
            .spot("Status")
            if lidarr.hasToken { LabeledContent("Cloudflare") { Text("Service token") } }
        }
        if !lidarr.folders.isEmpty {
            PartCard("New Requests", note: "Your server should look in this folder, so what Lidarr downloads shows up in your library.") {
                PartPicker("Music Folder", selection: $lidarr.folderPath) { ForEach(lidarr.folders) { Text($0.path).tag($0.path) } }.spot("Music Folder")
                PartPicker("Quality", selection: $lidarr.qualityID) {
                    Text("Folder’s Default").tag(0)
                    ForEach(lidarr.qualities) { Text($0.name).tag($0.id) }
                }
                .spot("requests/Quality")
                PartPicker("Releases", selection: $lidarr.metadataID) {
                    Text("Folder’s Default").tag(0)
                    ForEach(lidarr.metadatas) { Text($0.name).tag($0.id) }
                }
                .spot("Releases")
            }
        }
        PartCard {
            PartAction("Check Connection", "Check") { Task { await lidarr.refresh() } }.spot("Check Again")
            disconnect
        }
    }

    private func start() {
        focus = nil
        Task { await lidarr.connect(address, key: key) }
    }

    private func useToken() {
        focus = nil
        Task { await lidarr.useToken(id: tokenID, secret: tokenSecret) }
    }
}

/// A field with its name above it, and a line of help below. The whole row puts the cursor in the field.
private struct SetupField<Field: View>: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey?
    @ViewBuilder let field: Field
    let tap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            field
                .labelsHidden()
                .autocorrectionDisabled()
                #if os(macOS)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                #else
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 10, style: .continuous))
                #endif
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
    }
}

/// Puts what was copied into the field: keys are long and easy to get wrong by hand.
private struct PasteInto: View {
    @Binding var text: String
    var body: some View {
        #if os(macOS)
        Button("Paste") { if let copied = NSPasteboard.general.string(forType: .string) { text = copied.trimmingCharacters(in: .whitespacesAndNewlines) } }
            .controlSize(.large)
        #else
        PasteButton(payloadType: String.self) { strings in
            if let copied = strings.first { Task { @MainActor in text = copied.trimmingCharacters(in: .whitespacesAndNewlines) } }
        }
        .labelStyle(.iconOnly).buttonBorderShape(.capsule)
        #endif
    }
}

private struct SetupProblem: View {
    let text: String
    var body: some View { Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout) }
}
#endif
