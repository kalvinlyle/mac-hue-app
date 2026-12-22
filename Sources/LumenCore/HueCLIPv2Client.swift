import Darwin
import Foundation

/// TLS delegate that permits local Hue Bridge self-signed / Signify CA certificates
/// ONLY for private LAN IPv4 addresses (RFC1918) and `.local` mDNS hosts.
public final class HueBridgeTLSDelegate: NSObject, URLSessionDelegate, Sendable {
    public override init() { super.init() }

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              Self.isPrivateLANHost(challenge.protectionSpace.host)
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    public static func isPrivateLANHost(_ host: String) -> Bool {
        if host.hasPrefix("192.168.") || host.hasPrefix("10.") || host == "localhost" || host == "127.0.0.1" {
            return true
        }
        if host.hasPrefix("172.") {
            let parts = host.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return host.hasSuffix(".local")
    }
}

public enum HueClientError: LocalizedError, Sendable {
    case invalidURL
    case linkButtonNotPressed
    case httpError(Int, String)
    case bridgeError(String)
    case decodingError(String)
    case networkBlocked(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid Hue Bridge address."
        case .linkButtonNotPressed:
            return "Press the physical link button on your Hue Bridge."
        case let .httpError(code, msg):
            return "Bridge returned HTTP \(code): \(msg)"
        case let .bridgeError(msg):
            return "Bridge rejected command: \(msg)"
        case let .decodingError(msg):
            return "Could not decode Hue Bridge response: \(msg)"
        case let .networkBlocked(msg):
            return "Local Network access may be blocked in System Settings → Privacy & Security → Local Network (\(msg))."
        }
    }
}

// MARK: - Bridge Unauthenticated Config (/api/0/config)

public struct HueBridgeUnauthConfig: Decodable, Sendable {
    public let name: String?
    public let swversion: String?
    public let apiversion: String?
    public let mac: String?
    public let bridgeid: String?
    public let modelid: String?
}

// MARK: - CLIP v2 Wire DTOs

public struct CLIPv2Envelope<T: Decodable>: Decodable {
    public let data: [T]
}

public struct CLIPv2Ref: Decodable, Sendable {
    public let rid: String
    public let rtype: String
}

public struct CLIPv2Metadata: Decodable, Sendable {
    public let name: String?
    public let archetype: String?
}

public struct CLIPv2Light: Decodable, Sendable {
    public struct OnState: Decodable, Sendable { public let on: Bool }
    public struct Dimming: Decodable, Sendable { public let brightness: Double }
    public struct ColorTemp: Decodable, Sendable {
        public let mirek: Int?
        public let mirek_valid: Bool?
    }
    public struct ColorInfo: Decodable, Sendable {
        public struct XY: Decodable, Sendable { public let x: Double; public let y: Double }
        public let xy: XY?
    }
    public struct Gradient: Decodable, Sendable {
        public struct Point: Decodable, Sendable {
            public let color: ColorInfo?
        }
        public let points: [Point]?
        public let points_capable: Int?
    }

    public let id: String
    public let owner: CLIPv2Ref?
    public let metadata: CLIPv2Metadata?
    public let on: OnState?
    public let dimming: Dimming?
    public let color_temperature: ColorTemp?
    public let color: ColorInfo?
    public let gradient: Gradient?
}

public struct CLIPv2RoomOrZone: Decodable, Sendable {
    public let id: String
    public let type: String
    public let metadata: CLIPv2Metadata?
    public let children: [CLIPv2Ref]?
    public let services: [CLIPv2Ref]?
}

public struct CLIPv2Scene: Decodable, Sendable {
    public struct Palette: Decodable, Sendable {
        public struct ColorEntry: Decodable, Sendable {
            public let color: CLIPv2Light.ColorInfo?
            public let dimming: CLIPv2Light.Dimming?
        }
        public struct ColorTempEntry: Decodable, Sendable {
            public let color_temperature: CLIPv2Light.ColorTemp?
            public let dimming: CLIPv2Light.Dimming?
        }
        public let color: [ColorEntry]?
        public let color_temperature: [ColorTempEntry]?
        public let dimming: [CLIPv2Light.Dimming]?
    }
    public struct SceneAction: Decodable, Sendable {
        public struct ActionBody: Decodable, Sendable {
            public let on: CLIPv2Light.OnState?
            public let dimming: CLIPv2Light.Dimming?
            public let color: CLIPv2Light.ColorInfo?
            public let color_temperature: CLIPv2Light.ColorTemp?
            public let gradient: CLIPv2Light.Gradient?
        }
        public let target: CLIPv2Ref?
        public let action: ActionBody?
    }
    public let id: String
    public let metadata: CLIPv2Metadata?
    public let group: CLIPv2Ref?
    public let speed: Double?
    public let auto_dynamic: Bool?
    public let palette: Palette?
    public let actions: [SceneAction]?
}

public struct CLIPv2Device: Decodable, Sendable {
    public struct ProductData: Decodable, Sendable {
        public let product_name: String?
        public let model_id: String?
        public let software_version: String?
    }
    public let id: String
    public let metadata: CLIPv2Metadata?
    public let product_data: ProductData?
    public let services: [CLIPv2Ref]?
}

public struct CLIPv2DevicePower: Decodable, Sendable {
    public struct PowerState: Decodable, Sendable {
        public let battery_level: Int?
        public let battery_state: String?
    }
    public let id: String
    public let owner: CLIPv2Ref?
    public let power_state: PowerState?
}

public struct CLIPv2Temperature: Decodable, Sendable {
    public struct TempReport: Decodable, Sendable {
        public let temperature: Double?
    }
    public let id: String
    public let owner: CLIPv2Ref?
    public let enabled: Bool?
    public let temperature: TempReport?
}

public struct CLIPv2Motion: Decodable, Sendable {
    public struct MotionReport: Decodable, Sendable {
        public let motion: Bool?
    }
    public struct Sensitivity: Decodable, Sendable {
        public let status: String?
        public let sensitivity: Int?
        public let sensitivity_max: Int?
    }
    public let id: String
    public let owner: CLIPv2Ref?
    public let enabled: Bool?
    public let motion: MotionReport?
    public let sensitivity: Sensitivity?
}

public struct CLIPv2LightLevel: Decodable, Sendable {
    public struct LightReport: Decodable, Sendable {
        public let light_level: Int?
        public let light_level_valid: Bool?
    }
    public let id: String
    public let owner: CLIPv2Ref?
    public let enabled: Bool?
    public let light: LightReport?
}

public struct CLIPv2ZigbeeConnectivity: Decodable, Sendable {
    public let id: String
    public let owner: CLIPv2Ref?
    public let status: String?
}

public struct CLIPv2BehaviorScript: Decodable, Sendable {
    public struct Metadata: Decodable, Sendable {
        public let name: String?
        public let category: String?
    }
    public let id: String
    public let description: String?
    public let version: String?
    public let metadata: Metadata?
}

public struct CLIPv2BehaviorInstance: Decodable, Sendable {
    public let id: String
    public let metadata: CLIPv2Metadata?
    public let script_id: String?
    public let enabled: Bool?
    public let status: String?
}

public struct CLIPv2SSEEvent: Sendable {
    public struct SceneStatus: Sendable {
        public let active: String? // "inactive", "static", "dynamic_palette"
    }
    public struct Item: Sendable {
        public let id: String
        public let type: String
        public let enabled: Bool?
        public let metadataName: String?
        public let behaviorStatus: String?
        public let lastError: String?
        public let configurationJSON: String?
        public let on: CLIPv2Light.OnState?
        public let dimming: CLIPv2Light.Dimming?
        public let color: CLIPv2Light.ColorInfo?
        public let color_temperature: CLIPv2Light.ColorTemp?
        public let gradient: CLIPv2Light.Gradient?
        public let motion: CLIPv2Motion.MotionReport?
        public let lightLevel: Int?
        public let temperature: CLIPv2Temperature.TempReport?
        public let power_state: CLIPv2DevicePower.PowerState?
        public let status: SceneStatus?
    }
    public let id: String?
    public let type: String? // "update", "add", "delete"
    public let creationtime: String?
    public let data: [Item]?
}

