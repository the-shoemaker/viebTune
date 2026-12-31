import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The picture of a playlist or a collection, and the ways to another one. It's sent together with everything else.
struct PlaylistPicture: View {
    let now: String?
    /// Somebody chose the one it has, so it can be taken away again.
    var isOwn = false
    @Binding var change: LibraryStore.PictureChange
    let side: CGFloat
    @State private var shown: PlatformImage?
    /// What was opened, for another look at which part of it is seen.
    @State private var original: Original?
    @State private var cutting: Original?
    @State private var choosesFile = false
    @State private var isTarget = false
    #if os(iOS)
    @State private var choosesPhoto = false
    @State private var photo: PhotosPickerItem?
    #endif

    struct Original: Identifiable { let id = UUID(); let image: CGImage; var cut = PictureCut() }

    var body: some View {
        Menu {
            #if os(iOS)
            Button("Choose a Photo…", systemImage: "photo.on.rectangle") { choosesPhoto = true }
            #endif
            Button("Choose a File…", systemImage: "folder") { choosesFile = true }
            Button("Paste", systemImage: "doc.on.clipboard") { paste() }.disabled(!Self.canPaste)
            if let original { Button("Move and Zoom…", systemImage: "crop") { cutting = original } }
            if change == .automatic || isOwn || original != nil {
                Divider()
                if case .new = change { Button("Keep the Old One", systemImage: "arrow.uturn.backward") { put(.none, nil); original = nil } }
                if change == .automatic { Button("Keep the Old One", systemImage: "arrow.uturn.backward") { put(.none, nil) } }
                else if isOwn { Button("Back to the Automatic One", systemImage: "square.grid.2x2") { put(.automatic, nil); original = nil } }
            }
        } label: { label }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Choose another picture, or drop one here").accessibilityLabel("Change Picture")
            .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.image]) { result in if let url = try? result.get() { take(url) } }
            .dropDestination(for: URL.self) { urls, _ in guard let url = urls.first(where: \.isFileURL) else { return false }; take(url); return true } isTargeted: { isTarget = $0 }
            #if os(iOS)
            .photosPicker(isPresented: $choosesPhoto, selection: $photo, matching: .images)
            .onChange(of: photo) { _, item in guard let item else { return }; photo = nil; Task { take(try? await item.loadTransferable(type: Data.self)) } }
            #endif
            .sheet(item: $cutting) { opened in
                PictureCutter(image: opened.image, cut: opened.cut) { cut in
                    guard let (jpeg, image) = PictureCut.jpeg(opened.image, cut) else { return }
                    original = Original(image: opened.image, cut: cut)
                    put(.new(jpeg), image)
                    Haptics.drop()
                }
            }
    }

    private func put(_ new: LibraryStore.PictureChange, _ image: PlatformImage?) { withAnimation(.smooth(duration: 0.25)) { change = new; shown = image } }

    private var label: some View {
        ZStack {
            if let shown { Image(platform: shown).resizable().scaledToFill().transition(.opacity) }
            else { Artwork(path: change == .automatic ? nil : now, pixels: 320, shape: .rounded(0), symbol: change == .automatic ? "square.grid.2x2" : "music.note").id(change == .automatic).transition(.opacity) }
        }
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.tint, lineWidth: 2.5).opacity(isTarget ? 1 : 0) }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "photo").font(.system(size: max(side * 0.13, 11), weight: .semibold)).foregroundStyle(.white)
                    .frame(width: max(side * 0.3, 24), height: max(side * 0.3, 24)).background(.black.opacity(0.55), in: .circle).padding(5)
            }
            .contentShape(Rectangle())
    }

    // MARK: Where it comes from

    private static var canPaste: Bool {
        #if os(macOS)
        NSPasteboard.general.canReadObject(forClasses: [NSImage.self, NSURL.self])
        #else
        UIPasteboard.general.hasImages
        #endif
    }
    private func paste() {
        #if os(macOS)
        let board = NSPasteboard.general
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first { return take(url) }
        take((board.readObjects(forClasses: [NSImage.self]) as? [NSImage])?.first?.tiffRepresentation)
        #else
        take(UIPasteboard.general.image?.jpegData(compressionQuality: 0.95))
        #endif
    }
    private func take(_ url: URL) {
        let mayRead = url.startAccessingSecurityScopedResource()
        let data = try? Data(contentsOf: url)
        if mayRead { url.stopAccessingSecurityScopedResource() }
        take(data)
    }
    private func take(_ data: Data?) {
        Task {
            guard let data, let image = await Task.detached(operation: { PictureCut.open(data) }).value else { LibraryStore.shared.notice = say("This picture can’t be opened."); return }
            let new = Original(image: image)
            // Square already: there's nothing to choose.
            if abs(image.width - image.height) < 3, let (jpeg, picture) = PictureCut.jpeg(image, PictureCut()) { original = new; put(.new(jpeg), picture); Haptics.drop(); return }
            // The picker has to be gone before the next sheet can come.
            try? await Task.sleep(for: .milliseconds(Platform.isTouch ? 500 : 150))
            cutting = new
        }
    }
}

