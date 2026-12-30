import SwiftUI

private extension Equalizer {
    /// Every change you make by hand goes through here, so that ⌘Z takes back one after the other.
    func change(_ undo: UndoManager?, _ animation: Animation = .smooth(duration: 0.4), _ change: () -> Void) {
        let before = state
        withAnimation(animation, change)
        remember(before, in: undo)
    }
    func remember(_ before: State, in undo: UndoManager?) {
        remember(before, in: undo) { back in Haptics.drop(); withAnimation(.spring(response: 0.35, dampingFraction: 0.8), back) }
    }
}

struct EqualizerPage: View {
    @Bindable private var eq = Equalizer.shared
    @Environment(\.undoManager) private var undo
    @State private var naming = false
    @State private var name = ""
    @State private var renamed: Equalizer.Preset?
    @State private var asked: Question?

    private func choose(_ preset: Equalizer.Preset) { Haptics.tick(); eq.change(undo) { eq.use(preset) } }
    private func list(_ presets: [Equalizer.Preset]) -> some View {
        ForEach(presets) { preset in Toggle(preset.title, isOn: Binding(get: { eq.current == preset }, set: { _ in choose(preset) })) }
            // In a menu, the switch of the settings' rows would only be grey text.
            .toggleStyle(.automatic)
    }

    private var title: String { eq.current?.title ?? say("Your Own") }
    private func ask(_ preset: Equalizer.Preset) {
        asked = Question(title: say("Delete “\(preset.name)”?"), message: say("The sound stays as it is until you choose another preset."), verb: say("Delete")) { Haptics.drop(); withAnimation(.smooth(duration: 0.3)) { eq.delete(preset) } }
    }
    private func save() { renamed = nil; name = ""; naming = true }
    private func rename(_ preset: Equalizer.Preset) { renamed = preset; name = preset.name; naming = true }
    private func update(_ preset: Equalizer.Preset) { Haptics.tap(); withAnimation(.smooth(duration: 0.3)) { eq.update(preset) } }

    @ViewBuilder private var choices: some View {
        // Your own come first, where you find them.
        if !eq.own.isEmpty { Section("Saved") { list(eq.own) } }
        if let preset = eq.current, eq.own.contains(preset) {
            Section {
                Button("Rename “\(preset.name)”…", systemImage: "pencil") { rename(preset) }
                Button(role: .destructive) { ask(preset) } label: { TrashLabel("Delete “\(preset.name)”…") }
            }
        } else if eq.current == nil {
            Section {
                if let preset = eq.changed { Button("Update “\(preset.name)”", systemImage: "checkmark") { update(preset) } }
                Button("Save as Preset…", systemImage: "plus", action: save)
            }
        }
        list([Equalizer.flat])
        Section("Sound") { list(Equalizer.sounds) }
        Section("Speakers and Headphones") { list(Equalizer.devices) }
    }

    /// The old name fades into the new one in place. The menu's own label would slide sideways with its width.
    private var selector: some View {
        ZStack(alignment: .trailing) {
            #if os(iOS)
            HStack(spacing: 6) {
                ZStack(alignment: .trailing) { Text(title).lineLimit(1).id(title).transition(.opacity) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.primary).accessibilityHidden(true)
            Menu { choices } label: { Color.clear.frame(width: 200, height: 34).contentShape(Rectangle()) }.menuOrder(.fixed).buttonStyle(.plain).accessibilityLabel("Preset, \(title)")
            #else
            Menu(title) { choices }.fixedSize().id(title).transition(.opacity)
            #endif
        }
    }

    /// Beside the selector, once the sound is your own.
    @ViewBuilder private var keeping: some View {
        if let preset = eq.changed { Button("Update") { update(preset) }.help("Update “\(preset.name)”").accessibilityLabel("Update “\(preset.name)”") }
        Button("Save…", action: save).help("Save as Preset…").accessibilityLabel("Save as Preset…")
    }

    var body: some View {
        PartPage("Equalizer") {
            PartCard {
                Switch("Equalizer", isOn: $eq.isOn.animation(.smooth(duration: 0.3))).spot("Equalizer")
                LabeledContent("Preset") {
                    // Always there, so that nothing moves when they come.
                    keeping.opacity(eq.current == nil ? 1 : 0).disabled(eq.current != nil).accessibilityHidden(eq.current != nil).animation(.smooth(duration: 0.25), value: eq.current == nil)
                    selector
                }
                .spot("Preset")
            }
            VStack(alignment: .leading, spacing: 8) {
                PartCard { EqualizerCurve().padding(.vertical, 8) }
                HStack(alignment: .firstTextBaseline) {
                    Text(Platform.isTouch ? "Drag the dots. Tap one twice to reset it." : "Drag the dots. Double-click one to reset it.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset All") { Haptics.tick(); eq.change(undo) { eq.reset() } }.buttonStyle(.plain).disabled(eq.current == Equalizer.flat).padding(6).contentShape(Rectangle()).spot("Reset All").padding(-6)
                }
                .font(.partSmall).padding(.horizontal, PartStyle.inset)
            }
            if !eq.own.isEmpty { PartCard("Saved Presets") { ForEach(eq.own) { saved($0).spot("preset/" + $0.id) } } }
        }
        .asks($asked)
        // On another page, nobody would see what ⌘Z changes.
        .onDisappear { undo?.removeAllActions(withTarget: eq) }
        .alert(renamed == nil ? "Save Preset" : "Rename Preset", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button(renamed == nil ? "Save" : "Rename") { withAnimation(.smooth(duration: 0.3)) { if let renamed { eq.rename(renamed, to: name) } else { eq.save(as: name) } } }
        }
    }

    private func saved(_ preset: Equalizer.Preset) -> some View {
        HStack(spacing: 10) {
            Button { choose(preset) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).opacity(eq.current == preset ? 1 : 0).frame(width: 16)
                    Text(preset.name).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(eq.current == preset ? .isSelected : [])
            Menu { actions(preset) } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(Rectangle()) }
                .menuIndicator(.hidden).buttonStyle(.plain).foregroundStyle(.secondary).fixedSize().accessibilityLabel("More for \(preset.name)")
        }
        .contextMenu { actions(preset) }
    }

