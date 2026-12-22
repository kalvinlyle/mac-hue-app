import Foundation

public enum BridgeModel: String, Codable, Sendable {
    case bridgePro = "Bridge Pro"
    case bridgeV2 = "Bridge v2"
    case unknown = "Hue Bridge"

    public static func from(modelId: String?) -> BridgeModel {
        guard let modelId else { return .unknown }
        switch modelId.uppercased() {
        case "BSB003": return .bridgePro
        case "BSB002": return .bridgeV2
        default: return .unknown
        }
    }
}

public enum ConnectionStatus: String, Codable, Sendable {
    case connected = "HTTPS · SSE Live"
    case reconnecting = "Reconnecting…"
    case offline = "Offline"
    case pairing = "Press Link Button"
}

public struct HueBridgeConfig: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var ipAddress: String
    public var model: BridgeModel
    public var modelId: String
    public var softwareVersion: String
    public var status: ConnectionStatus
    public var latencyMs: Int
    public var zigbeeChannel: Int
    public var lastSeen: Date

    public init(
        id: String,
        name: String,
        ipAddress: String,
        model: BridgeModel = .unknown,
        modelId: String = "",
        softwareVersion: String = "",
        status: ConnectionStatus = .connected,
        latencyMs: Int = 0,
        zigbeeChannel: Int = 0,
        lastSeen: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.ipAddress = ipAddress
        self.model = model
        self.modelId = modelId
        self.softwareVersion = softwareVersion
        self.status = status
        self.latencyMs = latencyMs
        self.zigbeeChannel = zigbeeChannel
        self.lastSeen = lastSeen
    }
}

public struct DiscoveredBridge: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var ipAddress: String
    public var modelId: String
    public var softwareVersion: String
    public var source: String // "Bonjour", "Cloud", "Manual"

    public init(
        id: String,
        name: String,
        ipAddress: String,
        modelId: String = "",
        softwareVersion: String = "",
        source: String
    ) {
        self.id = id
        self.name = name
        self.ipAddress = ipAddress
        self.modelId = modelId
        self.softwareVersion = softwareVersion
        self.source = source
    }
}

public struct HueLight: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var bridgeId: String
    public var name: String
    public var isOn: Bool
    public var brightness: Int? // 1...100 when dimmable, nil for on/off devices
    public var kelvin: Int? // 2000...6500 when reported valid by bridge, nil otherwise
    public var hexColor: String? // sRGB hex derived strictly from bridge xy or valid mirek
    public var supportsColor: Bool
    public var supportsKelvin: Bool
    public var isGradient: Bool
    public var gradientStops: [String]
    public var isReachable: Bool

    public init(
        id: String,
        bridgeId: String,
        name: String,
        isOn: Bool,
        brightness: Int? = nil,
        kelvin: Int? = nil,
        hexColor: String? = nil,
        supportsColor: Bool = false,
        supportsKelvin: Bool = false,
        isGradient: Bool = false,
        gradientStops: [String] = [],
        isReachable: Bool = true
    ) {
        self.id = id
        self.bridgeId = bridgeId
        self.name = name
        self.isOn = isOn
        self.brightness = brightness.map { max(1, min(100, $0)) }
        self.kelvin = kelvin.map { max(2000, min(6500, $0)) }
        self.hexColor = hexColor
        self.supportsColor = supportsColor
        self.supportsKelvin = supportsKelvin
        self.isGradient = isGradient
        self.gradientStops = gradientStops
        self.isReachable = isReachable
    }
}

