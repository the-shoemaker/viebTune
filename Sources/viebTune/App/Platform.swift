import ImageIO
import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
#if os(watchOS)
import WatchKit
#endif
typealias PlatformImage = UIImage
#endif

extension PlatformImage {
    static func from(_ image: CGImage) -> PlatformImage {
        #if os(macOS)
        NSImage(cgImage: image, size: .zero)
        #else
        UIImage(cgImage: image)
        #endif
    }
}

extension PlatformImage {
    var bitmap: CGImage? {
        #if os(macOS)
        cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        cgImage
        #endif
    }
    /// Small enough to be handed to a widget.
    func jpeg(within side: Int, quality: Double = 0.82) -> Data? {
        guard let bitmap else { return nil }
        let scale = min(1, Double(side) / Double(max(bitmap.width, bitmap.height, 1)))
        let width = max(Int(Double(bitmap.width) * scale), 1), height = max(Int(Double(bitmap.height) * scale), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let image = context.makeImage(), let file = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}

extension Image {
    init(platform image: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: image)
        #else
        self.init(uiImage: image)
        #endif
    }
}

/// For menu items that delete: menus would otherwise draw the symbol in the app's accent colour.
struct TrashLabel: View {
    let title: String
    init(_ title: LocalizedStringResource) { self.title = String(localized: title) }
    @_disfavoredOverload init(_ title: String) { self.title = title }
    /// The red is baked into the picture, so the system can't grey it out like the text: it fades here.
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Label { Text(title) } icon: {
            #if os(macOS)
            let symbol = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [.systemRed.withAlphaComponent(isEnabled ? 1 : 0.35)]))
            if let symbol { Image(nsImage: symbol) }
            #else
            if let symbol = UIImage(systemName: "trash")?.withTintColor(UIColor(.red).withAlphaComponent(isEnabled ? 1 : 0.35), renderingMode: .alwaysOriginal) { Image(uiImage: symbol) }
            #endif
        }
    }
}

@MainActor
enum Platform {
    static var reduceMotion: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #elseif os(watchOS)
        WKAccessibilityIsReduceMotionEnabled()
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }

    /// Worth keeping up to date: someone may be looking.
    static var isInFront: Bool {
        #if os(macOS)
        NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
        #elseif os(watchOS)
        WKApplication.shared().applicationState == .active
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    #if os(iOS)
    /// Beside the sidebar, once a page has been laid out there.
    static var room: CGSize?
    #endif
    #if !os(watchOS)
    /// How big a page really is, for previews.
    static var page: CGSize {
        #if os(macOS)
        let window = NSApp.windows.first { $0.toolbar != nil && $0.frame.width > 800 && $0.styleMask.contains(.resizable) }?.frame.size ?? CGSize(width: 1180, height: 760)
        return CGSize(width: max(window.width - 220, 600), height: max(window.height - 52, 400))
        #else
        return room ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene).map { $0.windows.first?.bounds.size ?? $0.screen.bounds.size } }.first ?? CGSize(width: 390, height: 844)
        #endif
    }
    #endif

    /// How servers list this app in their dashboard and logs: "viebTune (Living Room Mac)".
    nonisolated static let clientName: String = {
        #if os(macOS)
        let own = Host.current().localizedName ?? device
        #else
        let own = device // iOS keeps the real name to itself.
        #endif
        // Headers only take plain letters.
        let plain = own.replacingOccurrences(of: "’", with: "'").folding(options: .diacriticInsensitive, locale: nil).unicodeScalars.filter { $0.isASCII && $0.value >= 32 && $0 != "\"" }
        let text = String(String.UnicodeScalarView(plain)).trimmingCharacters(in: .whitespaces)
        return say("viebTune (\(text.isEmpty ? device : text))")
    }()

    #if os(macOS)
    nonisolated static let name = "macOS", device = "Mac", isTouch = false
    /// What uses up someone's data plan.
    static var mobileNet: String { say("Hotspots") }
    static let onUsualNet: LocalizedStringResource = "On Wi-Fi and Ethernet", onMobileNet: LocalizedStringResource = "On Hotspots", alsoOnMobileNet: LocalizedStringResource = "Also on Hotspots"
    #elseif os(watchOS)
    nonisolated static let name = "watchOS", device = "Apple Watch", isTouch = true
    static var mobileNet: String { say("Mobile Data") }
    #else
    nonisolated static let name = "iOS", isTouch = true
    nonisolated static let device: String = {
        var info = utsname(); uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return (ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine).hasPrefix("iPad") ? "iPad" : "iPhone"
    }()
    static var mobileNet: String { say("Mobile Data") }
    static let onUsualNet: LocalizedStringResource = "On Wi-Fi", onMobileNet: LocalizedStringResource = "On Mobile Data", alsoOnMobileNet: LocalizedStringResource = "Also on Mobile Data"
    #endif
}

/// Side margins of every page.
#if os(macOS)
let pageMargin: CGFloat = 28
/// Titles start close under the buttons in the title bar.
let pageTopRoom: CGFloat = 2
#elseif os(iOS)
/// Lines up with the system's large titles, and leaves more room beside them in a big window.
@MainActor var pageMargin = margin(for: Platform.page.width)
func margin(for width: CGFloat) -> CGFloat { width < 414 ? 16 : width < 700 ? 20 : 28 }
let pageTopRoom: CGFloat = 6
#endif