    @ViewBuilder private func actions(_ preset: Equalizer.Preset) -> some View {
        if eq.current == nil { Button("Update to Current Sound", systemImage: "checkmark") { update(preset) } }
        Button("Rename…", systemImage: "pencil") { rename(preset) }
        Button(role: .destructive) { ask(preset) } label: { TrashLabel("Delete…") }
    }
}

/// The bands as dots on a line you can bend.
private struct EqualizerCurve: View {
    private var eq: Equalizer { .shared }
    @Environment(\.colorScheme) private var scheme
    @State private var dragging: Int?
    @State private var hovering: Int?
    @State private var before: Equalizer.State?
    /// Let go with Escape, while the mouse is still down.
    @State private var cancelled = false
    @GestureState private var touching = false
    @Environment(\.undoManager) private var undo
    private let height: CGFloat = 210
    private let knob: CGFloat = Platform.name == "iOS" ? 24 : 18

    private static func label(_ f: Float) -> String { f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))" }
    private func y(_ value: Double) -> CGFloat { knob / 2 + (height - knob) * (0.5 - value / 24) }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let step = geo.size.width / 10
                ZStack(alignment: .topLeading) {
                    ForEach([-12.0, -6, 0, 6, 12], id: \.self) { line in
                        Rectangle().fill(.primary.opacity(line == 0 ? 0.18 : 0.06)).frame(height: 1).offset(y: y(line))
                    }
                    Curve(values: eq.bands, inset: knob / 2, closed: true).fill(.linearGradient(colors: [.primary.opacity(0.22), .primary.opacity(0.03)], startPoint: .top, endPoint: .bottom)).opacity(eq.isOn ? 1 : 0.4)
                    Curve(values: eq.bands, inset: knob / 2, closed: false).stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)).opacity(eq.isOn ? 1 : 0.3)
                    ForEach(0..<10, id: \.self) { i in
                        let held = dragging == i
                        Color.clear.frame(width: step, height: height)
                            .overlay(alignment: .top) {
                                Circle().fill(eq.isOn ? .white : .restingKnob(scheme)).frame(width: knob, height: knob).shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                                    .scaleEffect(held ? 1.25 : hovering == i ? 1.12 : 1)
                                    .overlay(alignment: .top) {
                                        Text(eq.bands[i], format: .number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
                                            .font(.system(size: 11, weight: .semibold)).monospacedDigit().fixedSize()
                                            .padding(.horizontal, 7).padding(.vertical, 3).glassEffect(.regular, in: .capsule)
                                            .offset(y: eq.bands[i] > 8 ? knob + 8 : -30).opacity(held || hovering == i ? 1 : 0)
                                    }
                                    .offset(y: y(eq.bands[i]) - knob / 2)
                            }
                            .contentShape(Touch(y: y(eq.bands[i]), all: Platform.name != "iOS"))
                            .onHover { hovering = $0 ? i : hovering == i ? nil : hovering }
                            .onTapGesture(count: 2) { Haptics.drop(); eq.change(undo, .spring(response: 0.35, dampingFraction: 0.75)) { eq.bands[i] = 0 } }
                            .highPriorityGesture(drag(i))
                            .offset(x: step * CGFloat(i))
                            .accessibilityElement().accessibilityLabel("\(Self.label(Equalizer.frequencies[i])) hertz").accessibilityValue("\(eq.bands[i].formatted(.number.precision(.fractionLength(1)))) decibels")
                            .accessibilityAdjustableAction { way in eq.change(undo) { eq.bands[i] = min(max(eq.bands[i] + (way == .increment ? 1 : -1), -12), 12) } }
                    }
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.75), value: dragging)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .onChange(of: touching) { if !touching { letGo() } }
                .onDisappear { letGo() }
            }
            .frame(height: height)
            HStack(spacing: 0) {
                ForEach(Equalizer.frequencies, id: \.self) { Text(Self.label($0)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().frame(maxWidth: .infinity) }
            }
            .accessibilityHidden(true).opacity(eq.isOn ? 1 : 0.5)
        }
    }

    private func drag(_ i: Int) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                guard !cancelled else { return }
                if dragging == nil {
                    dragging = i; before = eq.state; Haptics.lift()
                    DragCancel.shared.began(putBack)
                    if !eq.isOn { withAnimation { eq.isOn = true } }
                }
                guard dragging == i, let start = before?.bands[i] else { return }
                var new = min(max(start - Double(value.translation.height / (height - knob)) * 24, -12), 12)
                // The middle holds on a little.
                if abs(new) < 0.5 { new = 0 }
                new = (new * 10).rounded() / 10
                let old = eq.bands[i]
                guard new != old else { return }
                if new == 0 || abs(new) == 12 { Haptics.tick() }
                eq.bands[i] = new
            }
            .onEnded { _ in letGo() }
    }

    private func letGo() {
        cancelled = false
        guard dragging != nil else { return }
        DragCancel.shared.ended()
        if let before { eq.remember(before, in: undo) }
        dragging = nil; before = nil
    }

    /// Escape: as if it had never been touched.
    private func putBack() {
        guard dragging != nil, let old = before else { return }
        cancelled = true; dragging = nil; before = nil
        Haptics.drop()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { eq.restore(old) }
    }

    /// Touch: only around the dot, so the page still scrolls.
    private struct Touch: Shape {
        let y: CGFloat, all: Bool
        func path(in rect: CGRect) -> Path { all ? Path(rect) : Path(CGRect(x: rect.minX, y: y - 24, width: rect.width, height: 48)) }
    }
}

