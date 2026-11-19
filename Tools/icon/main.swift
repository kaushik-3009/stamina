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

// D: soft white squircle, green capsule level with a notch at the limit — calm, Apple-like.
struct LevelIcon: View {
    var body: some View {
        Base(bg: AnyShapeStyle(LinearGradient(colors: [Color(white: 0.99), Color(white: 0.88)], startPoint: .top, endPoint: .bottom))) {
            ZStack {
                RoundedRectangle(cornerRadius: 120, style: .continuous).fill(Color(white: 0.16))
                    .frame(width: 600, height: 300)
                HStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 80, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.95, blue: 0.5), Color(red: 0.12, green: 0.75, blue: 0.4)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 400, height: 220)
                    Spacer(minLength: 0)
                }
                .frame(width: 540)
                Capsule().fill(.white.opacity(0.85)).frame(width: 10, height: 250).offset(x: 175)
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.16)).frame(width: 46, height: 120).offset(x: 330)
                Image(systemName: "bolt.fill").font(.system(size: 130, weight: .black)).foregroundStyle(.white).offset(x: -70)
            }
        }
    }
}


@MainActor func png(size: Int) -> Data {
    let s = CGFloat(size)
    let r = ImageRenderer(content: LevelIcon().scaleEffect(s / 1024).frame(width: s, height: s))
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
print(out.path)