public struct HueRoom: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var bridgeId: String
    public var bridgeName: String
    public var name: String
    public var isZone: Bool
    public var groupedLightId: String?
    public var isPinned: Bool
    public var isOn: Bool
    public var brightness: Int? // 1...100 when room contains dimmable lights, nil otherwise
    public var activeSceneId: String?
    public var lights: [HueLight]

    public init(
        id: String,
        bridgeId: String,
        bridgeName: String,
        name: String,
        isZone: Bool = false,
        groupedLightId: String? = nil,
        isPinned: Bool = true,
        isOn: Bool,
        brightness: Int? = nil,
        activeSceneId: String? = nil,
        lights: [HueLight]
    ) {
        self.id = id
        self.bridgeId = bridgeId
        self.bridgeName = bridgeName
        self.name = name
        self.isZone = isZone
        self.groupedLightId = groupedLightId
        self.isPinned = isPinned
        self.isOn = isOn
        self.brightness = brightness.map { max(1, min(100, $0)) }
        self.activeSceneId = activeSceneId
        self.lights = lights
    }

    public var primaryGlowHex: String? {
        lights.first(where: { $0.isOn && $0.hexColor != nil })?.hexColor
    }

    public var activeLightCount: Int {
        lights.filter(\.isOn).count
    }
}

public struct HueSceneLightAction: Identifiable, Codable, Sendable, Equatable {
    public var lightId: String
    public var isOn: Bool
    public var brightness: Int? // 1...100
    public var hexColor: String? // "#rrggbb" when in color mode
    public var kelvin: Int? // 2000...6500 when in white/color-temperature mode
    public var gradientStops: [String]

    public var id: String { lightId }

    public init(
        lightId: String,
        isOn: Bool = true,
        brightness: Int? = nil,
        hexColor: String? = nil,
        kelvin: Int? = nil,
        gradientStops: [String] = []
    ) {
        self.lightId = lightId
        self.isOn = isOn
        self.brightness = brightness.map { max(1, min(100, $0)) }
        self.hexColor = hexColor
        self.kelvin = kelvin.map { max(2000, min(6500, $0)) }
        self.gradientStops = gradientStops
    }

    public init(from light: HueLight) {
        self.lightId = light.id
        self.isOn = light.isOn
        self.brightness = light.brightness
        if light.isGradient && !light.gradientStops.isEmpty {
            self.hexColor = nil
            self.kelvin = nil
            self.gradientStops = light.gradientStops
        } else if light.supportsKelvin, let k = light.kelvin {
            self.hexColor = nil
            self.kelvin = k
            self.gradientStops = []
        } else if light.supportsColor, let hex = light.hexColor {
            self.hexColor = hex
            self.kelvin = nil
            self.gradientStops = []
        } else {
            self.hexColor = nil
            self.kelvin = nil
            self.gradientStops = []
        }
    }
}

public struct HueScenePalette: Codable, Sendable, Equatable {
    public struct ColorEntry: Codable, Sendable, Equatable {
        public var hex: String
        public var brightness: Double?
        public var xy: CIEXY?

        public init(hex: String, brightness: Double? = nil, xy: CIEXY? = nil) {
            self.hex = hex
            self.brightness = brightness.map { max(1.0, min(100.0, $0)) }
            self.xy = xy
        }
    }

    public struct ColorTemperatureEntry: Codable, Sendable, Equatable {
        public var mirek: Int
        public var brightness: Double?

        public init(mirek: Int, brightness: Double? = nil) {
            self.mirek = max(153, min(500, mirek))
            self.brightness = brightness.map { max(1.0, min(100.0, $0)) }
        }
    }

    public var colors: [ColorEntry]
    public var colorTemperatures: [ColorTemperatureEntry]
    public var dimming: [Double]

    public init(
        colors: [ColorEntry] = [],
        colorTemperatures: [ColorTemperatureEntry] = [],
        dimming: [Double] = []
    ) {
        self.colors = colors
        self.colorTemperatures = colorTemperatures
        self.dimming = dimming.map { max(1.0, min(100.0, $0)) }
    }

    public var isEmpty: Bool {
        colors.isEmpty && colorTemperatures.isEmpty
    }

    public var displayHexColors: [String] {
        colors.map(\.hex) + colorTemperatures.map { ColorMath.hex(fromKelvin: ColorMath.kelvin(fromMirek: $0.mirek)) }
    }
}

