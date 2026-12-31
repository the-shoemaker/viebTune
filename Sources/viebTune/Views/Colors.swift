import SwiftUI

/// Fine film grain. Keeps soft gradients from showing steps and gives them some depth.
struct Grain: View {
    var strength = 0.05
    @Environment(\.displayScale) private var scale
    var body: some View {
        Image(decorative: Self.image, scale: scale).resizable(resizingMode: .tile).opacity(strength * 10)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Light and dark specks, the same every time.
    private static let image: CGImage = {
        let side = 256
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random() -> Double { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Double(seed % 10_000) / 10_000 }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for i in 0..<(side * side) {
            // Three throws together: mostly faint, now and then a stronger one.
            let x = (random() + random() + random()) / 1.5 - 1, alpha = UInt8(min(abs(x), 1) * 0.2 * 255)
            for c in 0..<3 { pixels[i * 4 + c] = x > 0 ? alpha : 0 }
            pixels[i * 4 + 3] = alpha
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }()
}

/// Lightness, colourfulness and hue as the eye sees them (OKLCH). Mixing colours this way never goes muddy.
struct Tone: Equatable {
    var light: Double, chroma: Double, hue: Double

    init(_ light: Double, _ chroma: Double, _ hue: Double) { self.light = light; self.chroma = chroma; self.hue = hue }

    init(red: Double, green: Double, blue: Double) {
        func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let r = linear(red), g = linear(green), b = linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b), m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b), s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, c = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        light = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        chroma = (a * a + c * c).squareRoot(); hue = atan2(c, a) * 180 / .pi
    }

    var color: Color { let (red, green, blue) = parts; return Color(.sRGB, red: red, green: green, blue: blue) }
    var rgb: UInt32 { let (red, green, blue) = parts; return UInt32((red * 255).rounded()) << 16 | UInt32((green * 255).rounded()) << 8 | UInt32((blue * 255).rounded()) }
    private var parts: (Double, Double, Double) {
        let a = chroma * cos(hue * .pi / 180), b = chroma * sin(hue * .pi / 180)
        let l = pow(light + 0.3963377774 * a + 0.2158037573 * b, 3), m = pow(light - 0.1055613458 * a - 0.0638541728 * b, 3), s = pow(light - 0.0894841775 * a - 1.2914855480 * b, 3)
        func encoded(_ x: Double) -> Double { x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055 }
        return (encoded(min(max(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, 0), 1)),
                encoded(min(max(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, 0), 1)),
                encoded(min(max(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s, 0), 1)))
    }
}

/// Behind genre and mood tiles: one colour that glows in a corner and runs into its neighbour and the dark.
struct TileGlow: View {
    let hue: Double
    var chroma = 0.15

    var body: some View {
        let glow = Tone(0.66, chroma, hue - 24).color, main = Tone(0.50, chroma, hue).color, side = Tone(0.42, chroma * 0.95, hue + 26).color
        let deep = Tone(0.30, chroma * 0.72, hue + 44).color, dark = Tone(0.24, chroma * 0.5, hue + 12).color
        MeshGradient(width: 3, height: 3,
                     points: [[0, 0], [0.55, 0], [1, 0], [0, 0.5], [0.42, 0.58], [1, 0.45], [0, 1], [0.5, 1], [1, 1]],
                     colors: [main, main, glow, side, main, glow, dark, deep, side], smoothsColors: true, colorSpace: .perceptual)
            .overlay { Grain(strength: 0.06) }
            .overlay { LinearGradient(colors: [.white.opacity(0.1), .clear], startPoint: .top, endPoint: .center) }
    }
}
