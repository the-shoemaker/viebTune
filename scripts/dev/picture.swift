// Turns an HTML file into a PNG: swift scripts/dev/picture.swift <file.html> <out.png> <width> <height>
import AppKit
import WebKit

let a = CommandLine.arguments
let size = NSSize(width: Double(a[3])!, height: Double(a[4])!)
final class Taker: NSObject, WKNavigationDelegate {
    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let how = WKSnapshotConfiguration(); how.rect = NSRect(origin: .zero, size: size)
            web.takeSnapshot(with: how) { picture, error in
                guard let picture else { print(error as Any); exit(1) }
                // One pixel per point, whatever screen this runs on.
                let map = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: map); NSGraphicsContext.current?.imageInterpolation = .high
                picture.draw(in: NSRect(origin: .zero, size: size)); NSGraphicsContext.current?.flushGraphics()
                try! map.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2])); exit(0)
            }
        }
    }
}
let taker = Taker(), web = WKWebView(frame: NSRect(origin: .zero, size: size)), file = URL(fileURLWithPath: a[1])
web.navigationDelegate = taker
web.loadFileURL(file, allowingReadAccessTo: URL(fileURLWithPath: "/"))
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
