import AppKit
import LumenCore
import SwiftUI

extension Color {
    init(hex: String) {
        if let rgb = RGBColor(hex: hex) {
            self.init(red: rgb.r, green: rgb.g, blue: rgb.b)
        } else {
            self.init(red: 0.96, green: 0.71, blue: 0.30)
        }
    }

    func toHexString() -> String {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.orange
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        nsColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return RGBColor(r: Double(r), g: Double(g), b: Double(b)).hexString
    }
}

enum LumenTheme {
    static let accent = Color(hex: "#f5b44c")
    static let success = Color(hex: "#34d399")
    static let warning = Color(hex: "#fbbf24")
    static let danger = Color(hex: "#f87171")
    static let info = Color(hex: "#60a5fa")

    static let colorSwatches: [(label: String, hex: String)] = [
        ("2200K", "#ff9f43"),
        ("2700K", "#ffd18c"),
        ("4000K", "#fff4e0"),
        ("5600K", "#d6e8ff"),
        ("Coral", "#ff6b6b"),
        ("Teal", "#4ecdc4"),
        ("Indigo", "#7c8cff")
    ]
}

struct PillBadge: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.16), in: Capsule())
            .foregroundStyle(tint)
    }
}

struct StatusDot: View {
    var color: Color
    var glowing: Bool = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .shadow(color: glowing ? color.opacity(0.75) : .clear, radius: glowing ? 4 : 0)
    }
}
