import SwiftUI

/// Opens the karaoke controls; lit while it's on.
struct KaraokeButton: View {
    var size: CGFloat = 14
    var edge = Edge.bottom
    @State private var shown = false
    private var karaoke: Karaoke { .shared }

    var body: some View {
        TransportButton(symbol: "music.microphone", label: say("Karaoke"), size: size, active: karaoke.isOn, raised: true) { shown.toggle() }
            .popover(isPresented: $shown, arrowEdge: edge) {
                KaraokePanel().padding(18).frame(width: 300).presentationCompactAdaptation(.popover)
            }
    }
}

private struct KaraokePanel: View {
    private var karaoke: Karaoke { .shared }
    private var model: KaraokeModel { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.state == .ready {
                HStack {
                    Text("Karaoke").font(.system(size: 15, weight: .semibold)).accessibilityHidden(true)
                    Spacer()
                    Switch("Karaoke", isOn: Binding(get: { karaoke.isOn }, set: { _ in Haptics.tap(); karaoke.toggle() })).toggleStyle(.switch).labelsHidden()
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text("Voices"); Spacer(); Text(karaoke.level == 0 ? say("Off") : karaoke.level.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(.secondary).monospacedDigit() }.font(.system(size: 13)).opacity(karaoke.isOn ? 1 : 0.5)
                    // Not the system's: it fights over the value at the ends and the trackpad rattles.
                    SlimSlider(value: karaoke.level, range: 0...1, label: say("Voices"), live: true, knob: true) { karaoke.level = ($0 * 100).rounded() / 100 }
                }
                .disabled(!karaoke.isOn)
                .animation(.smooth(duration: 0.25), value: karaoke.isOn)
                // Always one line high, so nothing moves when it changes.
                status.font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 18, maxHeight: karaoke.problem == nil ? 18 : nil, alignment: .leading)
            } else {
                Text("Karaoke").font(.system(size: 15, weight: .semibold))
                KaraokeDownload(turnsOn: true)
            }
        }
        .animation(.smooth(duration: 0.25), value: model.state)
        .animation(.smooth(duration: 0.25), value: karaoke.isHeard)
        .onAppear { karaoke.expect() }
    }

    @ViewBuilder private var status: some View {
        if let problem = karaoke.problem { Text(problem) }
        else if !karaoke.isOn { Text("Takes the singing out of any song.") }
        else if karaoke.isHeard { Label("The voices are out. Sing!", systemImage: "checkmark") }
        else { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Taking the song apart… \(karaoke.progress.formatted(.percent.precision(.fractionLength(0))))").monospacedDigit() } }
    }
}

/// Explains and downloads the model, beside the player. The page in the settings has rows of its own.
struct KaraokeDownload: View {
    var turnsOn = false
    private var model: KaraokeModel { .shared }

    var body: some View {
        switch model.state {
        case .unsupported:
            EmptyView()
        case .missing, .failed:
            if case .failed(let reason) = model.state { Text(reason).font(.system(size: 12)).foregroundStyle(.red) }
            else { Text("Takes the singing out of any song, right on this device. Needs a one-time download, and works before that’s complete.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Button("Download (\(KaraokeModel.size.formatted(.byteCount(style: .file))))") { if turnsOn { Karaoke.shared.turnOn() }; model.download() }
        case .downloading(let share):
            ProgressView(value: share) { Text("Downloading the model…").font(.system(size: 12)) }
            Button("Cancel") { model.cancel() }
        case .ready:
            switch model.fine {
            case .downloading(let share):
                ProgressView(value: share) { Text("Karaoke works already. Downloading the better model…").font(.system(size: 12)) }
                Button("Cancel") { model.cancel() }
            case .missing, .failed:
                Button("Download the Better Model") { model.download() }
            case .ready, .unsupported: EmptyView()
            }
        }
    }
}

struct KaraokePage: View {
    @AppStorage("karaokeAhead") private var ahead = 1
    @AppStorage("karaokeAlways") private var always = false
    @State private var kept: Int64 = 0
    private var model: KaraokeModel { .shared }
    private static var size: String { KaraokeModel.size.formatted(.byteCount(style: .file)) }

    var body: some View {
        PartPage("Karaoke") {
            if model.state == .ready {
                PartCard(nil, note: ahead > 0 && always ? say("Karaoke starts at once. Uses more energy, and stops in Low Power Mode.") : nil) {
                    PartPicker("Prepare Ahead", selection: $ahead) {
                        Text("Off").tag(0); Text("Next song").tag(1)
                        ForEach([3, 5, 10], id: \.self) { Text("Next \($0) songs").tag($0) }
                    }
                    .spot("Prepare Ahead")
                    if ahead > 0 { PartPicker("When", selection: $always) { Text("While Karaoke Is On").tag(false); Text("Always").tag(true) }.spot("When") }
                }
                .onChange(of: "\(ahead) \(always)") { Karaoke.shared.settingChanged(); Player.shared.preloadSettingChanged() }
                PartCard {
                    LabeledContent("Finished Songs") {
                        Text(kept.formatted(.byteCount(style: .file)))
                        AskButton(say("Clear…"), Question(title: say("Clear finished songs?"), message: say("They’re prepared again the next time you sing them."), verb: say("Clear")) { SavedVoices.clear(); measure() }).disabled(kept == 0)
                    }
                    .spot("Finished Songs")
                }
                .onAppear(perform: measure)
            }
            models
        }
    }

    /// Getting the model, how far it is, and getting rid of it.
    @ViewBuilder private var models: some View {
        switch model.state {
        case .unsupported: Text("Karaoke isn’t available on this \(Platform.device).").foregroundStyle(.secondary).padding(.horizontal, PartStyle.inset)
        case .missing, .failed:
            PartCard(note: "Takes the singing out of any song, right on this device. Needs a one-time download, and works before that’s complete.") {
                LabeledContent {
                    Button("Download (\(Self.size))") { model.download() }
                } label: {
                    Text("Karaoke Model")
                    if case .failed(let reason) = model.state { Text(reason).foregroundStyle(.red) }
                }
                .spot("Download Karaoke")
            }
        case .downloading(let share):
            PartCard { loading("Downloading the model…", share).spot("Download Karaoke") }
        case .ready:
            PartCard {
                switch model.fine {
                case .downloading(let share): loading("Karaoke works already. Downloading the better model…", share)
                case .missing, .failed: PartAction("Download the Better Model", "Download") { model.download() }
                case .ready, .unsupported: EmptyView()
                }
                LabeledContent("Karaoke Model") {
                    Text(Self.size)
                    AskButton(say("Delete…"), Question(title: say("Delete the karaoke model?"), message: say("Karaoke needs it, so it would have to be downloaded again."), verb: say("Delete")) { model.delete() })
                }
                .spot("Model")
            }
        }
    }
    private func loading(_ text: LocalizedStringKey, _ share: Double) -> some View {
        HStack(spacing: 16) {
            ProgressView(value: share) { Text(text) }
            Button("Cancel") { model.cancel() }
        }
        .padding(.vertical, 4)
    }

    private func measure() { Task { kept = await Task.detached { SavedVoices.total() }.value } }
}