/// Which square of a picture is seen.
struct PictureCut: Equatable {
    /// 1: as much as fits.
    var zoom: CGFloat = 1
    /// Its middle, in parts of the picture's width and height.
    var middle = CGPoint(x: 0.5, y: 0.5)
    static let zooms: ClosedRange<CGFloat> = 1...5

    /// Its side in the picture's own pixels.
    func side(_ size: CGSize) -> CGFloat { min(size.width, size.height) / zoom }
    /// Never past an edge.
    func kept(_ size: CGSize) -> PictureCut {
        var new = self
        new.zoom = min(max(zoom, Self.zooms.lowerBound), Self.zooms.upperBound)
        let half = new.side(size) / 2, x = half / size.width, y = half / size.height
        new.middle = CGPoint(x: min(max(middle.x, x), 1 - x), y: min(max(middle.y, y), 1 - y))
        return new
    }

    /// Upright, and not larger than anybody could make use of.
    static func open(_ data: Data) -> CGImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3000] as CFDictionary
        return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
    }

    /// That part of it, no bigger than anything ever shows it. Where it was taken and with what stays behind.
    static func jpeg(_ whole: CGImage, _ cut: PictureCut) -> (Data, PlatformImage)? {
        let size = CGSize(width: whole.width, height: whole.height), cut = cut.kept(size), short = cut.side(size), side = Int(min(short, 1200).rounded())
        let from = CGRect(x: cut.middle.x * size.width - short / 2, y: cut.middle.y * size.height - short / 2, width: short, height: short).integral.intersection(CGRect(origin: .zero, size: size))
        guard side > 0, let part = whole.cropping(to: from),
              let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.setFillColor(CGColor(gray: 1, alpha: 1)); canvas.fill(CGRect(x: 0, y: 0, width: side, height: side))
        canvas.interpolationQuality = .high
        canvas.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
        let out = NSMutableData()
        guard let image = canvas.makeImage(), let file = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(file) ? (out as Data, PlatformImage.from(image)) : nil
    }
}

/// Move it with a finger or the pointer, zoom with two fingers or the slider.
private struct PictureCutter: View {
    let image: CGImage
    @State var cut: PictureCut
    let done: (PictureCut) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var from: PictureCut?
    @State private var pinched: CGFloat?
    #if os(macOS)
    private let side: CGFloat = 340
    #else
    @State private var side: CGFloat = 340
    #endif

    private var size: CGSize { CGSize(width: image.width, height: image.height) }

    private var square: some View {
        let scale = side / cut.side(size)
        return Image(decorative: image, scale: 1).resizable().interpolation(.high)
            .frame(width: size.width * scale, height: size.height * scale)
            .offset(x: (0.5 - cut.middle.x) * size.width * scale, y: (0.5 - cut.middle.y) * size.height * scale)
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let start = from ?? cut
                from = start
                var new = start
                new.zoom = cut.zoom
                let scale = side / new.side(size)
                new.middle.x -= value.translation.width / scale / size.width
                new.middle.y -= value.translation.height / scale / size.height
                cut = new.kept(size)
            }.onEnded { _ in from = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                let start = pinched ?? cut.zoom
                pinched = start
                var new = cut
                new.zoom = start * value.magnification
                cut = new.kept(size)
            }.onEnded { _ in pinched = nil; from = nil })
            .accessibilityElement().accessibilityLabel("Picture")
            .accessibilityAdjustableAction { way in var new = cut; new.zoom += way == .increment ? 0.25 : -0.25; cut = new.kept(size) }
    }

    private var slider: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo").font(.system(size: 12)).foregroundStyle(.secondary)
            SlimSlider(value: cut.zoom, range: Double(PictureCut.zooms.lowerBound)...Double(PictureCut.zooms.upperBound), label: say("Zoom"), live: true, knob: true) { var new = cut; new.zoom = $0; cut = new.kept(size) }
            Image(systemName: "photo").font(.system(size: 18)).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        #if os(macOS)
        SheetFrame(title: say("Move and Zoom"), cancel: { dismiss() }, confirm: (say("Use Picture"), { done(cut); dismiss() })) {
            VStack(spacing: 18) { square; slider.frame(width: side) }.frame(maxWidth: .infinity).padding(.top, 6).padding(.bottom, 8)
        } below: { EmptyView() } extra: { EmptyView() }
            .frame(width: 400).fixedSize()
        #else
        NavigationStack {
            VStack(spacing: 24) { Spacer(minLength: 0); square; slider.frame(width: side); Spacer(minLength: 0) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGFloat.self) { min($0.size.width - 40, $0.size.height - 120, 520) } action: { side = max($0, 200) }
                .navigationTitle("Move and Zoom").toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Use Picture") { done(cut); dismiss() } }
                }
        }
        .interactiveDismissDisabled()
        #endif
    }
}
