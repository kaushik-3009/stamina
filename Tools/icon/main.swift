// Renders the Stamina app icon into App/Assets.xcassets/AppIcon.appiconset.
//   make icon
import AppKit
import SwiftUI

// macOS icon grid: 1024 canvas, 824 squircle body, ~185 corner radius.
struct Base<Content: View>: View {
    let bg: AnyShapeStyle
    @ViewBuilder let content: Content
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous).fill(bg)
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)))
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 3))
                .shadow(color: .black.opacity(0.28), radius: 18, y: 12)
            content
        }
        .frame(width: 824, height: 824)
        .frame(width: 1024, height: 1024)
    }
}

// Stamina mark: midnight squircle, glass battery outline, glowing wave-topped charge,
// bright limit marker. Geometry mirrors website/img/logo.svg.
struct WaveFill: Shape {
    var level: CGFloat      // 0…1 of the width
    func path(in r: CGRect) -> Path {
        var p = Path()
        let x = r.minX + r.width * level
        let amp = r.width * 0.035
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: x, y: r.minY))
        // Wavy leading edge, top to bottom.
        p.addCurve(to: CGPoint(x: x, y: r.midY),
                   control1: CGPoint(x: x + amp * 2, y: r.minY + r.height * 0.15),
                   control2: CGPoint(x: x + amp * 2, y: r.midY - r.height * 0.15))
        p.addCurve(to: CGPoint(x: x, y: r.maxY),
                   control1: CGPoint(x: x - amp * 2, y: r.midY + r.height * 0.15),
                   control2: CGPoint(x: x - amp * 2, y: r.maxY - r.height * 0.15))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

struct StaminaMark: View {
    static let lime = Color(red: 0.75, green: 1.0, blue: 0.36)
    static let green = Color(red: 0.13, green: 0.80, blue: 0.42)
    static let teal = Color(red: 0.05, green: 0.68, blue: 0.66)

    var body: some View {
        ZStack {
            // Body
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.14, blue: 0.24), Color(red: 0.03, green: 0.05, blue: 0.10)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(
                    RadialGradient(colors: [Self.green.opacity(0.45), .clear], center: .init(x: 0.42, y: 0.52),
                                   startRadius: 10, endRadius: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous)))
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.10), .clear], startPoint: .top, endPoint: .center)))
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 3))
                .shadow(color: .black.opacity(0.35), radius: 20, y: 14)

            // Battery
            ZStack {
                // Charge (inset inside the outline)
                ZStack(alignment: .leading) {
                    WaveFill(level: 0.74)
                        .fill(LinearGradient(colors: [Self.teal, Self.green, Self.lime], startPoint: .leading, endPoint: .trailing))
                        .shadow(color: Self.green.opacity(0.9), radius: 30)
                    WaveFill(level: 0.74)
                        .fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center))
                }
                .frame(width: 512, height: 196)
                .clipShape(RoundedRectangle(cornerRadius: 70, style: .continuous))

                // Outline
                RoundedRectangle(cornerRadius: 112, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.65)], startPoint: .top, endPoint: .bottom),
                                  lineWidth: 24)
                    .frame(width: 600, height: 284)

                // Terminal nub
                UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 26, topTrailingRadius: 26, style: .continuous)
                    .fill(.white.opacity(0.8))
                    .frame(width: 34, height: 110)
                    .offset(x: 300 + 17 + 8)

                // Limit marker at 80 %
                Capsule().fill(.white)
                    .frame(width: 12, height: 236)
                    .shadow(color: .white.opacity(0.8), radius: 10)
                    .offset(x: -256 + 512 * 0.80)
            }
            .offset(x: -18)
        }
        .frame(width: 824, height: 824)
        .frame(width: 1024, height: 1024)
    }
}

/// Icon + wordmark, for the website and README.
struct Lockup: View {
    var dark: Bool
    var body: some View {
        HStack(spacing: 28) {
            StaminaMark().scaleEffect(160 / 1024).frame(width: 160, height: 160)
            Text("Stamina").font(.system(size: 120, weight: .bold, design: .rounded))
                .tracking(-2)
                .foregroundStyle(dark ? .white : Color(red: 0.07, green: 0.09, blue: 0.14))
        }
        .padding(30)
    }
}

@MainActor func png(size: Int) -> Data {
    let s = CGFloat(size)
    let r = ImageRenderer(content: StaminaMark().scaleEffect(s / 1024).frame(width: s, height: s))
    r.scale = 1
    return NSBitmapImageRep(cgImage: r.cgImage!).representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "App/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var images: [[String: String]] = []
MainActor.assumeIsolated {
    _ = NSApplication.shared
    for pt in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
            try! png(size: pt * scale).write(to: out.appending(path: name))
            images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(scale)x", "filename": name])
        }
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: out.appending(path: "Contents.json"))
// Extra renders for the website.
MainActor.assumeIsolated {
    let web = URL(fileURLWithPath: "website/img")
    try? FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
    try! png(size: 512).write(to: web.appending(path: "icon.png"))
    for dark in [false, true] {
        let r = ImageRenderer(content: Lockup(dark: dark)); r.scale = 2
        try! NSBitmapImageRep(cgImage: r.cgImage!).representation(using: .png, properties: [:])!
            .write(to: web.appending(path: dark ? "lockup-dark.png" : "lockup.png"))
    }
}
print(out.path)