public enum SSEStreamMessage: Sendable {
    case connected
    case events([CLIPv2SSEEvent])
}

public struct BridgeSnapshotResult: Sendable {
    public let rooms: [HueRoom]
    public let zones: [HueRoom]?
    public let scenes: [HueScene]?
    public let devices: [HueDevice]?
    public let accessories: [AccessoryHealth]?
    public let behaviorScripts: [HueBehaviorScript]?
    public let behaviors: [BridgeBehaviorInstance]?
    public let config: HueBridgeUnauthConfig?

    public init(
        rooms: [HueRoom],
        zones: [HueRoom]? = nil,
        scenes: [HueScene]? = nil,
        devices: [HueDevice]? = nil,
        accessories: [AccessoryHealth]? = nil,
        behaviorScripts: [HueBehaviorScript]? = nil,
        behaviors: [BridgeBehaviorInstance]? = nil,
        config: HueBridgeUnauthConfig? = nil
    ) {
        self.rooms = rooms
        self.zones = zones
        self.scenes = scenes
        self.devices = devices
        self.accessories = accessories
        self.behaviorScripts = behaviorScripts
        self.behaviors = behaviors
        self.config = config
    }
}

// MARK: - Bonjour Resolver (NetServiceBrowser on RunLoop — fast & reliable on macOS)

private final class BonjourHueDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate, @unchecked Sendable {
    private let browser = NetServiceBrowser()
    private var resolving: [NetService] = []
    private var results: [String: (name: String, ip: String, bridgeId: String, modelId: String)] = [:]
    private let lock = NSLock()

    func discover(timeout: TimeInterval) async -> [(name: String, ip: String, bridgeId: String, modelId: String)] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let runLoop = RunLoop.current
                self.browser.delegate = self
                self.browser.schedule(in: runLoop, forMode: .default)
                self.browser.searchForServices(ofType: "_hue._tcp.", inDomain: "local.")

                let deadline = Date().addingTimeInterval(timeout)
                while Date() < deadline {
                    runLoop.run(mode: .default, before: Date().addingTimeInterval(0.08))
                }

                self.browser.stop()
                self.browser.remove(from: runLoop, forMode: .default)
                self.lock.lock()
                for svc in self.resolving { svc.stop() }
                let finalList = Array(self.results.values)
                self.lock.unlock()
                continuation.resume(returning: finalList)
            }
        }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        lock.lock()
        resolving.append(service)
        lock.unlock()
        service.delegate = self
        service.schedule(in: RunLoop.current, forMode: .default)
        service.resolve(withTimeout: 2.0)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let ip = Self.extractIPv4(from: sender.addresses ?? []) else { return }
        var bridgeId = sender.name
        var modelId = ""
        if let txtData = sender.txtRecordData() {
            let dict = NetService.dictionary(fromTXTRecord: txtData)
            if let bidData = dict["bridgeid"], let bid = String(data: bidData, encoding: .utf8) {
                bridgeId = bid.uppercased()
            }
            if let midData = dict["modelid"], let mid = String(data: midData, encoding: .utf8) {
                modelId = mid
            }
        }
        lock.lock()
        results[ip] = (name: sender.name, ip: ip, bridgeId: bridgeId, modelId: modelId)
        lock.unlock()
    }

    private static func extractIPv4(from addresses: [Data]) -> String? {
        for data in addresses {
            let ip: String? = data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return nil }
                let sa = base.assumingMemoryBound(to: sockaddr.self)
                guard sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
                var addr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
                let bytes = buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
                return String(decoding: bytes, as: UTF8.self)
            }
            if let ip { return ip }
        }
        return nil
    }
}

// MARK: - CLIP v2 Client

public final class HueCLIPv2Client: @unchecked Sendable {
    private let session: URLSession
    private let sseSession: URLSession
    private let cloudSession: URLSession

    public init() {
        let delegate = HueBridgeTLSDelegate()

        let restConfig = URLSessionConfiguration.default
        restConfig.timeoutIntervalForRequest = 8
        restConfig.timeoutIntervalForResource = 20
        restConfig.httpMaximumConnectionsPerHost = 4
        self.session = URLSession(configuration: restConfig, delegate: delegate, delegateQueue: nil)

        // Dedicated long-lived session for CLIP v2 Server-Sent Events (/eventstream/clip/v2)
        // Must NOT have a short timeoutIntervalForResource, otherwise macOS kills the stream every N seconds!
        let streamConfig = URLSessionConfiguration.default
        streamConfig.timeoutIntervalForRequest = 86_400
        streamConfig.timeoutIntervalForResource = 604_800
        streamConfig.waitsForConnectivity = true
        streamConfig.httpMaximumConnectionsPerHost = 2
        self.sseSession = URLSession(configuration: streamConfig, delegate: delegate, delegateQueue: nil)

        self.cloudSession = URLSession(configuration: .default)
    }

    /// Queries unauthenticated `/api/0/config` over HTTPS to retrieve the bridge's actual name, modelId, bridgeid & firmware.
    public func fetchUnauthConfig(ipAddress: String) async -> HueBridgeUnauthConfig? {
        guard let url = URL(string: "https://\(ipAddress)/api/0/config") else { return nil }
        do {
            let (data, _) = try await session.data(from: url)
            return try JSONDecoder().decode(HueBridgeUnauthConfig.self, from: data)
        } catch {
            return nil
        }
    }

    /// Discovers real Hue Bridges via mDNS Bonjour (`_hue._tcp.`) + Hue Cloud (`discovery.meethue.com`)
    /// and enriches each with its live `/api/0/config` name & model.
    public func discoverBridges(timeoutSeconds: Double = 2.0) async -> [DiscoveredBridge] {
        async let bonjourTask = BonjourHueDiscovery().discover(timeout: timeoutSeconds)
        async let cloudTask = discoverViaCloud()

        var byIP: [String: DiscoveredBridge] = [:]
        for item in await cloudTask {
            byIP[item.ipAddress] = item
        }
        for item in await bonjourTask {
            byIP[item.ip] = DiscoveredBridge(
                id: item.bridgeId,
                name: item.name,
                ipAddress: item.ip,
                modelId: item.modelId,
                source: "Bonjour"
            )
        }

        // Enrich every discovered IP with real /api/0/config metadata (real user-configured bridge name!)
        var enriched: [DiscoveredBridge] = []
        for var b in byIP.values {
            if let cfg = await fetchUnauthConfig(ipAddress: b.ipAddress) {
                if let realName = cfg.name, !realName.isEmpty { b.name = realName }
                if let bid = cfg.bridgeid, !bid.isEmpty { b.id = bid.uppercased() }
                if let mid = cfg.modelid, !mid.isEmpty { b.modelId = mid }
                if let sw = cfg.swversion, !sw.isEmpty { b.softwareVersion = sw }
            }
            enriched.append(b)
        }

        return enriched.sorted { $0.ipAddress < $1.ipAddress }
    }

