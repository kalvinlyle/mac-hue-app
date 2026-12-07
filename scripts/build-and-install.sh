#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/release"
APP_NAME="Lumen.app"
STAGE_APP="$ROOT_DIR/build/$APP_NAME"
INSTALL_PATH="/Applications/$APP_NAME"

echo "1/5 Building release binaries (Lumen + lumen-cli)…"
cd "$ROOT_DIR"
swift build -c release

echo "2/5 Generating AppIcon.icns…"
ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"
rm -rf "$ICONSET_DIR" "$STAGE_APP"
mkdir -p "$ICONSET_DIR" "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources"

swift -e '
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
]

for (px, name) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let rect = CGRect(x: 0, y: 0, width: px, height: px)
    let pad = CGFloat(px) * 0.08
    let box = rect.insetBy(dx: pad, dy: pad)
    let radius = CGFloat(px) * 0.22

    let path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(path)
    ctx.clip()

    // Warm obsidian base
    let colors = [
        CGColor(srgbRed: 0.14, green: 0.14, blue: 0.17, alpha: 1.0),
        CGColor(srgbRed: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(px)), end: CGPoint(x: CGFloat(px), y: 0), options: [])

    // Radiant amber glow orb
    let center = CGPoint(x: CGFloat(px) * 0.5, y: CGFloat(px) * 0.54)
    let glowColors = [
        CGColor(srgbRed: 1.0, green: 0.85, blue: 0.52, alpha: 0.95),
        CGColor(srgbRed: 0.96, green: 0.67, blue: 0.24, alpha: 0.72),
        CGColor(srgbRed: 0.96, green: 0.67, blue: 0.24, alpha: 0.0)
    ] as CFArray
    let radial = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 0.42, 1.0])!
    ctx.drawRadialGradient(radial, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(px) * 0.36, options: [])

    // Crisp minimalist bulb silhouette
    ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.97, blue: 0.90, alpha: 1.0))
    let bulbR = CGFloat(px) * 0.18
    ctx.fillEllipse(in: CGRect(x: center.x - bulbR, y: center.y - bulbR, width: bulbR * 2, height: bulbR * 2))
    let baseW = CGFloat(px) * 0.15
    let baseH = CGFloat(px) * 0.085
    let baseRect = CGRect(x: center.x - baseW / 2, y: center.y - bulbR - baseH * 0.85, width: baseW, height: baseH)
    let basePath = CGPath(roundedRect: baseRect, cornerWidth: CGFloat(px) * 0.03, cornerHeight: CGFloat(px) * 0.03, transform: nil)
    ctx.addPath(basePath)
    ctx.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}
' "$ICONSET_DIR"

iconutil -c icns "$ICONSET_DIR" -o "$STAGE_APP/Contents/Resources/AppIcon.icns"

echo "3/5 Assembling $APP_NAME bundle…"
cp "$BUILD_DIR/Lumen" "$STAGE_APP/Contents/MacOS/Lumen"
cp "$BUILD_DIR/lumen-cli" "$STAGE_APP/Contents/MacOS/lumen-cli"

cat > "$STAGE_APP/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Lumen</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.lumen.hue.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Lumen</string>
    <key>CFBundleDisplayName</key>
    <string>Lumen</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Lumen discovers and controls your Philips Hue Bridges directly over your local network via HTTPS CLIP API v2.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_hue._tcp</string>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.lumen.hue.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>lumen</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "4/5 Codesigning (ad-hoc)…"
codesign --force --deep --sign - "$STAGE_APP"

echo "5/5 Installing to ${INSTALL_PATH}..."
pkill -x Lumen 2>/dev/null || true
rm -rf "$INSTALL_PATH"
cp -R "$STAGE_APP" "$INSTALL_PATH"

echo "Installed successfully at $INSTALL_PATH"