public struct HueScene: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var bridgeId: String
    public var roomId: String?
    public var name: String
    public var isDynamic: Bool
    public var dynamicSpeed: Double? // 0.0...1.0 when reported by bridge
    public var brightness: Int? // reported by bridge when present
    public var kelvin: Int? // reported by bridge when present
    public var paletteHex: [String] // strictly bridge-reported palette colors (empty if none)
    public var palette: HueScenePalette? // structured bridge palette preserving color_temperature & per-entry brightness
    public var actions: [HueSceneLightAction]

    public init(
        id: String,
        bridgeId: String,
        roomId: String? = nil,
        name: String,
        isDynamic: Bool = false,
        dynamicSpeed: Double? = nil,
        brightness: Int? = nil,
        kelvin: Int? = nil,
        paletteHex: [String] = [],
        palette: HueScenePalette? = nil,
        actions: [HueSceneLightAction] = []
    ) {
        self.id = id
        self.bridgeId = bridgeId
        self.roomId = roomId
        self.name = name
        self.isDynamic = isDynamic
        self.dynamicSpeed = dynamicSpeed.map { max(0.0, min(1.0, $0)) }
        self.brightness = brightness.map { max(1, min(100, $0)) }
        self.kelvin = kelvin.map { max(2000, min(6500, $0)) }
        self.paletteHex = paletteHex
        self.palette = palette
        self.actions = actions
    }

    private enum CodingKeys: String, CodingKey {
        case id, bridgeId, roomId, name, isDynamic, dynamicSpeed, brightness, kelvin, paletteHex, palette, actions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        bridgeId = try c.decode(String.self, forKey: .bridgeId)
        roomId = try c.decodeIfPresent(String.self, forKey: .roomId)
        name = try c.decode(String.self, forKey: .name)
        isDynamic = try c.decodeIfPresent(Bool.self, forKey: .isDynamic) ?? false
        dynamicSpeed = try c.decodeIfPresent(Double.self, forKey: .dynamicSpeed)
        brightness = try c.decodeIfPresent(Int.self, forKey: .brightness)
        kelvin = try c.decodeIfPresent(Int.self, forKey: .kelvin)
        paletteHex = try c.decodeIfPresent([String].self, forKey: .paletteHex) ?? []
        palette = try c.decodeIfPresent(HueScenePalette.self, forKey: .palette)
        actions = try c.decodeIfPresent([HueSceneLightAction].self, forKey: .actions) ?? []
    }
}

public enum AutomationLayer: String, Codable, Sendable, CaseIterable {
    case bridge = "Bridge-Side"
    case mac = "Mac-Side"
}

public enum MacTriggerType: String, Codable, Sendable, CaseIterable {
    case cameraOnAir = "Mac Camera Active (Auto-Restore)"
    case macSleep = "Mac Sleep / Screen Lock"
    case macWake = "Mac Wake / Unlock"
}

public enum AutomationActionType: String, Codable, Sendable, CaseIterable {
    case activateScene = "Activate Scene"
    case turnOff = "Turn Room Off"
    case turnOn = "Turn Room On"
    case setBrightnessKelvin = "Set Brightness & Kelvin"
}