/// A smooth line through all ten values.
private struct Curve: Shape {
    var values: [Double]
    let inset: CGFloat, closed: Bool

    struct Numbers: VectorArithmetic {
        var all: [Double]
        static var zero: Numbers { Numbers(all: []) }
        private static func join(_ a: Numbers, _ b: Numbers, _ f: (Double, Double) -> Double) -> Numbers {
            Numbers(all: (0..<max(a.all.count, b.all.count)).map { f($0 < a.all.count ? a.all[$0] : 0, $0 < b.all.count ? b.all[$0] : 0) })
        }
        static func + (a: Numbers, b: Numbers) -> Numbers { join(a, b, +) }
        static func - (a: Numbers, b: Numbers) -> Numbers { join(a, b, -) }
        mutating func scale(by x: Double) { all = all.map { $0 * x } }
        var magnitudeSquared: Double { all.reduce(0) { $0 + $1 * $1 } }
    }
    var animatableData: Numbers { get { Numbers(all: values) } set { values = newValue.all } }

    func path(in rect: CGRect) -> Path {
        let step = rect.width / CGFloat(max(values.count, 1)), middle = rect.midY
        var points = values.enumerated().map { CGPoint(x: step * (CGFloat($0) + 0.5), y: inset + (rect.height - 2 * inset) * (0.5 - $1 / 24)) }
        guard let first = points.first, let last = points.last else { return Path() }
        points = [CGPoint(x: 0, y: first.y)] + points + [CGPoint(x: rect.width, y: last.y)]
        var path = Path()
        path.move(to: points[0])
        for i in 1..<points.count {
            let a = points[max(i - 2, 0)], b = points[i - 1], c = points[i], d = points[min(i + 1, points.count - 1)]
            path.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6), control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
        }
        if closed { path.addLine(to: CGPoint(x: rect.width, y: middle)); path.addLine(to: CGPoint(x: 0, y: middle)); path.closeSubpath() }
        return path
    }
}
