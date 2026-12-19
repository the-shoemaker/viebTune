import SwiftUI

/// The first lines of a longer text. "Read More" opens all of it in a window made for reading.
struct Teaser: View {
    let title: String
    let text: String
    var picture: String?
    var isRound = false
    private static let lines = 5
    @State private var whole: CGFloat = 0
    @State private var shown: CGFloat = 0
    @State private var reading = false

    var body: some View {
        let text = Reader.tidy(text), isCut = whole > shown + 2
        VStack(alignment: .leading, spacing: 8) {
            styled(text).lineLimit(Self.lines)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shown = $0 }
                .background(alignment: .top) {
                    styled(text).fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { whole = $0 }.hidden()
                }
                .contentShape(Rectangle())
                .onTapGesture { if isCut { reading = true } }
            // Only words, so it starts exactly where the text does.
            if isCut {
                Button { Haptics.tap(); reading = true } label: {
                    HStack(spacing: 5) { Text("Read More"); Image(systemName: "chevron.right").font(.system(size: rowFont - 3, weight: .semibold)).foregroundStyle(.secondary) }
                        .font(.system(size: rowFont, weight: .semibold)).padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $reading) { Reader(title: title, text: text, picture: picture, isRound: isRound) }
        #if os(macOS)
        .onAppear { if AppInfo.isDemo, UserDefaults.standard.bool(forKey: "reading") { reading = true } }
        #endif
    }

    private func styled(_ text: String) -> some View {
        Text(text).font(.system(size: rowFont)).foregroundStyle(.secondary).lineSpacing(3).frame(maxWidth: 720, alignment: .leading)
    }
}

struct Reader: View {
    let title: String
    let text: String
    var picture: String?
    var isRound = false
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    private static let size: CGFloat = 15.5, margin: CGFloat = 44
    #else
    private static let size: CGFloat = 18, margin: CGFloat = 24
    #endif

    /// Paragraphs with room between them, and real dashes.
    static func tidy(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n\n").replacingOccurrences(of: " -- ", with: " – ")
    }

    var body: some View {
        #if os(macOS)
        page
            .mask { VStack(spacing: 0) { Color.black; fade.frame(height: 130) } }
            .overlay(alignment: .bottomTrailing) {
                Button { dismiss() } label: { Text("Done").fontWeight(.semibold).padding(.horizontal, 10).frame(height: 24) }
                    .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large).keyboardShortcut(.defaultAction).padding(20)
            }
            .frame(width: 660, height: 600)
            // Esc, wherever the focus is.
            .background { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        #else
        NavigationStack {
            page.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #endif
    }

    /// The text dissolves on its way out, without an edge.
    private var fade: some View {
        LinearGradient(stops: (0...10).map { i in let x = Double(i) / 10; return .init(color: .black.opacity(1 - x * x * (3 - 2 * x)), location: x * 0.62) }, startPoint: .top, endPoint: .bottom)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    if let picture { Artwork(path: picture, pixels: 240, shape: isRound ? .circle : .rounded(10)).frame(width: 68, height: 68) }
                    Text(title).font(.system(size: 28, weight: .bold)).tracking(-0.3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                }
                Text(Self.tidy(text)).font(.system(size: Self.size)).lineSpacing(Self.size * 0.42).foregroundStyle(.primary.opacity(0.88)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Self.margin)
            .padding(.top, Platform.name == "iOS" ? 4 : 34)
            // The last line ends up above the button and the fade.
            .padding(.bottom, Platform.name == "iOS" ? 36 : 110)
        }
    }
}