public struct AutomationRule: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var layer: AutomationLayer
    public var name: String
    public var isEnabled: Bool
    public var trigger: String
    public var macTrigger: MacTriggerType?
    public var targetRoomId: String
    public var targetRoomName: String
    public var actionType: AutomationActionType
    public var sceneId: String?
    public var sceneName: String?
    public var brightness: Int?
    public var kelvin: Int?
    public var restorePriorState: Bool
    public var bridgeResourceId: String?

    public init(
        id: String = UUID().uuidString,
        layer: AutomationLayer,
        name: String,
        isEnabled: Bool = true,
        trigger: String,
        macTrigger: MacTriggerType? = nil,
        targetRoomId: String,
        targetRoomName: String,
        actionType: AutomationActionType,
        sceneId: String? = nil,
        sceneName: String? = nil,
        brightness: Int? = nil,
        kelvin: Int? = nil,
        restorePriorState: Bool = false,
        bridgeResourceId: String? = nil
    ) {
        self.id = id
        self.layer = layer
        self.name = name
        self.isEnabled = isEnabled
        self.trigger = trigger
        self.macTrigger = macTrigger
        self.targetRoomId = targetRoomId
        self.targetRoomName = targetRoomName
        self.actionType = actionType
        self.sceneId = sceneId
        self.sceneName = sceneName
        self.brightness = brightness
        self.kelvin = kelvin
        self.restorePriorState = restorePriorState
        self.bridgeResourceId = bridgeResourceId
    }

    public var actionSummary: String {
        switch actionType {
        case .activateScene:
            return "Scene: \(sceneName ?? "Selected")"
        case .turnOff:
            return "Turn off"
        case .turnOn:
            return "Turn on"
        case .setBrightnessKelvin:
            let b = brightness ?? 80
            let k = kelvin ?? 4000
            return "\(k)K · \(b)%"
        }
    }
}

public enum EventSource: String, Codable, Sendable, CaseIterable {
    case bridge = "Bridge"
    case sensor = "Sensor"
    case mac = "Mac"
    case manual = "Manual"
    case system = "System"
}

public struct ActivityEvent: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var timestamp: Date
    public var source: EventSource
    public var summary: String
    public var transport: String

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        source: EventSource,
        summary: String,
        transport: String = "SSE"
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.summary = summary
        self.transport = transport
    }
}

public struct AccessoryHealth: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var bridgeId: String
    public var bridgeName: String
    public var name: String
    public var productName: String
    public var detail: String
    public var batteryPercent: Int?
    public var isReachable: Bool
    public var temperatureC: Double?
    public var motionDetected: Bool?
    public var motionResourceId: String?
    public var temperatureResourceId: String?
    public var powerResourceId: String?

    public init(
        id: String,
        bridgeId: String,
        bridgeName: String,
        name: String,
        productName: String,
        detail: String,
        batteryPercent: Int? = nil,
        isReachable: Bool = true,
        temperatureC: Double? = nil,
        motionDetected: Bool? = nil,
        motionResourceId: String? = nil,
        temperatureResourceId: String? = nil,
        powerResourceId: String? = nil
    ) {
        self.id = id
        self.bridgeId = bridgeId
        self.bridgeName = bridgeName
        self.name = name
        self.productName = productName
        self.detail = detail
        self.batteryPercent = batteryPercent.map { max(0, min(100, $0)) }
        self.isReachable = isReachable
        self.temperatureC = temperatureC
        self.motionDetected = motionDetected
        self.motionResourceId = motionResourceId
        self.temperatureResourceId = temperatureResourceId
        self.powerResourceId = powerResourceId
    }

    public mutating func rebuildDetail() {
        var parts: [String] = []
        if !productName.isEmpty { parts.append(productName) }
        if let t = temperatureC { parts.append(String(format: "%.1f °C", t)) }
        if let m = motionDetected { parts.append(m ? "Motion active" : "Idle") }
        if !isReachable { parts.append("Unreachable") }
        detail = parts.isEmpty ? "Connected" : parts.joined(separator: " · ")
    }
}

public enum HueDeviceCategory: String, Codable, Sendable, CaseIterable {
    case motionSensor = "Motion Sensors"
    case switchButton = "Switches & Dials"
    case light = "Lights"
    case plug = "Smart Plugs"
    case bridge = "Bridges"
    case other = "Other"

    public var singularLabel: String {
        switch self {
        case .motionSensor: return "Motion Sensor"
        case .switchButton: return "Switch"
        case .light: return "Light"
        case .plug: return "Smart Plug"
        case .bridge: return "Bridge"
        case .other: return "Accessory"
        }
    }
}