    private func discoverViaCloud() async -> [DiscoveredBridge] {
        struct CloudEntry: Decodable {
            let id: String
            let internalipaddress: String
        }
        guard let url = URL(string: "https://discovery.meethue.com") else { return [] }
        do {
            let (data, _) = try await cloudSession.data(from: url)
            let entries = try JSONDecoder().decode([CloudEntry].self, from: data)
            return entries.map {
                DiscoveredBridge(id: $0.id.uppercased(), name: "Hue Bridge", ipAddress: $0.internalipaddress, source: "Cloud")
            }
        } catch {
            return []
        }
    }

    /// Pairs with a Hue Bridge over HTTPS after the physical link button is pressed.
    public func pairBridge(ipAddress: String, deviceName: String = "Lumen#macOS") async throws -> String {
        guard let url = URL(string: "https://\(ipAddress)/api") else { throw HueClientError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "devicetype": deviceName,
            "generateclientkey": true
        ])

        let (data, _) = try await session.data(for: req)
        struct PairResponse: Decodable {
            struct Success: Decodable { let username: String }
            struct Err: Decodable { let type: Int; let description: String }
            let success: Success?
            let error: Err?
        }

        let responses = try JSONDecoder().decode([PairResponse].self, from: data)
        if let username = responses.first?.success?.username {
            return username
        }
        if let err = responses.first?.error, err.type == 101 {
            throw HueClientError.linkButtonNotPressed
        }
        throw HueClientError.httpError(400, responses.first?.error?.description ?? "Pairing failed")
    }

    public func fetchResources<T: Decodable>(
        bridgeIP: String,
        appKey: String,
        endpoint: String,
        as type: T.Type
    ) async throws -> [T] {
        guard let url = URL(string: "https://\(bridgeIP)/clip/v2/resource/\(endpoint)") else {
            throw HueClientError.invalidURL
        }
        var req = URLRequest(url: url)
        req.setValue(appKey, forHTTPHeaderField: "hue-application-key")
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw HueClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        let env = try JSONDecoder().decode(CLIPv2Envelope<T>.self, from: data)
        return env.data
    }

    /// Validates both HTTP status code AND CLIP v2 JSON `errors` array (which Hue Bridge can return inside HTTP 200/207).
    public static func validateCLIPv2Response(data: Data, statusCode: Int) throws {
        struct ErrorBody: Decodable {
            struct Entry: Decodable { let description: String }
            let errors: [Entry]?
        }
        let parsedErrors = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.errors ?? []
        if !(200...299).contains(statusCode) {
            let detail = parsedErrors.isEmpty
                ? (String(data: data, encoding: .utf8) ?? "")
                : parsedErrors.map(\.description).joined(separator: "; ")
            throw HueClientError.httpError(statusCode, detail)
        }
        if !parsedErrors.isEmpty {
            throw HueClientError.bridgeError(parsedErrors.map(\.description).joined(separator: "; "))
        }
    }

    public func putResource(
        bridgeIP: String,
        appKey: String,
        endpoint: String,
        id: String,
        payload: [String: Any]
    ) async throws {
        guard let url = URL(string: "https://\(bridgeIP)/clip/v2/resource/\(endpoint)/\(id)") else {
            throw HueClientError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue(appKey, forHTTPHeaderField: "hue-application-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        try Self.validateCLIPv2Response(data: data, statusCode: status)
    }

    public func postResource(
        bridgeIP: String,
        appKey: String,
        endpoint: String,
        payload: [String: Any]
    ) async throws -> String? {
        guard let url = URL(string: "https://\(bridgeIP)/clip/v2/resource/\(endpoint)") else {
            throw HueClientError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(appKey, forHTTPHeaderField: "hue-application-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        try Self.validateCLIPv2Response(data: data, statusCode: status)
        let env = try? JSONDecoder().decode(CLIPv2Envelope<CLIPv2Ref>.self, from: data)
        return env?.data.first?.rid
    }

    public func deleteResource(
        bridgeIP: String,
        appKey: String,
        endpoint: String,
        id: String
    ) async throws {
        guard let url = URL(string: "https://\(bridgeIP)/clip/v2/resource/\(endpoint)/\(id)") else {
            throw HueClientError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue(appKey, forHTTPHeaderField: "hue-application-key")
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        try Self.validateCLIPv2Response(data: data, statusCode: status)
    }

    public func updateLight(
        bridgeIP: String,
        appKey: String,
        lightId: String,
        isOn: Bool? = nil,
        brightness: Int? = nil,
        hexColor: String? = nil,
        kelvin: Int? = nil,
        gradientStops: [String]? = nil,
        transitionMs: Int = 400
    ) async throws {
        var body: [String: Any] = [
            "dynamics": ["duration": transitionMs]
        ]
        if let isOn { body["on"] = ["on": isOn] }
        if let brightness { body["dimming"] = ["brightness": Double(max(1, min(100, brightness)))] }
        if let hexColor {
            let xy = ColorMath.xy(fromHex: hexColor)
            body["color"] = ["xy": ["x": xy.x, "y": xy.y]]
        } else if let kelvin {
            body["color_temperature"] = ["mirek": ColorMath.mirek(fromKelvin: kelvin)]
        }
        if let gradientStops, gradientStops.count >= 2 {
            body["gradient"] = [
                "points": gradientStops.prefix(5).map { hex in
                    let xy = ColorMath.xy(fromHex: hex)
                    return ["color": ["xy": ["x": xy.x, "y": xy.y]]]
                }
            ]
        }
        try await putResource(bridgeIP: bridgeIP, appKey: appKey, endpoint: "light", id: lightId, payload: body)
    }

    public func recallScene(
        bridgeIP: String,
        appKey: String,
        sceneId: String,
        dynamic: Bool,
        speed: Double? = nil,
        durationMs: Int? = nil
    ) async throws {
        var recallObj: [String: Any] = [
            "action": dynamic ? "dynamic_palette" : "active"
        ]
        if let durationMs {
            recallObj["duration"] = durationMs
        }
        var body: [String: Any] = ["recall": recallObj]
        if dynamic, let speed {
            body["speed"] = max(0.0, min(1.0, speed))
        }

        do {
            try await putResource(bridgeIP: bridgeIP, appKey: appKey, endpoint: "scene", id: sceneId, payload: body)
        } catch {
            // If dynamic_palette or speed is rejected by the bridge for this scene, retry with standard active recall.
            if dynamic {
                let fallback: [String: Any] = ["recall": ["action": "active"]]
                try await putResource(bridgeIP: bridgeIP, appKey: appKey, endpoint: "scene", id: sceneId, payload: fallback)
            } else {
                throw error
            }
        }
    }

    /// Builds a CLIP v2 scene payload for POST (create) or PUT (update).
    /// Passing `nil` for `actions`, `paletteHex`, and `structuredPalette` omits those fields so PUT updates preserve existing bridge state.
    public static func buildScenePayload(
        name: String,
        group: (id: String, isZone: Bool)? = nil,
        actions: [HueSceneLightAction]? = nil,
        isDynamic: Bool,
        speed: Double,
        paletteHex: [String]? = nil,
        structuredPalette: HueScenePalette? = nil
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "metadata": ["name": name],
            "auto_dynamic": isDynamic,
            "speed": max(0.0, min(1.0, speed))
        ]
        if let group {
            payload["group"] = ["rid": group.id, "rtype": group.isZone ? "zone" : "room"]
        }
        if let actions {
            let encodedActions: [[String: Any]] = actions.map { item in
                var action: [String: Any] = [
                    "on": ["on": item.isOn]
                ]
                if item.isOn {
                    if let bri = item.brightness {
                        action["dimming"] = ["brightness": Double(max(1, min(100, bri)))]
                    }
                    if !item.gradientStops.isEmpty {
                        let points: [[String: Any]] = item.gradientStops.prefix(5).map { hex in
                            let xy = ColorMath.xy(fromHex: hex)
                            return ["color": ["xy": ["x": xy.x, "y": xy.y]]]
                        }
                        action["gradient"] = ["points": points]
                    } else if let hex = item.hexColor {
                        let xy = ColorMath.xy(fromHex: hex)
                        action["color"] = ["xy": ["x": xy.x, "y": xy.y]]
                    } else if let k = item.kelvin {
                        action["color_temperature"] = ["mirek": ColorMath.mirek(fromKelvin: k)]
                    }
                }
                return [
                    "target": ["rid": item.lightId, "rtype": "light"],
                    "action": action
                ]
            }
            payload["actions"] = encodedActions
        }

        if isDynamic {
            if let sp = structuredPalette, !sp.isEmpty {
                let onBris = (actions ?? []).filter(\.isOn).compactMap(\.brightness)
                let fallbackBri = sp.dimming.first ?? (onBris.isEmpty ? 100.0 : Double(onBris.reduce(0, +)) / Double(onBris.count))
                let colorEntries: [[String: Any]] = sp.colors.prefix(9).map { entry in
                    let xy = entry.xy ?? ColorMath.xy(fromHex: entry.hex)
                    var dict: [String: Any] = ["color": ["xy": ["x": xy.x, "y": xy.y]]]
                    dict["dimming"] = ["brightness": entry.brightness ?? fallbackBri]
                    return dict
                }
                let ctEntries: [[String: Any]] = sp.colorTemperatures.prefix(1).map { entry in
                    var dict: [String: Any] = ["color_temperature": ["mirek": entry.mirek]]
                    dict["dimming"] = ["brightness": entry.brightness ?? fallbackBri]
                    return dict
                }
                let dimmingEntries: [[String: Any]] = (sp.dimming.isEmpty ? [fallbackBri] : sp.dimming).prefix(1).map {
                    ["brightness": $0]
                }
                payload["palette"] = [
                    "color": colorEntries,
                    "dimming": dimmingEntries,
                    "color_temperature": ctEntries
                ]
            } else if let rawPalette = paletteHex {
                let cleanPalette = rawPalette.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if !cleanPalette.isEmpty {
                    let onBris = (actions ?? []).filter(\.isOn).compactMap(\.brightness)
                    let avgBri = onBris.isEmpty ? 100.0 : Double(onBris.reduce(0, +)) / Double(onBris.count)
                    let colorEntries: [[String: Any]] = cleanPalette.prefix(9).map { hex in
                        let xy = ColorMath.xy(fromHex: hex)
                        return [
                            "color": ["xy": ["x": xy.x, "y": xy.y]],
                            "dimming": ["brightness": avgBri]
                        ]
                    }
                    payload["palette"] = [
                        "color": colorEntries,
                        "dimming": [["brightness": avgBri]],
                        "color_temperature": []
                    ]
                }
            }
        }

        return payload
    }

    /// Creates a real scene on the Hue Bridge from explicit per-light actions.
    public func createSceneOnBridge(
        bridgeIP: String,
        appKey: String,
        name: String,
        room: HueRoom,
        actions: [HueSceneLightAction],
        isDynamic: Bool,
        speed: Double,
        paletteHex: [String]? = nil,
        structuredPalette: HueScenePalette? = nil
    ) async throws -> String? {
        let payload = Self.buildScenePayload(
            name: name,
            group: (id: room.id, isZone: room.isZone),
            actions: actions,
            isDynamic: isDynamic,
            speed: speed,
            paletteHex: paletteHex,
            structuredPalette: structuredPalette
        )
        return try await postResource(bridgeIP: bridgeIP, appKey: appKey, endpoint: "scene", payload: payload)
    }

    /// Creates a real scene on the Hue Bridge from a room's current light states.
    public func createSceneOnBridge(
        bridgeIP: String,
        appKey: String,
        name: String,
        room: HueRoom,
        isDynamic: Bool,
        speed: Double
    ) async throws -> String? {
        let actions = room.lights.map { HueSceneLightAction(from: $0) }
        return try await createSceneOnBridge(
            bridgeIP: bridgeIP,
            appKey: appKey,
            name: name,
            room: room,
            actions: actions,
            isDynamic: isDynamic,
            speed: speed,
            paletteHex: isDynamic ? room.lights.compactMap(\.hexColor) : nil
        )
    }

    /// Updates an existing scene in place on the Hue Bridge via PUT /clip/v2/resource/scene/{id}.
    /// Pass `nil` for `actions`, `paletteHex`, and `structuredPalette` to leave those fields untouched on the bridge.
    public func updateSceneOnBridge(
        bridgeIP: String,
        appKey: String,
        sceneId: String,
        name: String,
        actions: [HueSceneLightAction]? = nil,
        isDynamic: Bool,
        speed: Double,
        paletteHex: [String]? = nil,
        structuredPalette: HueScenePalette? = nil
    ) async throws {
        let payload = Self.buildScenePayload(
            name: name,
            group: nil,
            actions: actions,
            isDynamic: isDynamic,
            speed: speed,
            paletteHex: paletteHex,
            structuredPalette: structuredPalette
        )
        try await putResource(bridgeIP: bridgeIP, appKey: appKey, endpoint: "scene", id: sceneId, payload: payload)
    }

    public func fetchRawResourceDicts(
        bridgeIP: String,
        appKey: String,
        endpoint: String
    ) async throws -> [[String: Any]] {
        guard let url = URL(string: "https://\(bridgeIP)/clip/v2/resource/\(endpoint)") else {
            throw HueClientError.invalidURL
        }
        var req = URLRequest(url: url)
        req.setValue(appKey, forHTTPHeaderField: "hue-application-key")
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if !(200...299).contains(status) {
            throw HueClientError.httpError(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]]
        else {
            throw HueClientError.decodingError("Invalid JSON envelope from /\(endpoint)")
        }
        return items
    }

    public func setBehaviorEnabled(
        bridgeIP: String,
        appKey: String,
        behaviorId: String,
        enabled: Bool
    ) async throws {
        try await putResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "behavior_instance",
            id: behaviorId,
            payload: ["enabled": enabled]
        )
    }

    public func updateBehaviorInstance(
        bridgeIP: String,
        appKey: String,
        behaviorId: String,
        name: String? = nil,
        enabled: Bool? = nil,
        configuration: [String: Any]? = nil
    ) async throws {
        var payload: [String: Any] = [:]
        if let name { payload["metadata"] = ["name": name] }
        if let enabled { payload["enabled"] = enabled }
        if let configuration { payload["configuration"] = configuration }
        try await putResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "behavior_instance",
            id: behaviorId,
            payload: payload
        )
    }

    public func createBehaviorInstance(
        bridgeIP: String,
        appKey: String,
        scriptId: String,
        name: String,
        enabled: Bool,
        configuration: [String: Any]
    ) async throws -> String? {
        let payload: [String: Any] = [
            "type": "behavior_instance",
            "script_id": scriptId,
            "enabled": enabled,
            "metadata": ["name": name],
            "configuration": configuration
        ]
        return try await postResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "behavior_instance",
            payload: payload
        )
    }

    public func deleteBehaviorInstance(
        bridgeIP: String,
        appKey: String,
        behaviorId: String
    ) async throws {
        try await deleteResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "behavior_instance",
            id: behaviorId
        )
    }

    public func renameDevice(
        bridgeIP: String,
        appKey: String,
        deviceId: String,
        name: String
    ) async throws {
        try await putResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "device",
            id: deviceId,
            payload: ["metadata": ["name": name]]
        )
    }

    public func identifyDevice(
        bridgeIP: String,
        appKey: String,
        deviceId: String
    ) async throws {
        try await putResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "device",
            id: deviceId,
            payload: ["identify": ["action": "identify"]]
        )
    }

    public func updateMotionSensor(
        bridgeIP: String,
        appKey: String,
        motionId: String,
        enabled: Bool? = nil,
        sensitivity: Int? = nil
    ) async throws {
        var payload: [String: Any] = [:]
        if let enabled { payload["enabled"] = enabled }
        if let sensitivity { payload["sensitivity"] = ["sensitivity": max(0, sensitivity)] }
        guard !payload.isEmpty else { return }
        try await putResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "motion",
            id: motionId,
            payload: payload
        )
    }

    public func updateLightLevelSensor(
        bridgeIP: String,
        appKey: String,
        lightLevelId: String,
        enabled: Bool
    ) async throws {
        try await putResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "light_level",
            id: lightLevelId,
            payload: ["enabled": enabled]
        )
    }

    public func updateTemperatureSensor(
        bridgeIP: String,
        appKey: String,
        temperatureId: String,
        enabled: Bool
    ) async throws {
        try await putResource(
            bridgeIP: bridgeIP,
            appKey: appKey,
            endpoint: "temperature",
            id: temperatureId,
            payload: ["enabled": enabled]
        )
    }

    /// Pure mapper for raw CLIP v2 `behavior_instance` JSON dictionaries (exposed for unit testing).
    public static func mapBehaviorInstance(
        _ raw: [String: Any],
        bridgeId: String,
        bridgeName: String,
        scriptsById: [String: HueBehaviorScript]
    ) -> BridgeBehaviorInstance? {
        guard let id = raw["id"] as? String else { return nil }
        let meta = raw["metadata"] as? [String: Any]
        let name = (meta?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Bridge Automation"
        let scriptId = raw["script_id"] as? String ?? ""
        let script = scriptsById[scriptId]
        let scriptName = script?.name ?? ""
        let scriptCategory = script?.category ?? ""
        let enabled = raw["enabled"] as? Bool ?? false
        let status = raw["status"] as? String ?? "unknown"
        let lastError = raw["last_error"] as? String ?? ""
        let configDict = raw["configuration"] as? [String: Any] ?? [:]
        let dependees = raw["dependees"] as? [[String: Any]]
        let configJSON = BridgeAutomationConfigCodec.prettyJSON(from: configDict)
        let kind = BridgeAutomationConfigCodec.classify(scriptId: scriptId, scriptName: scriptName, config: configDict)
        let sourceDeviceId = BridgeAutomationConfigCodec.extractSourceDeviceId(config: configDict, dependees: dependees)
        let targetRoomIds = BridgeAutomationConfigCodec.extractTargetRoomIds(config: configDict)

        return BridgeBehaviorInstance(
            id: id,
            bridgeId: bridgeId,
            bridgeName: bridgeName,
            name: name,
            scriptId: scriptId,
            scriptName: scriptName,
            scriptCategory: scriptCategory,
            isEnabled: enabled,
            status: status,
            lastError: lastError,
            configurationJSON: configJSON,
            sourceDeviceId: sourceDeviceId,
            targetRoomIds: targetRoomIds,
            kind: kind
        )
    }

    /// Pure mapper for any CLIP v2 `device` into `HueDevice`.
    public static func mapDevice(
        _ dev: CLIPv2Device,
        bridgeId: String,
        bridgeName: String,
        power: CLIPv2DevicePower?,
        temp: CLIPv2Temperature?,
        motion: CLIPv2Motion?,
        lightLevel: CLIPv2LightLevel?,
        light: CLIPv2Light?,
        zigbeeStatus: String?,
        roomId: String?,
        roomName: String?
    ) -> HueDevice {
        let services = dev.services ?? []
        let serviceTypes = Set(services.map(\.rtype))
        let buttonIds = services.filter { $0.rtype == "button" }.map(\.rid)
        let rotaryIds = services.filter { $0.rtype == "relative_rotary" }.map(\.rid)
        let productName = dev.product_data?.product_name ?? "Hue Device"
        let archetype = dev.metadata?.archetype ?? ""

        let category: HueDeviceCategory
        if serviceTypes.contains("bridge") {
            category = .bridge
        } else if motion != nil || serviceTypes.contains("motion") {
            category = .motionSensor
        } else if !buttonIds.isEmpty || !rotaryIds.isEmpty {
            category = .switchButton
        } else if light != nil || serviceTypes.contains("light") {
            if archetype == "plug" || productName.localizedCaseInsensitiveContains("plug") {
                category = .plug
            } else {
                category = .light
            }
        } else {
            category = .other
        }

        let isReachable = (zigbeeStatus == nil) ? true : (zigbeeStatus == "connected")

        return HueDevice(
            id: dev.id,
            bridgeId: bridgeId,
            bridgeName: bridgeName,
            name: dev.metadata?.name ?? productName,
            productName: productName,
            modelId: dev.product_data?.model_id ?? "",
            softwareVersion: dev.product_data?.software_version ?? "",
            archetype: archetype,
            category: category,
            isReachable: isReachable,
            zigbeeStatus: zigbeeStatus ?? "connected",
            roomId: roomId,
            roomName: roomName,
            powerResourceId: power?.id,
            batteryPercent: power?.power_state?.battery_level,
            batteryState: power?.power_state?.battery_state,
            lightResourceId: light?.id ?? services.first(where: { $0.rtype == "light" })?.rid,
            motionResourceId: motion?.id,
            motionEnabled: motion?.enabled,
            motionDetected: motion?.motion?.motion,
            motionSensitivity: motion?.sensitivity?.sensitivity,
            motionSensitivityMax: motion?.sensitivity?.sensitivity_max,
            lightLevelResourceId: lightLevel?.id,
            lightLevelEnabled: lightLevel?.enabled,
            lightLevel: lightLevel?.light?.light_level,
            temperatureResourceId: temp?.id,
            temperatureEnabled: temp?.enabled,
            temperatureC: temp?.temperature?.temperature,
            buttonResourceIds: buttonIds,
            rotaryResourceIds: rotaryIds
        )
    }

    /// Pure CLIP v2 mapper (zero fabricated values; exposed for unit testing).
    public static func mapLight(_ rl: CLIPv2Light, bridgeId: String, isReachable: Bool) -> HueLight {
        let bri: Int? = rl.dimming.map { max(1, min(100, Int(round($0.brightness)))) }
        let validKelvin: Int?
        if let ct = rl.color_temperature, let mirek = ct.mirek, (ct.mirek_valid ?? true) {
            validKelvin = ColorMath.kelvin(fromMirek: mirek)
        } else {
            validKelvin = nil
        }

        let hex: String?
        if let xy = rl.color?.xy {
            hex = ColorMath.hex(fromXY: CIEXY(x: xy.x, y: xy.y))
        } else if let k = validKelvin {
            hex = ColorMath.hex(fromKelvin: k)
        } else {
            hex = nil
        }

        let stops: [String] = rl.gradient?.points?.compactMap { pt in
            guard let xy = pt.color?.xy else { return nil }
            return ColorMath.hex(fromXY: CIEXY(x: xy.x, y: xy.y))
        } ?? []

        return HueLight(
            id: rl.id,
            bridgeId: bridgeId,
            name: rl.metadata?.name ?? rl.id,
            isOn: rl.on?.on ?? false,
            brightness: bri,
            kelvin: validKelvin,
            hexColor: hex,
            supportsColor: rl.color != nil,
            supportsKelvin: rl.color_temperature != nil,
            isGradient: rl.gradient != nil,
            gradientStops: stops,
            isReachable: isReachable
        )
    }

    /// Pure CLIP v2 scene mapper — strictly reflects bridge-reported palette, brightness, and kelvin.
    public static func mapScene(_ sc: CLIPv2Scene, bridgeId: String) -> HueScene {
        var palette: [String] = []
        var structuredColors: [HueScenePalette.ColorEntry] = []
        var structuredCTs: [HueScenePalette.ColorTemperatureEntry] = []
        let structuredDimming: [Double] = sc.palette?.dimming?.map(\.brightness) ?? []

        if let colorEntries = sc.palette?.color {
            for entry in colorEntries {
                if let xy = entry.color?.xy {
                    let cie = CIEXY(x: xy.x, y: xy.y)
                    let hex = ColorMath.hex(fromXY: cie)
                    palette.append(hex)
                    structuredColors.append(HueScenePalette.ColorEntry(hex: hex, brightness: entry.dimming?.brightness, xy: cie))
                }
            }
        }
        if let ctEntries = sc.palette?.color_temperature {
            for entry in ctEntries {
                if let ct = entry.color_temperature, let mirek = ct.mirek, (ct.mirek_valid ?? true) {
                    palette.append(ColorMath.hex(fromKelvin: ColorMath.kelvin(fromMirek: mirek)))
                    structuredCTs.append(HueScenePalette.ColorTemperatureEntry(mirek: mirek, brightness: entry.dimming?.brightness))
                }
            }
        }
        let structuredPalette: HueScenePalette? = (structuredColors.isEmpty && structuredCTs.isEmpty && structuredDimming.isEmpty)
            ? nil
            : HueScenePalette(colors: structuredColors, colorTemperatures: structuredCTs, dimming: structuredDimming)

        if palette.isEmpty, let actions = sc.actions {
            for act in actions {
                if let xy = act.action?.color?.xy {
                    palette.append(ColorMath.hex(fromXY: CIEXY(x: xy.x, y: xy.y)))
                } else if let ct = act.action?.color_temperature, let mirek = ct.mirek, (ct.mirek_valid ?? true) {
                    palette.append(ColorMath.hex(fromKelvin: ColorMath.kelvin(fromMirek: mirek)))
                }
            }
        }

        let sceneBrightness: Int? = {
            if let d = sc.palette?.dimming?.first?.brightness { return Int(round(d)) }
            if let d = sc.palette?.color?.compactMap({ $0.dimming?.brightness }).first { return Int(round(d)) }
            if let d = sc.palette?.color_temperature?.compactMap({ $0.dimming?.brightness }).first { return Int(round(d)) }
            let actionBris = sc.actions?.compactMap { $0.action?.dimming?.brightness } ?? []
            if !actionBris.isEmpty {
                return Int(round(actionBris.reduce(0, +) / Double(actionBris.count)))
            }
            return nil
        }()

        let sceneKelvin: Int? = {
            if let ct = sc.palette?.color_temperature?.compactMap(\.color_temperature).first(where: { $0.mirek != nil && ($0.mirek_valid ?? true) }),
               let m = ct.mirek {
                return ColorMath.kelvin(fromMirek: m)
            }
            if let ct = sc.actions?.compactMap({ $0.action?.color_temperature }).first(where: { $0.mirek != nil && ($0.mirek_valid ?? true) }),
               let m = ct.mirek {
                return ColorMath.kelvin(fromMirek: m)
            }
            return nil
        }()

        let mappedActions: [HueSceneLightAction] = (sc.actions ?? []).compactMap { act in
            guard let targetId = act.target?.rid else { return nil }
            let body = act.action
            let isOn = body?.on?.on ?? true
            let bri = body?.dimming.map { Int(round($0.brightness)) }
            let hex: String? = body?.color?.xy.map { ColorMath.hex(fromXY: CIEXY(x: $0.x, y: $0.y)) }
            let kelvin: Int? = {
                guard let ct = body?.color_temperature, let mirek = ct.mirek, (ct.mirek_valid ?? true) else {
                    return nil
                }
                return ColorMath.kelvin(fromMirek: mirek)
            }()
            let stops: [String] = body?.gradient?.points?.compactMap { pt in
                pt.color?.xy.map { ColorMath.hex(fromXY: CIEXY(x: $0.x, y: $0.y)) }
            } ?? []
            return HueSceneLightAction(
                lightId: targetId,
                isOn: isOn,
                brightness: bri,
                hexColor: hex,
                kelvin: kelvin,
                gradientStops: stops
            )
        }

        // Per Hue CLIP v2 spec, ALL scenes carry a default speed (e.g. 0.5).
        // Only scenes with auto_dynamic == true are actually dynamic scenes.
        let isDynamicScene = sc.auto_dynamic ?? false

        return HueScene(
            id: sc.id,
            bridgeId: bridgeId,
            roomId: sc.group?.rid,
            name: sc.metadata?.name ?? sc.id,
            isDynamic: isDynamicScene,
            dynamicSpeed: isDynamicScene ? sc.speed : nil,
            brightness: sceneBrightness,
            kelvin: sceneKelvin,
            paletteHex: palette,
            palette: structuredPalette,
            actions: mappedActions
        )
    }

    /// Fetches only `/clip/v2/resource/light` for fast post-scene light state sync.
    public func fetchLightsOnly(bridgeId: String, bridgeIP: String, appKey: String) async throws -> [HueLight] {
        let rawLights = try await fetchResources(bridgeIP: bridgeIP, appKey: appKey, endpoint: "light", as: CLIPv2Light.self)
        return rawLights.map { Self.mapLight($0, bridgeId: bridgeId, isReachable: true) }
    }

    /// Loads ALL real rooms, zones, lights, scenes, devices (lights/plugs/sensors/switches/bridge), accessories, scripts, and bridge automations (behavior_instance).
    public func loadBridgeSnapshot(bridge: HueBridgeConfig, appKey: String) async throws -> BridgeSnapshotResult {
        async let configTask = fetchUnauthConfig(ipAddress: bridge.ipAddress)
        async let lightsTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "light", as: CLIPv2Light.self)
        async let roomsTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "room", as: CLIPv2RoomOrZone.self)
        async let zonesTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "zone", as: CLIPv2RoomOrZone.self)
        async let scenesTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "scene", as: CLIPv2Scene.self)
        async let devicesTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "device", as: CLIPv2Device.self)
        async let powerTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "device_power", as: CLIPv2DevicePower.self)
        async let tempTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "temperature", as: CLIPv2Temperature.self)
        async let motionTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "motion", as: CLIPv2Motion.self)
        async let lightLevelTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "light_level", as: CLIPv2LightLevel.self)
        async let zigbeeTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "zigbee_connectivity", as: CLIPv2ZigbeeConnectivity.self)
        async let scriptsTask = fetchResources(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "behavior_script", as: CLIPv2BehaviorScript.self)
        async let behaviorTask = fetchRawResourceDicts(bridgeIP: bridge.ipAddress, appKey: appKey, endpoint: "behavior_instance")

        let rawConfig = await configTask
        let rawLights = try await lightsTask
        let rawRooms = try await roomsTask
        let rawZones: [CLIPv2RoomOrZone]? = try? await zonesTask
        let rawScenes: [CLIPv2Scene]? = try? await scenesTask
        let rawDevices: [CLIPv2Device]? = try? await devicesTask
        let rawPower: [CLIPv2DevicePower]? = try? await powerTask
        let rawTemp: [CLIPv2Temperature]? = try? await tempTask
        let rawMotion: [CLIPv2Motion]? = try? await motionTask
        let rawLightLevel: [CLIPv2LightLevel]? = try? await lightLevelTask
        let rawZigbee = (try? await zigbeeTask) ?? []
        let rawScripts: [CLIPv2BehaviorScript]? = try? await scriptsTask
        let rawBehaviors: [[String: Any]]? = try? await behaviorTask

        let bridgeDisplayName = rawConfig?.name ?? bridge.name

        let zigbeeStatusByDevice: [String: String] = Dictionary(uniqueKeysWithValues: rawZigbee.compactMap { z in
            guard let ownerId = z.owner?.rid, let st = z.status else { return nil }
            return (ownerId, st)
        })
        let reachabilityByDevice: [String: Bool] = zigbeeStatusByDevice.mapValues { $0 == "connected" }

        let mappedLightsById: [String: HueLight] = Dictionary(uniqueKeysWithValues: rawLights.map { rl in
            let reachable = rl.owner.flatMap { reachabilityByDevice[$0.rid] } ?? true
            return (rl.id, Self.mapLight(rl, bridgeId: bridge.id, isReachable: reachable))
        })
        let rawLightByOwner: [String: CLIPv2Light] = Dictionary(uniqueKeysWithValues: rawLights.compactMap { rl in
            rl.owner.map { ($0.rid, rl) }
        })

        let lightsByOwner: [String: [HueLight]] = Dictionary(grouping: rawLights) { $0.owner?.rid ?? "" }
            .mapValues { $0.compactMap { mappedLightsById[$0.id] } }

        // Map device -> room for room display on every device
        var roomInfoByDevice: [String: (id: String, name: String)] = [:]
        for grp in rawRooms {
            let rName = grp.metadata?.name ?? grp.id
            for ref in (grp.children ?? []) {
                if ref.rtype == "device" {
                    roomInfoByDevice[ref.rid] = (grp.id, rName)
                }
            }
        }

        let mapGroups: ([CLIPv2RoomOrZone]) -> [HueRoom] = { groups in
            groups.compactMap { grp in
                let memberLights: [HueLight] = (grp.children ?? []).flatMap { ref -> [HueLight] in
                    if ref.rtype == "light", let l = mappedLightsById[ref.rid] { return [l] }
                    if ref.rtype == "device" { return lightsByOwner[ref.rid] ?? [] }
                    return []
                }
                guard !memberLights.isEmpty else { return nil }
                let groupedLightId = grp.services?.first(where: { $0.rtype == "grouped_light" })?.rid
                let onLights = memberLights.filter(\.isOn)
                let onDimmable = onLights.compactMap(\.brightness)
                let allDimmable = memberLights.compactMap(\.brightness)
                let avgBri: Int? = if !onDimmable.isEmpty {
                    onDimmable.reduce(0, +) / onDimmable.count
                } else if !allDimmable.isEmpty {
                    allDimmable.reduce(0, +) / allDimmable.count
                } else {
                    nil
                }
                return HueRoom(
                    id: grp.id,
                    bridgeId: bridge.id,
                    bridgeName: bridgeDisplayName,
                    name: grp.metadata?.name ?? grp.id,
                    isZone: grp.type == "zone",
                    groupedLightId: groupedLightId,
                    isPinned: grp.type == "room",
                    isOn: !onLights.isEmpty,
                    brightness: avgBri,
                    activeSceneId: nil,
                    lights: memberLights.sorted { $0.name < $1.name }
                )
            }.sorted { $0.name < $1.name }
        }

        let rooms = mapGroups(rawRooms)
        let zones = rawZones.map(mapGroups)
        let scenes = rawScenes.map { list in
            list.map { Self.mapScene($0, bridgeId: bridge.id) }.sorted { $0.name < $1.name }
        }

        // Sensor & power lookup by device owner
        let powerByOwner = Dictionary(uniqueKeysWithValues: (rawPower ?? []).compactMap { p in
            p.owner.map { ($0.rid, p) }
        })
        let tempByOwner = Dictionary(uniqueKeysWithValues: (rawTemp ?? []).compactMap { t in
            t.owner.map { ($0.rid, t) }
        })
        let motionByOwner = Dictionary(uniqueKeysWithValues: (rawMotion ?? []).compactMap { m in
            m.owner.map { ($0.rid, m) }
        })
        let lightLevelByOwner = Dictionary(uniqueKeysWithValues: (rawLightLevel ?? []).compactMap { ll in
            ll.owner.map { ($0.rid, ll) }
        })

        // ALL devices on the bridge
        let devicesLoadedCompletely = rawDevices != nil && rawPower != nil && rawTemp != nil && rawMotion != nil
        let devices: [HueDevice]? = devicesLoadedCompletely ? rawDevices?.map { dev in
            let roomInfo = roomInfoByDevice[dev.id]
            return Self.mapDevice(
                dev,
                bridgeId: bridge.id,
                bridgeName: bridgeDisplayName,
                power: powerByOwner[dev.id],
                temp: tempByOwner[dev.id],
                motion: motionByOwner[dev.id],
                lightLevel: lightLevelByOwner[dev.id],
                light: rawLightByOwner[dev.id],
                zigbeeStatus: zigbeeStatusByDevice[dev.id],
                roomId: roomInfo?.id,
                roomName: roomInfo?.name
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } : nil

        // Real accessories (switches, motion sensors, buttons, battery-powered devices)
        let accessories: [AccessoryHealth]? = devicesLoadedCompletely ? rawDevices?.compactMap { dev in
            let pwr = powerByOwner[dev.id]
            let tmp = tempByOwner[dev.id]
            let mot = motionByOwner[dev.id]
            let hasButton = dev.services?.contains(where: { $0.rtype == "button" || $0.rtype == "relative_rotary" }) ?? false
            guard pwr != nil || tmp != nil || mot != nil || hasButton else { return nil }

            var acc = AccessoryHealth(
                id: dev.id,
                bridgeId: bridge.id,
                bridgeName: bridgeDisplayName,
                name: dev.metadata?.name ?? dev.product_data?.product_name ?? "Accessory",
                productName: dev.product_data?.product_name ?? "Hue Accessory",
                detail: "",
                batteryPercent: pwr?.power_state?.battery_level,
                isReachable: reachabilityByDevice[dev.id] ?? true,
                temperatureC: tmp?.temperature?.temperature,
                motionDetected: mot?.motion?.motion,
                motionResourceId: mot?.id,
                temperatureResourceId: tmp?.id,
                powerResourceId: pwr?.id
            )
            acc.rebuildDetail()
            return acc
        }.sorted { $0.name < $1.name } : nil

        // Bridge behavior scripts
        let behaviorScripts: [HueBehaviorScript]? = rawScripts.map { list in
            list.map { s in
                HueBehaviorScript(
                    id: s.id,
                    bridgeId: bridge.id,
                    name: s.metadata?.name ?? s.id,
                    category: s.metadata?.category ?? "automation",
                    description: s.description ?? "",
                    version: s.version ?? ""
                )
            }.sorted { $0.name < $1.name }
        }
        let scriptsById = Dictionary(uniqueKeysWithValues: (behaviorScripts ?? []).map { ($0.id, $0) })

        // Real bridge-side automations (CLIP v2 behavior_instance with full configuration)
        let behaviors: [BridgeBehaviorInstance]? = rawBehaviors.map { list in
            list.compactMap { raw in
                Self.mapBehaviorInstance(raw, bridgeId: bridge.id, bridgeName: bridgeDisplayName, scriptsById: scriptsById)
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        return BridgeSnapshotResult(
            rooms: rooms,
            zones: zones,
            scenes: scenes,
            devices: devices,
            accessories: accessories,
            behaviorScripts: behaviorScripts,
            behaviors: behaviors,
            config: rawConfig
        )
    }

    /// Streams live CLIP v2 Server-Sent Events (SSE) from `/eventstream/clip/v2` using the long-lived SSE session.
    /// Emits `.connected` only AFTER the bridge returns HTTP 2xx on the SSE handshake.
    public func streamEvents(bridgeIP: String, appKey: String) -> AsyncStream<SSEStreamMessage> {
        AsyncStream { continuation in
            let task = Task {
                guard let url = URL(string: "https://\(bridgeIP)/eventstream/clip/v2") else {
                    continuation.finish()
                    return
                }
                var req = URLRequest(url: url)
                req.setValue(appKey, forHTTPHeaderField: "hue-application-key")
                req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                req.timeoutInterval = 86_400

                do {
                    let (bytes, response) = try await sseSession.bytes(for: req)
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        continuation.finish()
                        return
                    }
                    continuation.yield(.connected)
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if line.hasPrefix("data:") {
                            let events = Self.parseSSEDataLine(line)
                            if !events.isEmpty {
                                continuation.yield(.events(events))
                            }
                        }
                    }
                } catch {
                    // Caller handles reconnect with backoff + reconciliation
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Resilient per-item SSE parser: handles mixed resource types in a single Hue SSE batch
    /// (e.g., `zigbee_connectivity` with string `status` alongside `scene` with object `status`,
    /// or `motion_report` / `temperature_report` nested wrappers) without ever dropping the batch.
    public static func parseSSEDataLine(_ line: String) -> [CLIPv2SSEEvent] {
        let trimmed: String
        if line.hasPrefix("data: ") {
            trimmed = String(line.dropFirst(6))
        } else if line.hasPrefix("data:") {
            trimmed = String(line.dropFirst(5))
        } else {
            trimmed = line
        }
        guard let data = trimmed.data(using: .utf8),
              let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }

        return rawArray.map { evtObj in
            let rawItems = evtObj["data"] as? [[String: Any]] ?? []
            let items: [CLIPv2SSEEvent.Item] = rawItems.compactMap { dict in
                guard let id = dict["id"] as? String,
                      let type = dict["type"] as? String
                else { return nil }

                let onState: CLIPv2Light.OnState? = (dict["on"] as? [String: Any]).flatMap { o in
                    (o["on"] as? Bool).map { CLIPv2Light.OnState(on: $0) }
                }

                let dimming: CLIPv2Light.Dimming? = (dict["dimming"] as? [String: Any]).flatMap { d in
                    (d["brightness"] as? NSNumber).map { CLIPv2Light.Dimming(brightness: $0.doubleValue) }
                }

                let colorInfo: CLIPv2Light.ColorInfo? = (dict["color"] as? [String: Any]).flatMap { c in
                    guard let xy = c["xy"] as? [String: Any],
                          let x = (xy["x"] as? NSNumber)?.doubleValue,
                          let y = (xy["y"] as? NSNumber)?.doubleValue
                    else { return nil }
                    return CLIPv2Light.ColorInfo(xy: CLIPv2Light.ColorInfo.XY(x: x, y: y))
                }

                let colorTemp: CLIPv2Light.ColorTemp? = (dict["color_temperature"] as? [String: Any]).map { ct in
                    let mirek = (ct["mirek"] as? NSNumber)?.intValue
                    let valid = ct["mirek_valid"] as? Bool
                    return CLIPv2Light.ColorTemp(mirek: mirek, mirek_valid: valid)
                }

                let gradient: CLIPv2Light.Gradient? = (dict["gradient"] as? [String: Any]).flatMap { g in
                    guard let pts = g["points"] as? [[String: Any]] else { return nil }
                    let mapped: [CLIPv2Light.Gradient.Point] = pts.map { pt in
                        let col = (pt["color"] as? [String: Any]).flatMap { c -> CLIPv2Light.ColorInfo? in
                            guard let xy = c["xy"] as? [String: Any],
                                  let x = (xy["x"] as? NSNumber)?.doubleValue,
                                  let y = (xy["y"] as? NSNumber)?.doubleValue
                            else { return nil }
                            return CLIPv2Light.ColorInfo(xy: CLIPv2Light.ColorInfo.XY(x: x, y: y))
                        }
                        return CLIPv2Light.Gradient.Point(color: col)
                    }
                    return CLIPv2Light.Gradient(points: mapped, points_capable: (g["points_capable"] as? NSNumber)?.intValue)
                }

                // Support both `motion.motion` and CLIP v2.2 `motion.motion_report.motion`
                let motion: CLIPv2Motion.MotionReport? = (dict["motion"] as? [String: Any]).flatMap { m in
                    if let val = m["motion"] as? Bool { return CLIPv2Motion.MotionReport(motion: val) }
                    if let rep = m["motion_report"] as? [String: Any], let val = rep["motion"] as? Bool {
                        return CLIPv2Motion.MotionReport(motion: val)
                    }
                    return nil
                }

                // Support both `light.light_level` and CLIP v2.2 `light.light_level_report.light_level`
                let lightLevel: Int? = (dict["light"] as? [String: Any]).flatMap { l in
                    if let val = (l["light_level"] as? NSNumber)?.intValue { return val }
                    if let rep = l["light_level_report"] as? [String: Any],
                       let val = (rep["light_level"] as? NSNumber)?.intValue {
                        return val
                    }
                    return nil
                }

                // Support both `temperature.temperature` and CLIP v2.2 `temperature.temperature_report.temperature`
                let temp: CLIPv2Temperature.TempReport? = (dict["temperature"] as? [String: Any]).flatMap { t in
                    if let val = (t["temperature"] as? NSNumber)?.doubleValue {
                        return CLIPv2Temperature.TempReport(temperature: val)
                    }
                    if let rep = t["temperature_report"] as? [String: Any],
                       let val = (rep["temperature"] as? NSNumber)?.doubleValue {
                        return CLIPv2Temperature.TempReport(temperature: val)
                    }
                    return nil
                }

                let powerState: CLIPv2DevicePower.PowerState? = (dict["power_state"] as? [String: Any]).map { p in
                    CLIPv2DevicePower.PowerState(
                        battery_level: (p["battery_level"] as? NSNumber)?.intValue,
                        battery_state: p["battery_state"] as? String
                    )
                }

                // `status` is an object `{"active": "..."}` on scenes, but a String on zigbee_connectivity & behavior_instance — handle safely!
                let sceneStatus: CLIPv2SSEEvent.SceneStatus? = (dict["status"] as? [String: Any]).map { st in
                    CLIPv2SSEEvent.SceneStatus(active: st["active"] as? String)
                }
                let behaviorStatus: String? = (type == "behavior_instance") ? (dict["status"] as? String) : nil
                let metadataName: String? = (dict["metadata"] as? [String: Any])?["name"] as? String
                let lastError: String? = (type == "behavior_instance") ? (dict["last_error"] as? String) : nil
                let configurationJSON: String? = (type == "behavior_instance")
                    ? (dict["configuration"] as? [String: Any]).map { BridgeAutomationConfigCodec.prettyJSON(from: $0) }
                    : nil

                return CLIPv2SSEEvent.Item(
                    id: id,
                    type: type,
                    enabled: dict["enabled"] as? Bool,
                    metadataName: metadataName,
                    behaviorStatus: behaviorStatus,
                    lastError: lastError,
                    configurationJSON: configurationJSON,
                    on: onState,
                    dimming: dimming,
                    color: colorInfo,
                    color_temperature: colorTemp,
                    gradient: gradient,
                    motion: motion,
                    lightLevel: lightLevel,
                    temperature: temp,
                    power_state: powerState,
                    status: sceneStatus
                )
            }

            return CLIPv2SSEEvent(
                id: evtObj["id"] as? String,
                type: evtObj["type"] as? String,
                creationtime: evtObj["creationtime"] as? String,
                data: items
            )
        }
    }
}
