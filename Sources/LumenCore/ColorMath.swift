import Foundation

public struct CIEXY: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = max(0.0, min(1.0, x))
        self.y = max(0.0, min(1.0, y))
    }
}

public struct RGBColor: Sendable, Equatable {
    public var r: Double // 0...1
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = max(0.0, min(1.0, r))
        self.g = max(0.0, min(1.0, g))
        self.b = max(0.0, min(1.0, b))
    }

    public var hexString: String {
        let ri = Int(round(r * 255.0))
        let gi = Int(round(g * 255.0))
        let bi = Int(round(b * 255.0))
        return String(format: "#%02x%02x%02x", ri, gi, bi)
    }

    public init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(r: r, g: g, b: b)
    }
}

public enum ColorMath {
    /// Convert Hue CLIP v2 Mirek (153...500) to Kelvin (2000...6535)
    public static func kelvin(fromMirek mirek: Int) -> Int {
        let clamped = max(153, min(500, mirek))
        return Int(round(1_000_000.0 / Double(clamped)))
    }

    /// Convert Kelvin (2000...6500) to Hue CLIP v2 Mirek (153...500)
    public static func mirek(fromKelvin kelvin: Int) -> Int {
        let clamped = max(2000, min(6500, kelvin))
        return max(153, min(500, Int(round(1_000_000.0 / Double(clamped)))))
    }

    /// Approximate sRGB hex from Kelvin color temperature (Tanner Helland curve, tuned for UI glow)
    public static func hex(fromKelvin kelvin: Int) -> String {
        let temp = Double(max(1800, min(6500, kelvin))) / 100.0
        let r: Double
        let g: Double
        let b: Double

        if temp <= 66 {
            r = 255
            g = 99.4708025861 * log(temp) - 161.1195681661
            if temp <= 19 {
                b = 0
            } else {
                b = 138.5177312231 * log(temp - 10) - 305.0447927307
            }
        } else {
            r = 329.698727446 * pow(temp - 60, -0.1332047592)
            g = 288.1221695283 * pow(temp - 60, -0.0755148492)
            b = 255
        }

        return RGBColor(
            r: max(0, min(255, r)) / 255.0,
            g: max(0, min(255, g)) / 255.0,
            b: max(0, min(255, b)) / 255.0
        ).hexString
    }

    /// Convert sRGB hex to CIE 1931 xy (Wide RGB D65 matrix recommended by Philips Hue CLIP v2)
    public static func xy(fromHex hex: String) -> CIEXY {
        guard let rgb = RGBColor(hex: hex) else { return CIEXY(x: 0.45, y: 0.41) }

        func linearize(_ c: Double) -> Double {
            c > 0.04045 ? pow((c + 0.055) / 1.055, 2.4) : c / 12.92
        }

        let r = linearize(rgb.r)
        let g = linearize(rgb.g)
        let b = linearize(rgb.b)

        let X = r * 0.664511 + g * 0.154324 + b * 0.162028
        let Y = r * 0.283881 + g * 0.668433 + b * 0.047685
        let Z = r * 0.000088 + g * 0.072310 + b * 0.986039

        let sum = X + Y + Z
        guard sum > 0 else { return CIEXY(x: 0.3127, y: 0.3290) }
        return CIEXY(x: X / sum, y: Y / sum)
    }

    /// Convert CIE 1931 xy + brightness (0...1) to sRGB hex using the standard IEC 61966-2-1 XYZ -> sRGB D65 matrix.
    public static func hex(fromXY xy: CIEXY, brightness: Double = 1.0) -> String {
        let y = max(0.0001, xy.y)
        let z = max(0.0, 1.0 - xy.x - y)
        let Y = max(0.05, min(1.0, brightness))
        let X = (Y / y) * xy.x
        let Z = (Y / y) * z

        var r = X * 3.2406 - Y * 1.5372 - Z * 0.4986
        var g = -X * 0.9689 + Y * 1.8758 + Z * 0.0415
        var b = X * 0.0557 - Y * 0.2040 + Z * 1.0570

        r = max(0.0, r)
        g = max(0.0, g)
        b = max(0.0, b)

        let maxComponent = max(r, max(g, b))
        if maxComponent > 1.0 {
            r /= maxComponent
            g /= maxComponent
            b /= maxComponent
        }

        func gamma(_ c: Double) -> Double {
            let clamped = max(0.0, min(1.0, c))
            return clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
        }

        return RGBColor(r: gamma(r), g: gamma(g), b: gamma(b)).hexString
    }
}

public enum DimmingMode: String, Codable, Sendable, CaseIterable {
    case proportional = "Proportional"
    case matchAll = "Match All"
}

public enum DimmingEngine {
    /// Scales dimmable lights in a room either proportionally (preserving relative brightness offsets between bulbs)
    /// or uniformly ("Match All"). Non-dimmable devices (`brightness == nil`) are left untouched.
    public static func applyRoomBrightness(
        room: inout HueRoom,
        targetAverage: Int,
        mode: DimmingMode
    ) {
        let clampedTarget = max(1, min(100, targetAverage))
        if !room.isOn {
            room.isOn = true
            for idx in room.lights.indices {
                room.lights[idx].isOn = true
            }
        }

        let activeDimmable = room.lights.indices.filter { room.lights[$0].isOn && room.lights[$0].brightness != nil }
        guard !activeDimmable.isEmpty else {
            return
        }

        switch mode {
        case .proportional:
            let sum = activeDimmable.reduce(0) { $0 + (room.lights[$1].brightness ?? clampedTarget) }
            let currentAvg = Double(sum) / Double(activeDimmable.count)
            let ratio = currentAvg > 0 ? Double(clampedTarget) / currentAvg : 1.0
            for idx in activeDimmable {
                let current = room.lights[idx].brightness ?? clampedTarget
                let scaled = Int(round(Double(current) * ratio))
                room.lights[idx].brightness = max(1, min(100, scaled))
            }
        case .matchAll:
            for idx in activeDimmable {
                room.lights[idx].brightness = clampedTarget
            }
        }
        room.brightness = clampedTarget
    }
}

public struct CircadianTarget: Sendable, Equatable {
    public var hour: Double
    public var kelvin: Int
    public var brightness: Int
    public var hexColor: String

    public var formattedTime: String {
        let h = Int(floor(hour)) % 24
        let m = Int(round((hour - floor(hour)) * 60)) % 60
        return String(format: "%02d:%02d", h, m)
    }
}

public enum CircadianEngine {
    /// Smooth 24h daylight bell: ramps up from 05:30 -> peaks at ~13:45 (5200K, 95%) -> warms down by 22:00 (2100K, 18%)
    public static func target(forHour hour: Double) -> CircadianTarget {
        let clamped = max(0.0, min(23.99, hour))
        let factor: Double
        if clamped >= 5.5 && clamped <= 22.0 {
            let rad = ((clamped - 5.5) / 16.5) * Double.pi
            factor = pow(max(0.0, sin(rad)), 1.15)
        } else {
            factor = 0.0
        }
        let kelvin = Int(round(2100.0 + factor * 3100.0))
        let brightness = Int(round(18.0 + factor * 77.0))
        return CircadianTarget(
            hour: clamped,
            kelvin: kelvin,
            brightness: brightness,
            hexColor: ColorMath.hex(fromKelvin: kelvin)
        )
    }
}