public struct HueDevice: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var bridgeId: String
    public var bridgeName: String
    public var name: String
    public var productName: String
    public var modelId: String
    public var softwareVersion: String
    public var archetype: String
    public var category: HueDeviceCategory
    public var isReachable: Bool
    public var zigbeeStatus: String
    public var roomId: String?
    public var roomName: String?

    // Power
    public var powerResourceId: String?
    public var batteryPercent: Int?
    public var batteryState: String?

    // Light / Plug
    public var lightResourceId: String?

    // Motion sensor
    public var motionResourceId: String?
    public var motionEnabled: Bool?
    public var motionDetected: Bool?
    public var motionSensitivity: Int?
    public var motionSensitivityMax: Int?

    // Ambient light level sensor
    public var lightLevelResourceId: String?
    public var lightLevelEnabled: Bool?
    public var lightLevel: Int?

    // Temperature sensor
    public var temperatureResourceId: String?
    public var temperatureEnabled: Bool?
    public var temperatureC: Double?

    // Buttons / Rotary dials
    public var buttonResourceIds: [String]
    public var rotaryResourceIds: [String]

    public init(
        id: String,
        bridgeId: String,
        bridgeName: String,
        name: String,
        productName: String,
        modelId: String = "",
        softwareVersion: String = "",
        archetype: String = "",
        category: HueDeviceCategory,
        isReachable: Bool = true,
        zigbeeStatus: String = "connected",
        roomId: String? = nil,
        roomName: String? = nil,
        powerResourceId: String? = nil,
        batteryPercent: Int? = nil,
        batteryState: String? = nil,
        lightResourceId: String? = nil,
        motionResourceId: String? = nil,
        motionEnabled: Bool? = nil,
        motionDetected: Bool? = nil,
        motionSensitivity: Int? = nil,
        motionSensitivityMax: Int? = nil,
        lightLevelResourceId: String? = nil,
        lightLevelEnabled: Bool? = nil,
        lightLevel: Int? = nil,
        temperatureResourceId: String? = nil,
        temperatureEnabled: Bool? = nil,
        temperatureC: Double? = nil,
        buttonResourceIds: [String] = [],
        rotaryResourceIds: [String] = []
    ) {
        self.id = id
        self.bridgeId = bridgeId
        self.bridgeName = bridgeName
        self.name = name
        self.productName = productName
        self.modelId = modelId
        self.softwareVersion = softwareVersion
        self.archetype = archetype
        self.category = category
        self.isReachable = isReachable
        self.zigbeeStatus = zigbeeStatus
        self.roomId = roomId
        self.roomName = roomName
        self.powerResourceId = powerResourceId
        self.batteryPercent = batteryPercent.map { max(0, min(100, $0)) }
        self.batteryState = batteryState
        self.lightResourceId = lightResourceId
        self.motionResourceId = motionResourceId
        self.motionEnabled = motionEnabled
        self.motionDetected = motionDetected
        self.motionSensitivity = motionSensitivity
        self.motionSensitivityMax = motionSensitivityMax
        self.lightLevelResourceId = lightLevelResourceId
        self.lightLevelEnabled = lightLevelEnabled
        self.lightLevel = lightLevel
        self.temperatureResourceId = temperatureResourceId
        self.temperatureEnabled = temperatureEnabled
        self.temperatureC = temperatureC
        self.buttonResourceIds = buttonResourceIds
        self.rotaryResourceIds = rotaryResourceIds
    }

    /// Converts Hue raw `light_level` (`10000 * log10(lux) + 1`) into approximate lux.
    public var ambientLux: Double? {
        guard let raw = lightLevel else { return nil }
        if raw <= 0 { return 0 }
        return pow(10.0, Double(raw - 1) / 10000.0)
    }

    public var summarySubtitle: String {
        var parts: [String] = []
        if let roomName, !roomName.isEmpty { parts.append(roomName) }
        if !productName.isEmpty { parts.append(productName) }
        if let detected = motionDetected {
            if motionEnabled == false {
                parts.append("Sensor paused")
            } else {
                parts.append(detected ? "Motion active" : "Idle")
            }
        }
        if let t = temperatureC {
            parts.append(String(format: "%.1f °C", t))
        }
        if !isReachable { parts.append("Unreachable") }
        return parts.joined(separator: " · ")
    }
}

public struct HueBehaviorScript: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var bridgeId: String
    public var name: String
    public var category: String
    public var description: String
    public var version: String

    public init(
        id: String,
        bridgeId: String,
        name: String,
        category: String = "automation",
        description: String = "",
        version: String = ""
    ) {
        self.id = id
        self.bridgeId = bridgeId
        self.name = name
        self.category = category
        self.description = description
        self.version = version
    }
}

public enum BridgeAutomationKind: String, Codable, Sendable, CaseIterable {
    case motionSensor = "Motion Sensor"
    case switchButton = "Switch / Button"
    case wakeUp = "Wake Up"
    case goToSleep = "Go to Sleep"
    case schedule = "Schedule"
    case timer = "Timer"
    case other = "Custom"
}

public struct BridgeBehaviorInstance: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var bridgeId: String
    public var bridgeName: String
    public var name: String
    public var scriptId: String
    public var scriptName: String
    public var scriptCategory: String
    public var isEnabled: Bool
    public var status: String
    public var lastError: String
    public var configurationJSON: String
    public var sourceDeviceId: String?
    public var targetRoomIds: [String]
    public var kind: BridgeAutomationKind

    public init(
        id: String,
        bridgeId: String,
        bridgeName: String,
        name: String,
        scriptId: String,
        scriptName: String = "",
        scriptCategory: String = "",
        isEnabled: Bool,
        status: String,
        lastError: String = "",
        configurationJSON: String = "{}",
        sourceDeviceId: String? = nil,
        targetRoomIds: [String] = [],
        kind: BridgeAutomationKind = .other
    ) {
        self.id = id
        self.bridgeId = bridgeId
        self.bridgeName = bridgeName
        self.name = name
        self.scriptId = scriptId
        self.scriptName = scriptName
        self.scriptCategory = scriptCategory
        self.isEnabled = isEnabled
        self.status = status
        self.lastError = lastError
        self.configurationJSON = configurationJSON
        self.sourceDeviceId = sourceDeviceId
        self.targetRoomIds = targetRoomIds
        self.kind = kind
    }
}

public struct BridgeBackupSnapshot: Codable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var bridges: [HueBridgeConfig]
    public var rooms: [HueRoom]
    public var scenes: [HueScene]
    public var accessories: [AccessoryHealth]
    public var bridgeBehaviors: [BridgeBehaviorInstance]
    public var macAutomations: [AutomationRule]

    public init(
        schemaVersion: Int = 1,
        exportedAt: Date = Date(),
        bridges: [HueBridgeConfig],
        rooms: [HueRoom],
        scenes: [HueScene],
        accessories: [AccessoryHealth],
        bridgeBehaviors: [BridgeBehaviorInstance],
        macAutomations: [AutomationRule]
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.bridges = bridges
        self.rooms = rooms
        self.scenes = scenes
        self.accessories = accessories
        self.bridgeBehaviors = bridgeBehaviors
        self.macAutomations = macAutomations
    }
}

public struct RoomStateSnapshot: Codable, Sendable, Equatable {
    public var roomId: String
    public var isOn: Bool
    public var brightness: Int?
    public var activeSceneId: String?
    public var lights: [HueLight]

    public init(room: HueRoom) {
        self.roomId = room.id
        self.isOn = room.isOn
        self.brightness = room.brightness
        self.activeSceneId = room.activeSceneId
        self.lights = room.lights
    }
}
