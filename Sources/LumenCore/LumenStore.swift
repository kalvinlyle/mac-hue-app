import Combine
import Foundation
import Network

@MainActor
public final class LumenStore: ObservableObject {
    @Published public var bridges: [HueBridgeConfig] = []
    @Published public var discoveredBridges: [DiscoveredBridge] = []
    @Published public var isDiscovering: Bool = false
    @Published public var isPairing: Bool = false
    @Published public var pairingCountdown: Int = 0
    @Published public var pairingMessage: String? = nil

    @Published public var rooms: [HueRoom] = []
    @Published public var scenes: [HueScene] = []
    @Published public var devices: [HueDevice] = []
    @Published public var behaviorScripts: [HueBehaviorScript] = []
    @Published public var bridgeBehaviors: [BridgeBehaviorInstance] = []
    @Published public var macAutomations: [AutomationRule] = []
    @Published public var accessories: [AccessoryHealth] = []
    @Published public var events: [ActivityEvent] = []

    @Published public var selectedRoomId: String = ""
    @Published public var selectedDeviceId: String = ""
    @Published public var dimmingMode: DimmingMode = .proportional
    @Published public var dynamicSpeed: Double = 0.55

    @Published public var circadianEnabled: Bool = false
    @Published public var circadianRespectManualOverrides: Bool = true
    @Published public var circadianPreviewHour: Double = 19.5
    @Published public var manuallyOverriddenRoomIds: Set<String> = []

    @Published public var isCameraOnAir: Bool = false
    @Published public var isMacSleeping: Bool = false
    @Published public var lastBackupDate: Date? = nil
    @Published public var lastBackupPath: String? = nil
    @Published public var lastSyncDate: Date? = nil
    @Published public var statusToast: String? = nil

    public private(set) var preOnAirSnapshots: [String: RoomStateSnapshot] = [:]

    private let client: HueCLIPv2Client
    private var sseTasks: [String: Task<Void, Never>] = [:]
    private var sseConnectedBridgeIds: Set<String> = []
    private var pairingTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var pendingLightPushes: [String: Task<Void, Never>] = [:]
    private var pendingStructuralRefresh: Task<Void, Never>?
    private var reconciliationTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var isRefreshing: Bool = false
    private var pendingRefreshRequested: Bool = false

    public init(client: HueCLIPv2Client = HueCLIPv2Client(), autoConnect: Bool = true) {
        self.client = client
        // Persisted bridges start as .reconnecting until the live SSE HTTP 2xx handshake succeeds
        self.bridges = LocalBridgePersistence.loadBridges().map { b in
            var copy = b
            copy.status = .reconnecting
            return copy
        }
        self.macAutomations = LocalBridgePersistence.loadMacAutomations()

        if autoConnect {
            startNetworkMonitor()
            startReconciliationLoop()
            if !bridges.isEmpty {
                Task { await self.refreshRealBridges() }
            } else {
                Task { await self.scanForBridges() }
            }
        }
    }

    public var hasPairedBridge: Bool {
        !bridges.isEmpty
    }

    public var activeRoomCount: Int {
        rooms.filter(\.isOn).count
    }

    public var selectedRoom: HueRoom? {
        rooms.first(where: { $0.id == selectedRoomId }) ?? rooms.first
    }

    public var selectedDevice: HueDevice? {
        devices.first(where: { $0.id == selectedDeviceId }) ?? devices.first
    }

    public func scenes(forRoom room: HueRoom) -> [HueScene] {
        scenes.filter { $0.bridgeId == room.bridgeId && $0.roomId == room.id }
    }

    public func behaviors(forDevice device: HueDevice) -> [BridgeBehaviorInstance] {
        bridgeBehaviors.filter { b in
            guard b.bridgeId == device.bridgeId else { return false }
            if b.sourceDeviceId == device.id { return true }
            if let motId = device.motionResourceId, b.configurationJSON.contains(motId) { return true }
            if device.buttonResourceIds.contains(where: { b.configurationJSON.contains($0) }) { return true }
            return false
        }
    }

    public func lightAndRoom(forDevice device: HueDevice) -> (room: HueRoom, light: HueLight)? {
        guard let lid = device.lightResourceId else { return nil }
        for room in rooms where room.bridgeId == device.bridgeId {
            if let light = room.lights.first(where: { $0.id == lid }) {
                return (room, light)
            }
        }
        return nil
    }

    public func showToast(_ message: String) {
        statusToast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if !Task.isCancelled { statusToast = nil }
        }
    }

    public func logEvent(source: EventSource, summary: String, transport: String = "SSE") {
        events.insert(ActivityEvent(source: source, summary: summary, transport: transport), at: 0)
        if events.count > 150 { events.removeLast(events.count - 150) }
    }

    // MARK: - Automatic Connectivity & Drift Prevention

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                guard let self, self.hasPairedBridge else { return }
                await self.refreshRealBridges(silent: true)
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.lumen.netmonitor", qos: .utility))
        self.pathMonitor = monitor
    }

    private func startReconciliationLoop() {
        reconciliationTask?.cancel()
        reconciliationTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { break }
                guard let self, self.hasPairedBridge else { continue }
                // Quietly reconcile if any bridge lost SSE or rooms are empty
                let needsSync = self.rooms.isEmpty || self.bridges.contains { !self.sseConnectedBridgeIds.contains($0.id) }
                if needsSync {
                    await self.refreshRealBridges(silent: true)
                }
            }
        }
    }

    /// Lightweight check triggered when opening the menu bar panel — avoids stale UI without redundant calls.
    public func refreshIfStale() {
        guard hasPairedBridge, !isRefreshing else { return }
        let allLive = !bridges.isEmpty && bridges.allSatisfy { sseConnectedBridgeIds.contains($0.id) }
        let age = lastSyncDate.map { Date().timeIntervalSince($0) } ?? .infinity
        if rooms.isEmpty || !allLive || age > 45 {
            Task { await refreshRealBridges(silent: true) }
        }
    }

    // MARK: - Real Bridge Discovery & Link-Button Pairing

    public func scanForBridges() async {
        isDiscovering = true
        pairingMessage = nil
        let found = await client.discoverBridges(timeoutSeconds: 2.2)
        discoveredBridges = found
        isDiscovering = false
        if found.isEmpty {
            pairingMessage = "No Hue Bridges discovered automatically. Check Local Network permission or enter your bridge IP manually."
        }
    }

    /// Starts a 30-second link-button pairing poll against the real bridge over HTTPS.
    public func startPairing(ipAddress: String, preferredName: String = "") {
        let trimmedIP = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else {
            pairingMessage = "Enter a valid local IP address."
            return
        }

        pairingTask?.cancel()
        isPairing = true
        pairingCountdown = 30
        pairingMessage = "Press the physical link button on your Hue Bridge (\(trimmedIP))…"

        pairingTask = Task { [weak self] in
            guard let self else { return }
            for remaining in stride(from: 30, through: 1, by: -1) {
                if Task.isCancelled { break }
                self.pairingCountdown = remaining
                do {
                    let appKey = try await self.client.pairBridge(ipAddress: trimmedIP)
                    let cfg = await self.client.fetchUnauthConfig(ipAddress: trimmedIP)
                    let bridgeId = cfg?.bridgeid?.uppercased() ?? "bridge-\(trimmedIP.replacingOccurrences(of: ".", with: "-"))"
                    let name = cfg?.name ?? (preferredName.isEmpty ? "Hue Bridge (\(trimmedIP))" : preferredName)

                    KeychainStore.saveApplicationKey(appKey, forBridgeId: bridgeId)
                    let bridge = HueBridgeConfig(
                        id: bridgeId,
                        name: name,
                        ipAddress: trimmedIP,
                        model: BridgeModel.from(modelId: cfg?.modelid),
                        modelId: cfg?.modelid ?? "",
                        softwareVersion: cfg?.swversion ?? "",
                        status: .reconnecting
                    )
                    if let idx = self.bridges.firstIndex(where: { $0.id == bridgeId || $0.ipAddress == trimmedIP }) {
                        self.bridges[idx] = bridge
                    } else {
                        self.bridges.append(bridge)
                    }
                    LocalBridgePersistence.saveBridges(self.bridges)

                    self.isPairing = false
                    self.pairingCountdown = 0
                    self.pairingMessage = nil
                    self.logEvent(source: .system, summary: "Paired \(bridge.name) (\(trimmedIP)) over HTTPS", transport: "HTTPS")
                    self.showToast("Paired \(bridge.name)")
                    await self.refreshRealBridges()
                    return
                } catch HueClientError.linkButtonNotPressed {
                    self.pairingMessage = "Waiting for physical link button on \(trimmedIP)… (\(remaining)s left)"
                } catch {
                    self.isPairing = false
                    self.pairingCountdown = 0
                    self.pairingMessage = error.localizedDescription
                    return
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }

            if !Task.isCancelled {
                self.isPairing = false
                self.pairingCountdown = 0
                self.pairingMessage = "Pairing timed out after 30 seconds. Press the bridge button and try again."
            }
        }
    }

    public func cancelPairing() {
        pairingTask?.cancel()
        isPairing = false
        pairingCountdown = 0
        pairingMessage = nil
    }

    public func forgetBridge(_ bridgeId: String) {
        sseTasks[bridgeId]?.cancel()
        sseTasks.removeValue(forKey: bridgeId)
        sseConnectedBridgeIds.remove(bridgeId)
        KeychainStore.deleteApplicationKey(forBridgeId: bridgeId)
        bridges.removeAll { $0.id == bridgeId }
        LocalBridgePersistence.saveBridges(bridges)
        rooms.removeAll { $0.bridgeId == bridgeId }
        scenes.removeAll { $0.bridgeId == bridgeId }
        devices.removeAll { $0.bridgeId == bridgeId }
        accessories.removeAll { $0.bridgeId == bridgeId }
        behaviorScripts.removeAll { $0.bridgeId == bridgeId }
        bridgeBehaviors.removeAll { $0.bridgeId == bridgeId }
        if !rooms.contains(where: { $0.id == selectedRoomId }) {
            selectedRoomId = rooms.first?.id ?? ""
        }
        if !devices.contains(where: { $0.id == selectedDeviceId }) {
            selectedDeviceId = devices.first?.id ?? ""
        }
        logEvent(source: .system, summary: "Removed paired bridge", transport: "Local")
    }

    /// Refreshes all paired bridges non-destructively: a transient failure on one bridge
    /// NEVER wipes existing live rooms/scenes, and automatically attempts IP recovery via Bonjour.
    public func refreshRealBridges(silent: Bool = false) async {
        if isRefreshing {
            pendingRefreshRequested = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }

        repeat {
            pendingRefreshRequested = false
            await performRefreshPass(silent: silent)
        } while pendingRefreshRequested
    }

    private func performRefreshPass(silent: Bool) async {
        var anySuccess = false

        for idx in bridges.indices {
            var bridge = bridges[idx]
            guard let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) else {
                bridges[idx].status = .pairing
                if !silent {
                    logEvent(source: .system, summary: "\(bridge.name) needs pairing (bridge key unavailable)", transport: "Local")
                }
                continue
            }

            let start = Date()
            do {
                let snap = try await client.loadBridgeSnapshot(bridge: bridge, appKey: key)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                bridge.status = sseConnectedBridgeIds.contains(bridge.id) ? .connected : .reconnecting
                bridge.latencyMs = ms
                bridge.lastSeen = Date()
                if let name = snap.config?.name, !name.isEmpty { bridge.name = name }
                if let mid = snap.config?.modelid {
                    bridge.modelId = mid
                    bridge.model = BridgeModel.from(modelId: mid)
                }
                if let sw = snap.config?.swversion { bridge.softwareVersion = sw }
                bridges[idx] = bridge

                mergeBridgeSnapshot(snap, forBridgeId: bridge.id)
                anySuccess = true

                // Start SSE if not already running for this bridge
                if sseTasks[bridge.id] == nil {
                    startSSE(for: bridge, appKey: key)
                }
            } catch {
                // Attempt automatic IP recovery via Bonjour before marking offline
                if let recoveredIP = await attemptIPRecovery(forBridgeId: bridge.id, currentIP: bridge.ipAddress) {
                    bridges[idx].ipAddress = recoveredIP
                    bridges[idx].status = .reconnecting
                    LocalBridgePersistence.saveBridges(bridges)
                    logEvent(source: .system, summary: "\(bridge.name) IP updated to \(recoveredIP) via Bonjour", transport: "Bonjour")
                    if let snap = try? await client.loadBridgeSnapshot(bridge: bridges[idx], appKey: key) {
                        bridges[idx].lastSeen = Date()
                        mergeBridgeSnapshot(snap, forBridgeId: bridges[idx].id)
                        anySuccess = true
                        startSSE(for: bridges[idx], appKey: key)
                        continue
                    }
                }
                bridges[idx].status = .reconnecting
                if !silent {
                    logEvent(source: .system, summary: "\(bridge.name) unreachable: \(error.localizedDescription)", transport: "HTTPS")
                }
            }
        }

        if anySuccess {
            lastSyncDate = Date()
            LocalBridgePersistence.saveBridges(bridges)
            if !silent {
                logEvent(source: .bridge, summary: "Synced \(rooms.count) rooms/zones, \(scenes.count) scenes, \(accessories.count) accessories", transport: "HTTPS")
            }
        }
    }

    private func attemptIPRecovery(forBridgeId bridgeId: String, currentIP: String) async -> String? {
        let found = await client.discoverBridges(timeoutSeconds: 1.8)
        if let match = found.first(where: { $0.id.caseInsensitiveCompare(bridgeId) == .orderedSame }),
           match.ipAddress != currentIP {
            return match.ipAddress
        }
        return nil
    }

    /// Merges a bridge's snapshot cleanly without disturbing other bridges or erasing
    /// previously loaded zones, scenes, accessories, or behaviors if a secondary endpoint transiently failed.
    public func mergeBridgeSnapshot(_ snap: BridgeSnapshotResult, forBridgeId bridgeId: String) {
        let previousSceneByRoom = Dictionary(uniqueKeysWithValues: rooms.compactMap { r in
            r.activeSceneId.map { (r.id, $0) }
        })

        // Keep other bridges' rooms/zones; for this bridge, keep previous zones if snap.zones == nil
        var mergedRooms = rooms.filter { room in
            if room.bridgeId != bridgeId { return true }
            return snap.zones == nil && room.isZone
        }
        let incomingGroups = snap.rooms + (snap.zones ?? [])
        let updatedBridgeGroups = incomingGroups.map { r -> HueRoom in
            var copy = r
            copy.activeSceneId = previousSceneByRoom[r.id]
            return copy
        }
        mergedRooms.append(contentsOf: updatedBridgeGroups)
        rooms = mergedRooms.sorted { $0.name < $1.name }

        if let incomingScenes = snap.scenes {
            var mergedScenes = scenes.filter { $0.bridgeId != bridgeId }
            mergedScenes.append(contentsOf: incomingScenes)
            scenes = mergedScenes.sorted { $0.name < $1.name }
        }

        if let incomingDevices = snap.devices {
            var mergedDev = devices.filter { $0.bridgeId != bridgeId }
            mergedDev.append(contentsOf: incomingDevices)
            devices = mergedDev.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        if let incomingAcc = snap.accessories {
            var mergedAcc = accessories.filter { $0.bridgeId != bridgeId }
            mergedAcc.append(contentsOf: incomingAcc)
            accessories = mergedAcc.sorted { $0.name < $1.name }
        }

        if let incomingScripts = snap.behaviorScripts {
            var mergedScripts = behaviorScripts.filter { $0.bridgeId != bridgeId }
            mergedScripts.append(contentsOf: incomingScripts)
            behaviorScripts = mergedScripts.sorted { $0.name < $1.name }
        }

        if let incomingBeh = snap.behaviors {
            var mergedBeh = bridgeBehaviors.filter { $0.bridgeId != bridgeId }
            mergedBeh.append(contentsOf: incomingBeh)
            bridgeBehaviors = mergedBeh.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        if !rooms.contains(where: { $0.id == selectedRoomId }) {
            selectedRoomId = rooms.first?.id ?? ""
        }
        if !devices.contains(where: { $0.id == selectedDeviceId }) {
            selectedDeviceId = devices.first?.id ?? ""
        }
    }

    public func startSSE(for bridge: HueBridgeConfig, appKey: String) {
        sseTasks[bridge.id]?.cancel()
        sseTasks[bridge.id] = Task { [weak self] in
            guard let self else { return }
            var backoffSeconds: UInt64 = 2
            var didConnectBefore = false

            while !Task.isCancelled {
                guard let liveBridge = self.bridges.first(where: { $0.id == bridge.id }) else { break }

                var connectedThisAttempt = false
                for await message in self.client.streamEvents(bridgeIP: liveBridge.ipAddress, appKey: appKey) {
                    if Task.isCancelled { break }
                    switch message {
                    case .connected:
                        let shouldReconcile = didConnectBefore
                        connectedThisAttempt = true
                        didConnectBefore = true
                        backoffSeconds = 2
                        self.sseConnectedBridgeIds.insert(liveBridge.id)
                        if let bIdx = self.bridges.firstIndex(where: { $0.id == liveBridge.id }) {
                            self.bridges[bIdx].status = .connected
                            self.bridges[bIdx].lastSeen = Date()
                        }
                        // Reconcile snapshot on every reconnect (even if the prior connection dropped before any event arrived)
                        if shouldReconcile {
                            await self.refreshRealBridges(silent: true)
                        }
                    case let .events(batch):
                        self.applySSEEvents(batch, bridgeId: liveBridge.id, bridgeName: liveBridge.name)
                    }
                }

                if Task.isCancelled { break }
                self.sseConnectedBridgeIds.remove(liveBridge.id)
                if let bIdx = self.bridges.firstIndex(where: { $0.id == liveBridge.id }) {
                    self.bridges[bIdx].status = .reconnecting
                }

                try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                if !connectedThisAttempt {
                    backoffSeconds = min(15, backoffSeconds * 2)
                }
            }
        }
    }

    public func stopAllSSE() {
        sseTasks.values.forEach { $0.cancel() }
        sseTasks.removeAll()
        sseConnectedBridgeIds.removeAll()
    }

    /// Applies live CLIP v2 SSE updates (`light`, `grouped_light`, `scene`, `motion`, `add`/`delete`) directly to live state.
    public func applySSEEvents(_ batch: [CLIPv2SSEEvent], bridgeId: String, bridgeName: String) {
        var needsStructuralRefresh = false

        for event in batch {
            if event.type == "add" || event.type == "delete" {
                needsStructuralRefresh = true
            }

            for item in (event.data ?? []) {
                switch item.type {
                case "light":
                    for rIdx in rooms.indices where rooms[rIdx].bridgeId == bridgeId {
                        if let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == item.id }) {
                            var light = rooms[rIdx].lights[lIdx]
                            if let on = item.on?.on { light.isOn = on }
                            if let bri = item.dimming?.brightness {
                                light.brightness = max(1, min(100, Int(round(bri))))
                            }
                            if let xy = item.color?.xy {
                                light.hexColor = ColorMath.hex(fromXY: CIEXY(x: xy.x, y: xy.y))
                            }
                            if let ct = item.color_temperature {
                                if let mirek = ct.mirek, (ct.mirek_valid ?? true) {
                                    let k = ColorMath.kelvin(fromMirek: mirek)
                                    light.kelvin = k
                                    if item.color?.xy == nil {
                                        light.hexColor = ColorMath.hex(fromKelvin: k)
                                    }
                                } else if ct.mirek_valid == false {
                                    light.kelvin = nil
                                }
                            }
                            if let pts = item.gradient?.points {
                                let stops = pts.compactMap { pt -> String? in
                                    guard let xy = pt.color?.xy else { return nil }
                                    return ColorMath.hex(fromXY: CIEXY(x: xy.x, y: xy.y))
                                }
                                if !stops.isEmpty { light.gradientStops = stops }
                            }

                            rooms[rIdx].lights[lIdx] = light
                            recomputeRoomSummary(at: rIdx)

                            let stateStr: String = if !light.isOn {
                                "Off"
                            } else if let b = light.brightness {
                                "\(b)%"
                            } else {
                                "On"
                            }
                            logEvent(source: .bridge, summary: "\(bridgeName): \(light.name) → \(stateStr)", transport: "SSE")
                        }
                    }

                case "grouped_light":
                    for rIdx in rooms.indices where rooms[rIdx].bridgeId == bridgeId && rooms[rIdx].groupedLightId == item.id {
                        if let on = item.on?.on {
                            rooms[rIdx].isOn = on
                            if !on {
                                for lIdx in rooms[rIdx].lights.indices {
                                    rooms[rIdx].lights[lIdx].isOn = false
                                }
                            }
                        }
                        if let bri = item.dimming?.brightness {
                            rooms[rIdx].brightness = max(1, min(100, Int(round(bri))))
                        }
                    }

                case "scene":
                    if let active = item.status?.active,
                       let scene = scenes.first(where: { $0.id == item.id && $0.bridgeId == bridgeId }),
                       let roomId = scene.roomId,
                       let rIdx = rooms.firstIndex(where: { $0.id == roomId }) {
                        if active == "static" || active == "dynamic_palette" {
                            rooms[rIdx].activeSceneId = scene.id
                            logEvent(source: .bridge, summary: "\(bridgeName): \(rooms[rIdx].name) → scene \"\(scene.name)\"", transport: "SSE")
                        } else if rooms[rIdx].activeSceneId == scene.id && active == "inactive" {
                            rooms[rIdx].activeSceneId = nil
                        }
                    }

                case "motion":
                    if let dIdx = devices.firstIndex(where: { $0.bridgeId == bridgeId && $0.motionResourceId == item.id }) {
                        if let enabled = item.enabled { devices[dIdx].motionEnabled = enabled }
                        if let detected = item.motion?.motion { devices[dIdx].motionDetected = detected }
                    }
                    if let detected = item.motion?.motion {
                        var sensorName = "Motion sensor"
                        if let aIdx = accessories.firstIndex(where: { $0.bridgeId == bridgeId && $0.motionResourceId == item.id }) {
                            accessories[aIdx].motionDetected = detected
                            accessories[aIdx].rebuildDetail()
                            sensorName = accessories[aIdx].name
                        } else if let dev = devices.first(where: { $0.bridgeId == bridgeId && $0.motionResourceId == item.id }) {
                            sensorName = dev.name
                        }
                        logEvent(source: .sensor, summary: "\(bridgeName): \(sensorName) \(detected ? "detected movement" : "cleared")", transport: "SSE")
                    }

                case "light_level":
                    if let dIdx = devices.firstIndex(where: { $0.bridgeId == bridgeId && $0.lightLevelResourceId == item.id }) {
                        if let enabled = item.enabled { devices[dIdx].lightLevelEnabled = enabled }
                        if let ll = item.lightLevel { devices[dIdx].lightLevel = ll }
                    }

                case "temperature":
                    if let dIdx = devices.firstIndex(where: { $0.bridgeId == bridgeId && $0.temperatureResourceId == item.id }) {
                        if let enabled = item.enabled { devices[dIdx].temperatureEnabled = enabled }
                        if let tempC = item.temperature?.temperature { devices[dIdx].temperatureC = tempC }
                    }
                    if let tempC = item.temperature?.temperature,
                       let aIdx = accessories.firstIndex(where: { $0.bridgeId == bridgeId && $0.temperatureResourceId == item.id }) {
                        accessories[aIdx].temperatureC = tempC
                        accessories[aIdx].rebuildDetail()
                    }

                case "device_power":
                    if let level = item.power_state?.battery_level {
                        let clamped = max(0, min(100, level))
                        if let dIdx = devices.firstIndex(where: { $0.bridgeId == bridgeId && $0.powerResourceId == item.id }) {
                            devices[dIdx].batteryPercent = clamped
                            if let state = item.power_state?.battery_state { devices[dIdx].batteryState = state }
                        }
                        if let aIdx = accessories.firstIndex(where: { $0.bridgeId == bridgeId && $0.powerResourceId == item.id }) {
                            accessories[aIdx].batteryPercent = clamped
                        }
                    }

                case "behavior_instance":
                    if let bIdx = bridgeBehaviors.firstIndex(where: { $0.bridgeId == bridgeId && $0.id == item.id }) {
                        if let enabled = item.enabled { bridgeBehaviors[bIdx].isEnabled = enabled }
                        if let name = item.metadataName, !name.isEmpty { bridgeBehaviors[bIdx].name = name }
                        if let status = item.behaviorStatus { bridgeBehaviors[bIdx].status = status }
                        if let err = item.lastError { bridgeBehaviors[bIdx].lastError = err }
                        if let cfgJSON = item.configurationJSON,
                           let cfgDict = BridgeAutomationConfigCodec.parseJSONObject(cfgJSON) {
                            bridgeBehaviors[bIdx].configurationJSON = cfgJSON
                            bridgeBehaviors[bIdx].targetRoomIds = BridgeAutomationConfigCodec.extractTargetRoomIds(config: cfgDict)
                            if let src = BridgeAutomationConfigCodec.extractSourceDeviceId(config: cfgDict) {
                                bridgeBehaviors[bIdx].sourceDeviceId = src
                            }
                            bridgeBehaviors[bIdx].kind = BridgeAutomationConfigCodec.classify(
                                scriptId: bridgeBehaviors[bIdx].scriptId,
                                scriptName: bridgeBehaviors[bIdx].scriptName,
                                config: cfgDict
                            )
                        }
                    } else {
                        needsStructuralRefresh = true
                    }

                case "device":
                    if let name = item.metadataName, !name.isEmpty,
                       let dIdx = devices.firstIndex(where: { $0.bridgeId == bridgeId && $0.id == item.id }) {
                        devices[dIdx].name = name
                    }

                default:
                    break
                }
            }
        }

        if needsStructuralRefresh {
            pendingStructuralRefresh?.cancel()
            pendingStructuralRefresh = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 800_000_000)
                if !Task.isCancelled {
                    await self?.refreshRealBridges(silent: true)
                }
            }
        }
    }

    private func recomputeRoomSummary(at rIdx: Int) {
        rooms[rIdx].isOn = rooms[rIdx].lights.contains(where: \.isOn)
        let activeDimmable = rooms[rIdx].lights.filter(\.isOn).compactMap(\.brightness)
        if !activeDimmable.isEmpty {
            rooms[rIdx].brightness = activeDimmable.reduce(0, +) / activeDimmable.count
        }
    }

    // MARK: - Lighting Control (with 120ms trailing-edge throttling to prevent Bridge 429s)

    public func toggleRoom(_ roomId: String, source: EventSource = .manual) {
        guard let idx = rooms.firstIndex(where: { $0.id == roomId }) else { return }
        let nextOn = !rooms[idx].isOn
        rooms[idx].isOn = nextOn
        for lIdx in rooms[idx].lights.indices {
            rooms[idx].lights[lIdx].isOn = nextOn
        }
        if source == .manual {
            if !nextOn { manuallyOverriddenRoomIds.remove(roomId) }
            else { manuallyOverriddenRoomIds.insert(roomId) }
        }
        logEvent(source: source, summary: "\(rooms[idx].name) turned \(nextOn ? "on" : "off")", transport: "HTTPS")
        pushRoomPowerToBridge(rooms[idx])
    }

    public func setRoomBrightness(_ roomId: String, targetAverage: Int) {
        guard let idx = rooms.firstIndex(where: { $0.id == roomId }) else { return }
        DimmingEngine.applyRoomBrightness(room: &rooms[idx], targetAverage: targetAverage, mode: dimmingMode)
        manuallyOverriddenRoomIds.insert(roomId)
        if dimmingMode == .matchAll, let groupedId = rooms[idx].groupedLightId {
            scheduleGroupedBrightnessPush(room: rooms[idx], groupedLightId: groupedId, target: targetAverage)
        } else {
            scheduleRoomLightsPush(rooms[idx])
        }
    }

    public func toggleLight(roomId: String, lightId: String) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }),
              let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == lightId })
        else { return }
        rooms[rIdx].lights[lIdx].isOn.toggle()
        recomputeRoomSummary(at: rIdx)
        manuallyOverriddenRoomIds.insert(roomId)
        let light = rooms[rIdx].lights[lIdx]
        logEvent(source: .manual, summary: "\(light.name) turned \(light.isOn ? "on" : "off")", transport: "HTTPS")
        scheduleSingleLightPush(light, preferColor: false, immediate: true)
    }

    public func setLightBrightness(roomId: String, lightId: String, brightness: Int) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }),
              let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == lightId })
        else { return }
        let clamped = max(1, min(100, brightness))
        rooms[rIdx].lights[lIdx].brightness = clamped
        rooms[rIdx].lights[lIdx].isOn = true
        recomputeRoomSummary(at: rIdx)
        manuallyOverriddenRoomIds.insert(roomId)
        scheduleSingleLightPush(rooms[rIdx].lights[lIdx], preferColor: false)
    }

    public func setLightColor(roomId: String, lightId: String, hex: String) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }),
              let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == lightId })
        else { return }
        rooms[rIdx].lights[lIdx].isOn = true
        rooms[rIdx].lights[lIdx].hexColor = hex
        rooms[rIdx].lights[lIdx].kelvin = nil
        rooms[rIdx].isOn = true
        rooms[rIdx].activeSceneId = nil
        manuallyOverriddenRoomIds.insert(roomId)
        scheduleSingleLightPush(rooms[rIdx].lights[lIdx], preferColor: true, immediate: true)
    }

    public func setLightKelvin(roomId: String, lightId: String, kelvin: Int) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }),
              let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == lightId })
        else { return }
        let clamped = max(2000, min(6500, kelvin))
        rooms[rIdx].lights[lIdx].kelvin = clamped
        rooms[rIdx].lights[lIdx].hexColor = ColorMath.hex(fromKelvin: clamped)
        rooms[rIdx].lights[lIdx].isOn = true
        rooms[rIdx].isOn = true
        manuallyOverriddenRoomIds.insert(roomId)
        scheduleSingleLightPush(rooms[rIdx].lights[lIdx], preferColor: false)
    }

    // MARK: - Gradient Strip Studio

    public func setGradientStop(roomId: String, lightId: String, index: Int, hex: String) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }),
              let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == lightId }),
              rooms[rIdx].lights[lIdx].gradientStops.indices.contains(index)
        else { return }
        rooms[rIdx].lights[lIdx].gradientStops[index] = hex
        if index == 0 { rooms[rIdx].lights[lIdx].hexColor = hex }
        rooms[rIdx].lights[lIdx].isOn = true
        rooms[rIdx].isOn = true
        scheduleSingleLightPush(rooms[rIdx].lights[lIdx], preferColor: true)
    }

    public func addGradientStop(roomId: String, lightId: String) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }),
              let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == lightId }),
              rooms[rIdx].lights[lIdx].gradientStops.count < 5
        else { return }
        let lastColor = rooms[rIdx].lights[lIdx].gradientStops.last ?? "#ffd18c"
        rooms[rIdx].lights[lIdx].gradientStops.append(lastColor)
        scheduleSingleLightPush(rooms[rIdx].lights[lIdx], preferColor: true, immediate: true)
    }

    public func removeGradientStop(roomId: String, lightId: String, index: Int) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }),
              let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == lightId }),
              rooms[rIdx].lights[lIdx].gradientStops.count > 2,
              rooms[rIdx].lights[lIdx].gradientStops.indices.contains(index)
        else { return }
        rooms[rIdx].lights[lIdx].gradientStops.remove(at: index)
        scheduleSingleLightPush(rooms[rIdx].lights[lIdx], preferColor: true, immediate: true)
    }

    // MARK: - Scenes (Recall, Create, Delete on Bridge)

    /// Returns the speed that should be sent when recalling a scene (per-scene speed first, falling back to global).
    public func effectiveDynamicSpeed(for scene: HueScene) -> Double? {
        guard scene.isDynamic else { return nil }
        return scene.dynamicSpeed ?? dynamicSpeed
    }

    public func applyScene(_ sceneId: String, toRoom roomId: String, source: EventSource = .manual) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }),
              let scene = scenes.first(where: { $0.id == sceneId })
        else { return }

        rooms[rIdx].isOn = true
        rooms[rIdx].activeSceneId = scene.id
        if source == .manual { manuallyOverriddenRoomIds.insert(roomId) }
        logEvent(source: source, summary: "\(rooms[rIdx].name) → scene \"\(scene.name)\"", transport: "HTTPS")
        showToast("\(rooms[rIdx].name) → \(scene.name)")

        if let bridge = bridges.first(where: { $0.id == rooms[rIdx].bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            let recallSpeed = effectiveDynamicSpeed(for: scene)
            Task {
                do {
                    try await client.recallScene(
                        bridgeIP: bridge.ipAddress,
                        appKey: key,
                        sceneId: scene.id,
                        dynamic: scene.isDynamic,
                        speed: recallSpeed
                    )
                    // Immediately sync fresh per-light states (on, brightness, kelvin, color) from the bridge
                    // after a brief transition settle so individual bulbs always match the recalled scene.
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    await self.syncLightsForBridge(bridge, appKey: key)
                } catch {
                    if let idx = self.rooms.firstIndex(where: { $0.id == roomId }), self.rooms[idx].activeSceneId == scene.id {
                        self.rooms[idx].activeSceneId = nil
                    }
                    self.logEvent(source: .system, summary: "Scene \"\(scene.name)\" failed: \(error.localizedDescription)", transport: "HTTPS")
                    self.showToast("Scene failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Fast light-only reconciliation so individual bulb toggles, brightness, Kelvin, and color
    /// always reflect the bridge's exact post-scene state even if an SSE frame was delayed.
    public func syncLightsForBridge(_ bridge: HueBridgeConfig, appKey: String) async {
        guard let updatedLights = try? await client.fetchLightsOnly(bridgeId: bridge.id, bridgeIP: bridge.ipAddress, appKey: appKey) else {
            return
        }
        let byId = Dictionary(uniqueKeysWithValues: updatedLights.map { ($0.id, $0) })
        for rIdx in rooms.indices where rooms[rIdx].bridgeId == bridge.id {
            for lIdx in rooms[rIdx].lights.indices {
                let lid = rooms[rIdx].lights[lIdx].id
                if var fresh = byId[lid] {
                    // Preserve reachability from full snapshot
                    fresh.isReachable = rooms[rIdx].lights[lIdx].isReachable
                    rooms[rIdx].lights[lIdx] = fresh
                }
            }
            recomputeRoomSummary(at: rIdx)
        }
    }

    public func createSceneFromCurrentRoom(name: String, roomId: String, isDynamic: Bool) {
        guard let room = rooms.first(where: { $0.id == roomId }) else { return }
        let actions = room.lights.map { HueSceneLightAction(from: $0) }
        let palette = isDynamic ? room.lights.compactMap(\.hexColor) : []
        createScene(
            name: name,
            roomId: roomId,
            actions: actions,
            isDynamic: isDynamic,
            speed: dynamicSpeed,
            paletteHex: palette
        )
    }

    public func createScene(
        name: String,
        roomId: String,
        actions: [HueSceneLightAction],
        isDynamic: Bool,
        speed: Double,
        paletteHex: [String] = [],
        structuredPalette: HueScenePalette? = nil
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              let room = rooms.first(where: { $0.id == roomId }),
              let bridge = bridges.first(where: { $0.id == room.bridgeId }),
              let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id)
        else { return }

        let clampedSpeed = max(0.0, min(1.0, speed))
        let derivedPalette = structuredPalette?.displayHexColors.isEmpty == false
            ? (structuredPalette?.displayHexColors ?? [])
            : Self.deriveScenePalette(paletteHex: paletteHex, actions: actions)
        let derivedBrightness = Self.deriveSceneBrightness(from: actions)
        let derivedKelvin = actions.compactMap(\.kelvin).first

        Task {
            do {
                guard let confirmedId = try await client.createSceneOnBridge(
                    bridgeIP: bridge.ipAddress,
                    appKey: key,
                    name: trimmedName,
                    room: room,
                    actions: actions,
                    isDynamic: isDynamic,
                    speed: clampedSpeed,
                    paletteHex: isDynamic ? derivedPalette : nil,
                    structuredPalette: isDynamic ? structuredPalette : nil
                ) else {
                    await refreshRealBridges(silent: true)
                    showToast("Refreshed scenes from \(bridge.name)")
                    return
                }
                let created = HueScene(
                    id: confirmedId,
                    bridgeId: bridge.id,
                    roomId: room.id,
                    name: trimmedName,
                    isDynamic: isDynamic,
                    dynamicSpeed: isDynamic ? clampedSpeed : nil,
                    brightness: derivedBrightness,
                    kelvin: derivedKelvin,
                    paletteHex: derivedPalette,
                    palette: isDynamic ? structuredPalette : nil,
                    actions: actions
                )
                scenes.append(created)
                logEvent(source: .manual, summary: "Created scene \"\(trimmedName)\" on \(bridge.name)", transport: "HTTPS")
                showToast("Saved \"\(trimmedName)\" to bridge")
            } catch {
                showToast("Failed to save scene: \(error.localizedDescription)")
            }
        }
    }

    public func updateScene(
        sceneId: String,
        name: String,
        actions: [HueSceneLightAction]? = nil,
        isDynamic: Bool,
        speed: Double,
        paletteHex: [String]? = nil,
        structuredPalette: HueScenePalette? = nil
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              let idx = scenes.firstIndex(where: { $0.id == sceneId })
        else { return }

        let previous = scenes[idx]
        let clampedSpeed = max(0.0, min(1.0, speed))
        let finalActions = actions ?? previous.actions
        let finalStructuredPalette = structuredPalette ?? previous.palette
        let finalPalette: [String]
        if let sp = structuredPalette, !sp.isEmpty {
            finalPalette = sp.displayHexColors
        } else if let explicitPalette = paletteHex {
            finalPalette = Self.deriveScenePalette(paletteHex: explicitPalette, actions: finalActions)
        } else if actions != nil && previous.paletteHex.isEmpty {
            finalPalette = Self.deriveScenePalette(paletteHex: [], actions: finalActions)
        } else {
            finalPalette = previous.paletteHex
        }
        let derivedBrightness = actions.flatMap { Self.deriveSceneBrightness(from: $0) } ?? previous.brightness
        let derivedKelvin = actions != nil ? finalActions.compactMap(\.kelvin).first : previous.kelvin

        let updated = HueScene(
            id: previous.id,
            bridgeId: previous.bridgeId,
            roomId: previous.roomId,
            name: trimmedName,
            isDynamic: isDynamic,
            dynamicSpeed: isDynamic ? clampedSpeed : nil,
            brightness: derivedBrightness,
            kelvin: derivedKelvin,
            paletteHex: finalPalette,
            palette: finalStructuredPalette,
            actions: finalActions
        )
        scenes[idx] = updated

        if let bridge = bridges.first(where: { $0.id == previous.bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            Task {
                do {
                    try await client.updateSceneOnBridge(
                        bridgeIP: bridge.ipAddress,
                        appKey: key,
                        sceneId: sceneId,
                        name: trimmedName,
                        actions: actions,
                        isDynamic: isDynamic,
                        speed: clampedSpeed,
                        paletteHex: isDynamic ? paletteHex : nil,
                        structuredPalette: isDynamic ? structuredPalette : nil
                    )
                    logEvent(source: .manual, summary: "Updated scene \"\(trimmedName)\" on \(bridge.name)", transport: "HTTPS")
                    showToast("Updated scene \"\(trimmedName)\"")
                } catch {
                    if let revertIdx = scenes.firstIndex(where: { $0.id == sceneId }) {
                        scenes[revertIdx] = previous
                    }
                    showToast("Failed to update scene: \(error.localizedDescription)")
                }
            }
        } else {
            logEvent(source: .manual, summary: "Updated scene \"\(trimmedName)\"", transport: "Local")
            showToast("Updated scene \"\(trimmedName)\"")
        }
    }

    public func duplicateScene(_ sceneId: String, targetRoomId: String? = nil, newName: String? = nil) {
        guard let source = scenes.first(where: { $0.id == sceneId }) else { return }
        let destRoomId = targetRoomId ?? source.roomId
        guard let destRoomId,
              let destRoom = rooms.first(where: { $0.id == destRoomId })
        else { return }

        let copyName = (newName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "\(source.name) Copy"

        let mappedActions: [HueSceneLightAction]
        if destRoom.id == source.roomId && !source.actions.isEmpty {
            mappedActions = source.actions
        } else if !source.actions.isEmpty {
            // Map source light actions across the destination room's lights so copying between rooms works cleanly.
            mappedActions = destRoom.lights.enumerated().map { idx, light in
                let template = source.actions[idx % source.actions.count]
                return HueSceneLightAction(
                    lightId: light.id,
                    isOn: template.isOn,
                    brightness: light.brightness != nil ? (template.brightness ?? light.brightness) : nil,
                    hexColor: light.supportsColor ? template.hexColor : nil,
                    kelvin: light.supportsKelvin ? (template.kelvin ?? (light.supportsColor ? nil : source.kelvin)) : nil,
                    gradientStops: light.isGradient ? template.gradientStops : []
                )
            }
        } else {
            // Fallback when the bridge scene didn't include per-light actions: use scene palette/brightness/kelvin.
            mappedActions = destRoom.lights.enumerated().map { idx, light in
                let hex = light.supportsColor && !source.paletteHex.isEmpty
                    ? source.paletteHex[idx % source.paletteHex.count]
                    : nil
                return HueSceneLightAction(
                    lightId: light.id,
                    isOn: true,
                    brightness: light.brightness != nil ? (source.brightness ?? light.brightness ?? 100) : nil,
                    hexColor: hex,
                    kelvin: hex == nil && light.supportsKelvin ? (source.kelvin ?? light.kelvin ?? 3000) : nil
                )
            }
        }

        createScene(
            name: copyName,
            roomId: destRoom.id,
            actions: mappedActions,
            isDynamic: source.isDynamic,
            speed: source.dynamicSpeed ?? dynamicSpeed,
            paletteHex: source.paletteHex,
            structuredPalette: source.palette
        )
    }

    /// Sends a scene draft's per-light actions to the physical lights for live preview before saving.
    public func previewSceneDraft(roomId: String, actions: [HueSceneLightAction]) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == roomId }) else { return }
        let byLightId = Dictionary(uniqueKeysWithValues: actions.map { ($0.lightId, $0) })

        for lIdx in rooms[rIdx].lights.indices {
            let lightId = rooms[rIdx].lights[lIdx].id
            guard let act = byLightId[lightId] else { continue }
            rooms[rIdx].lights[lIdx].isOn = act.isOn
            if let bri = act.brightness {
                rooms[rIdx].lights[lIdx].brightness = bri
            }
            let preferColor: Bool
            if !act.gradientStops.isEmpty && rooms[rIdx].lights[lIdx].isGradient {
                rooms[rIdx].lights[lIdx].gradientStops = act.gradientStops
                rooms[rIdx].lights[lIdx].hexColor = act.gradientStops.first
                rooms[rIdx].lights[lIdx].kelvin = nil
                preferColor = true
            } else if let hex = act.hexColor, rooms[rIdx].lights[lIdx].supportsColor {
                rooms[rIdx].lights[lIdx].gradientStops = []
                rooms[rIdx].lights[lIdx].hexColor = hex
                rooms[rIdx].lights[lIdx].kelvin = nil
                preferColor = true
            } else if let k = act.kelvin, rooms[rIdx].lights[lIdx].supportsKelvin {
                rooms[rIdx].lights[lIdx].gradientStops = []
                rooms[rIdx].lights[lIdx].kelvin = k
                rooms[rIdx].lights[lIdx].hexColor = ColorMath.hex(fromKelvin: k)
                preferColor = false
            } else {
                rooms[rIdx].lights[lIdx].gradientStops = []
                preferColor = false
            }
            scheduleSingleLightPush(rooms[rIdx].lights[lIdx], preferColor: preferColor, immediate: true)
        }
        recomputeRoomSummary(at: rIdx)
        manuallyOverriddenRoomIds.insert(roomId)
    }

    public func deleteScene(_ sceneId: String) {
        Task {
            _ = await deleteScenesAsync([sceneId])
        }
    }

    public func deleteScenes(_ sceneIds: Set<String>) {
        Task {
            _ = await deleteScenesAsync(sceneIds)
        }
    }

    @discardableResult
    public func deleteScenesAsync(
        _ sceneIds: Set<String>,
        deleteOverride: (@Sendable (HueScene) async throws -> Void)? = nil
    ) async -> (deleted: Int, failed: Int) {
        guard !sceneIds.isEmpty else { return (0, 0) }
        let targets = scenes.filter { sceneIds.contains($0.id) }
        guard !targets.isEmpty else { return (0, 0) }

        var succeededIds: Set<String> = []
        var succeededNames: [String] = []
        var failedCount = 0
        var failureReasons: [String] = []

        func recordFailure(_ reason: String) {
            failedCount += 1
            if !failureReasons.contains(reason) {
                failureReasons.append(reason)
            }
        }

        for scene in targets {
            if let deleteOverride {
                do {
                    try await deleteOverride(scene)
                    succeededIds.insert(scene.id)
                    succeededNames.append(scene.name)
                } catch {
                    recordFailure(error.localizedDescription)
                }
            } else {
                guard let bridge = bridges.first(where: { $0.id == scene.bridgeId }) else {
                    recordFailure("Bridge unavailable")
                    continue
                }
                guard let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) else {
                    recordFailure("\(bridge.name) is not paired")
                    continue
                }
                do {
                    try await client.deleteResource(
                        bridgeIP: bridge.ipAddress,
                        appKey: key,
                        endpoint: "scene",
                        id: scene.id
                    )
                    succeededIds.insert(scene.id)
                    succeededNames.append(scene.name)
                } catch {
                    recordFailure(error.localizedDescription)
                }
            }
        }

        if !succeededIds.isEmpty {
            scenes.removeAll { succeededIds.contains($0.id) }
            for rIdx in rooms.indices {
                if let active = rooms[rIdx].activeSceneId, succeededIds.contains(active) {
                    rooms[rIdx].activeSceneId = nil
                }
            }
        }

        let deletedCount = succeededIds.count
        let reasonSummary = failureReasons.isEmpty ? "Bridge error" : failureReasons.joined(separator: "; ")
        if failedCount == 0 {
            let label = deletedCount == 1 ? "\"\(succeededNames[0])\"" : "\(deletedCount) scenes"
            logEvent(source: .manual, summary: "Deleted \(label)", transport: "HTTPS")
            showToast("Deleted \(label)")
        } else if deletedCount == 0 {
            let label = targets.count == 1 ? "\"\(targets[0].name)\"" : "\(targets.count) scenes"
            logEvent(source: .manual, summary: "Failed to delete \(label): \(reasonSummary)", transport: "HTTPS")
            showToast("Failed to delete \(label): \(reasonSummary)")
        } else {
            let summary = "Deleted \(deletedCount) \(deletedCount == 1 ? "scene" : "scenes"); \(failedCount) failed: \(reasonSummary)"
            logEvent(source: .manual, summary: summary, transport: "HTTPS")
            showToast(summary)
        }
        return (deleted: deletedCount, failed: failedCount)
    }

    private static func deriveScenePalette(paletteHex: [String], actions: [HueSceneLightAction]) -> [String] {
        let explicit = paletteHex.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if !explicit.isEmpty { return explicit }
        var derived: [String] = []
        for act in actions where act.isOn {
            if !act.gradientStops.isEmpty {
                derived.append(contentsOf: act.gradientStops)
            } else if let hex = act.hexColor {
                derived.append(hex)
            } else if let k = act.kelvin {
                derived.append(ColorMath.hex(fromKelvin: k))
            }
        }
        return derived
    }

    private static func deriveSceneBrightness(from actions: [HueSceneLightAction]) -> Int? {
        let onBris = actions.filter(\.isOn).compactMap(\.brightness)
        guard !onBris.isEmpty else { return nil }
        return Int(round(Double(onBris.reduce(0, +)) / Double(onBris.count)))
    }

    public func allLightsOff(source: EventSource = .manual) {
        for rIdx in rooms.indices {
            rooms[rIdx].isOn = false
            for lIdx in rooms[rIdx].lights.indices {
                rooms[rIdx].lights[lIdx].isOn = false
            }
            pushRoomPowerToBridge(rooms[rIdx])
        }
        manuallyOverriddenRoomIds.removeAll()
        logEvent(source: source, summary: "All rooms turned off", transport: "HTTPS")
        showToast("All lights turned off")
    }

    // MARK: - Circadian & Automations

    public func applyCircadianNow(toRoomId roomId: String? = nil, respectOverrides: Bool = false) {
        let target = CircadianEngine.target(forHour: circadianPreviewHour)
        let targetId = roomId ?? selectedRoomId
        guard let rIdx = rooms.firstIndex(where: { $0.id == targetId }) else { return }

        if respectOverrides && circadianRespectManualOverrides && manuallyOverriddenRoomIds.contains(targetId) {
            logEvent(source: .bridge, summary: "Circadian skipped \(rooms[rIdx].name) (manual override active)")
            return
        }

        rooms[rIdx].isOn = true
        rooms[rIdx].brightness = target.brightness
        rooms[rIdx].activeSceneId = nil
        for lIdx in rooms[rIdx].lights.indices {
            rooms[rIdx].lights[lIdx].isOn = true
            rooms[rIdx].lights[lIdx].kelvin = target.kelvin
            rooms[rIdx].lights[lIdx].brightness = target.brightness
            rooms[rIdx].lights[lIdx].hexColor = target.hexColor
        }
        scheduleRoomLightsPush(rooms[rIdx])
        logEvent(source: .bridge, summary: "Circadian (\(target.formattedTime)) → \(rooms[rIdx].name): \(target.kelvin)K · \(target.brightness)%", transport: "HTTPS")
        showToast("\(rooms[rIdx].name) → \(target.kelvin)K · \(target.brightness)%")
    }

    // MARK: - Device Adjustments (Rename, Identify, Motion/Light/Temperature Sensors)

    public func renameDevice(_ deviceId: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let dIdx = devices.firstIndex(where: { $0.id == deviceId })
        else { return }
        let oldName = devices[dIdx].name
        devices[dIdx].name = trimmed
        let dev = devices[dIdx]

        // Also update matching light / accessory name optimistically
        if let lid = dev.lightResourceId {
            for rIdx in rooms.indices where rooms[rIdx].bridgeId == dev.bridgeId {
                if let lIdx = rooms[rIdx].lights.firstIndex(where: { $0.id == lid }) {
                    rooms[rIdx].lights[lIdx].name = trimmed
                }
            }
        }
        if let aIdx = accessories.firstIndex(where: { $0.id == deviceId }) {
            accessories[aIdx].name = trimmed
        }

        if let bridge = bridges.first(where: { $0.id == dev.bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            Task {
                do {
                    try await client.renameDevice(bridgeIP: bridge.ipAddress, appKey: key, deviceId: dev.id, name: trimmed)
                    logEvent(source: .manual, summary: "Renamed \"\(oldName)\" → \"\(trimmed)\"", transport: "HTTPS")
                    showToast("Renamed to \"\(trimmed)\"")
                } catch {
                    showToast("Rename failed: \(error.localizedDescription)")
                    await refreshRealBridges(silent: true)
                }
            }
        }
    }

    public func identifyDevice(_ deviceId: String) {
        guard let dev = devices.first(where: { $0.id == deviceId }),
              let bridge = bridges.first(where: { $0.id == dev.bridgeId }),
              let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id)
        else { return }

        Task {
            do {
                try await client.identifyDevice(bridgeIP: bridge.ipAddress, appKey: key, deviceId: dev.id)
                logEvent(source: .manual, summary: "Identified \(dev.name)", transport: "HTTPS")
                showToast("Blinking \(dev.name)…")
            } catch {
                showToast("Identify failed: \(error.localizedDescription)")
            }
        }
    }

    public func setMotionSensorEnabled(_ deviceId: String, enabled: Bool) {
        guard let dIdx = devices.firstIndex(where: { $0.id == deviceId }),
              let motionId = devices[dIdx].motionResourceId
        else { return }
        devices[dIdx].motionEnabled = enabled
        let dev = devices[dIdx]

        if let bridge = bridges.first(where: { $0.id == dev.bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            Task {
                do {
                    try await client.updateMotionSensor(bridgeIP: bridge.ipAddress, appKey: key, motionId: motionId, enabled: enabled)
                    logEvent(source: .manual, summary: "\(dev.name) motion sensor \(enabled ? "enabled" : "disabled")", transport: "HTTPS")
                    showToast("\(dev.name) motion \(enabled ? "enabled" : "paused")")
                } catch {
                    showToast("Update failed: \(error.localizedDescription)")
                    await refreshRealBridges(silent: true)
                }
            }
        }
    }

    public func setMotionSensitivity(_ deviceId: String, sensitivity: Int) {
        guard let dIdx = devices.firstIndex(where: { $0.id == deviceId }),
              let motionId = devices[dIdx].motionResourceId
        else { return }
        let maxVal = devices[dIdx].motionSensitivityMax ?? 4
        let clamped = max(0, min(maxVal, sensitivity))
        devices[dIdx].motionSensitivity = clamped
        let dev = devices[dIdx]

        if let bridge = bridges.first(where: { $0.id == dev.bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            Task {
                do {
                    try await client.updateMotionSensor(bridgeIP: bridge.ipAddress, appKey: key, motionId: motionId, sensitivity: clamped)
                    logEvent(source: .manual, summary: "\(dev.name) motion sensitivity → \(clamped)/\(maxVal)", transport: "HTTPS")
                    showToast("\(dev.name) sensitivity set to \(clamped)/\(maxVal)")
                } catch {
                    showToast("Sensitivity update failed: \(error.localizedDescription)")
                    await refreshRealBridges(silent: true)
                }
            }
        }
    }

    public func setLightLevelSensorEnabled(_ deviceId: String, enabled: Bool) {
        guard let dIdx = devices.firstIndex(where: { $0.id == deviceId }),
              let llId = devices[dIdx].lightLevelResourceId
        else { return }
        devices[dIdx].lightLevelEnabled = enabled
        let dev = devices[dIdx]

        if let bridge = bridges.first(where: { $0.id == dev.bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            Task {
                do {
                    try await client.updateLightLevelSensor(bridgeIP: bridge.ipAddress, appKey: key, lightLevelId: llId, enabled: enabled)
                    logEvent(source: .manual, summary: "\(dev.name) light sensor \(enabled ? "enabled" : "disabled")", transport: "HTTPS")
                    showToast("\(dev.name) light sensor \(enabled ? "enabled" : "paused")")
                } catch {
                    showToast("Update failed: \(error.localizedDescription)")
                    await refreshRealBridges(silent: true)
                }
            }
        }
    }

    public func setTemperatureSensorEnabled(_ deviceId: String, enabled: Bool) {
        guard let dIdx = devices.firstIndex(where: { $0.id == deviceId }),
              let tmpId = devices[dIdx].temperatureResourceId
        else { return }
        devices[dIdx].temperatureEnabled = enabled
        let dev = devices[dIdx]

        if let bridge = bridges.first(where: { $0.id == dev.bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            Task {
                do {
                    try await client.updateTemperatureSensor(bridgeIP: bridge.ipAddress, appKey: key, temperatureId: tmpId, enabled: enabled)
                    logEvent(source: .manual, summary: "\(dev.name) temperature sensor \(enabled ? "enabled" : "disabled")", transport: "HTTPS")
                    showToast("\(dev.name) temperature sensor \(enabled ? "enabled" : "paused")")
                } catch {
                    showToast("Update failed: \(error.localizedDescription)")
                    await refreshRealBridges(silent: true)
                }
            }
        }
    }

    // MARK: - Bridge Automations (Toggle, Edit, Create, Delete)

    public func toggleBridgeBehavior(_ behaviorId: String) {
        guard let idx = bridgeBehaviors.firstIndex(where: { $0.id == behaviorId }) else { return }
        let nextEnabled = !bridgeBehaviors[idx].isEnabled
        bridgeBehaviors[idx].isEnabled = nextEnabled
        let b = bridgeBehaviors[idx]

        if let bridge = bridges.first(where: { $0.id == b.bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            Task {
                do {
                    try await client.setBehaviorEnabled(bridgeIP: bridge.ipAddress, appKey: key, behaviorId: b.id, enabled: nextEnabled)
                } catch {
                    showToast("Toggle failed: \(error.localizedDescription)")
                    await refreshRealBridges(silent: true)
                }
            }
        }
        logEvent(source: .bridge, summary: "Bridge automation \"\(b.name)\" \(nextEnabled ? "enabled" : "disabled")", transport: "HTTPS")
    }

    public func updateBridgeBehavior(
        behaviorId: String,
        name: String,
        enabled: Bool,
        configurationJSON: String
    ) async -> String? {
        guard let idx = bridgeBehaviors.firstIndex(where: { $0.id == behaviorId }) else {
            return "Automation not found."
        }
        guard let configDict = BridgeAutomationConfigCodec.parseJSONObject(configurationJSON) else {
            return "Configuration JSON is invalid."
        }
        let b = bridgeBehaviors[idx]
        guard let bridge = bridges.first(where: { $0.id == b.bridgeId }),
              let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id)
        else { return "Bridge credentials unavailable." }

        do {
            try await client.updateBehaviorInstance(
                bridgeIP: bridge.ipAddress,
                appKey: key,
                behaviorId: b.id,
                name: name,
                enabled: enabled,
                configuration: configDict
            )
            logEvent(source: .bridge, summary: "Updated bridge automation \"\(name)\"", transport: "HTTPS")
            showToast("Saved \"\(name)\" to bridge")
            await refreshRealBridges(silent: true)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func createBridgeBehavior(
        bridgeId: String,
        scriptId: String,
        name: String,
        enabled: Bool,
        configurationJSON: String
    ) async -> String? {
        guard let configDict = BridgeAutomationConfigCodec.parseJSONObject(configurationJSON) else {
            return "Configuration JSON is invalid."
        }
        guard let bridge = bridges.first(where: { $0.id == bridgeId }),
              let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id)
        else { return "Bridge credentials unavailable." }

        do {
            _ = try await client.createBehaviorInstance(
                bridgeIP: bridge.ipAddress,
                appKey: key,
                scriptId: scriptId,
                name: name,
                enabled: enabled,
                configuration: configDict
            )
            logEvent(source: .bridge, summary: "Created bridge automation \"\(name)\"", transport: "HTTPS")
            showToast("Created \"\(name)\" on bridge")
            await refreshRealBridges(silent: true)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func deleteBridgeBehavior(_ behaviorId: String) {
        guard let idx = bridgeBehaviors.firstIndex(where: { $0.id == behaviorId }) else { return }
        let b = bridgeBehaviors[idx]
        bridgeBehaviors.remove(at: idx)

        if let bridge = bridges.first(where: { $0.id == b.bridgeId }),
           let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id) {
            Task {
                do {
                    try await client.deleteBehaviorInstance(bridgeIP: bridge.ipAddress, appKey: key, behaviorId: b.id)
                    logEvent(source: .bridge, summary: "Deleted bridge automation \"\(b.name)\"", transport: "HTTPS")
                    showToast("Deleted \"\(b.name)\"")
                } catch {
                    showToast("Delete failed: \(error.localizedDescription)")
                    await refreshRealBridges(silent: true)
                }
            }
        }
    }

    public func addMacAutomation(_ rule: AutomationRule) {
        macAutomations.append(rule)
        LocalBridgePersistence.saveMacAutomations(macAutomations)
        logEvent(source: .mac, summary: "Added Mac automation \"\(rule.name)\"", transport: "Local")
        showToast("Added \"\(rule.name)\"")
    }

    public func updateMacAutomation(_ rule: AutomationRule) {
        guard let idx = macAutomations.firstIndex(where: { $0.id == rule.id }) else { return }
        macAutomations[idx] = rule
        LocalBridgePersistence.saveMacAutomations(macAutomations)
        logEvent(source: .mac, summary: "Updated Mac automation \"\(rule.name)\"", transport: "Local")
        showToast("Updated \"\(rule.name)\"")
    }

    public func toggleMacAutomation(_ ruleId: String) {
        guard let idx = macAutomations.firstIndex(where: { $0.id == ruleId }) else { return }
        macAutomations[idx].isEnabled.toggle()
        LocalBridgePersistence.saveMacAutomations(macAutomations)
    }

    public func deleteMacAutomation(_ ruleId: String) {
        guard let idx = macAutomations.firstIndex(where: { $0.id == ruleId }) else { return }
        let name = macAutomations[idx].name
        macAutomations.remove(at: idx)
        LocalBridgePersistence.saveMacAutomations(macAutomations)
        logEvent(source: .manual, summary: "Removed Mac automation \"\(name)\"", transport: "Local")
    }

    // MARK: - Real Mac Trigger Execution

    public func handleCameraStateChanged(_ active: Bool) {
        guard active != isCameraOnAir else { return }
        let rules = macAutomations.filter { $0.isEnabled && $0.macTrigger == .cameraOnAir }
        guard !rules.isEmpty else { return }
        isCameraOnAir = active

        if active {
            preOnAirSnapshots.removeAll()
            for rule in rules {
                if let rIdx = rooms.firstIndex(where: { $0.id == rule.targetRoomId }) {
                    if rule.restorePriorState {
                        preOnAirSnapshots[rule.targetRoomId] = RoomStateSnapshot(room: rooms[rIdx])
                    }
                    executeAutomationAction(rule)
                }
            }
            logEvent(source: .mac, summary: "Mac Camera Active → ran \(rules.count) automation(s)", transport: "CoreMediaIO")
        } else {
            for (roomId, snap) in preOnAirSnapshots {
                if let rIdx = rooms.firstIndex(where: { $0.id == roomId }) {
                    rooms[rIdx].isOn = snap.isOn
                    rooms[rIdx].brightness = snap.brightness
                    rooms[rIdx].activeSceneId = snap.activeSceneId
                    rooms[rIdx].lights = snap.lights
                    scheduleRoomLightsPush(rooms[rIdx])
                }
            }
            preOnAirSnapshots.removeAll()
            logEvent(source: .mac, summary: "Mac Camera Off → restored prior room state(s)", transport: "CoreMediaIO")
        }
    }

    public func handleMacSleepState(_ sleeping: Bool) {
        isMacSleeping = sleeping
        let trigger: MacTriggerType = sleeping ? .macSleep : .macWake
        let rules = macAutomations.filter { $0.isEnabled && $0.macTrigger == trigger }
        for rule in rules {
            executeAutomationAction(rule)
        }
        if !rules.isEmpty {
            logEvent(source: .mac, summary: "\(sleeping ? "Mac Sleep" : "Mac Wake") → ran \(rules.count) automation(s)", transport: "NSWorkspace")
        }
    }

    private func executeAutomationAction(_ rule: AutomationRule) {
        guard let rIdx = rooms.firstIndex(where: { $0.id == rule.targetRoomId }) else { return }
        switch rule.actionType {
        case .activateScene:
            if let sid = rule.sceneId {
                applyScene(sid, toRoom: rule.targetRoomId, source: .mac)
            }
        case .turnOff:
            rooms[rIdx].isOn = false
            for idx in rooms[rIdx].lights.indices { rooms[rIdx].lights[idx].isOn = false }
            pushRoomPowerToBridge(rooms[rIdx])
        case .turnOn:
            rooms[rIdx].isOn = true
            for idx in rooms[rIdx].lights.indices { rooms[rIdx].lights[idx].isOn = true }
            pushRoomPowerToBridge(rooms[rIdx])
        case .setBrightnessKelvin:
            let bri = rule.brightness ?? 80
            let kel = rule.kelvin ?? 4000
            rooms[rIdx].isOn = true
            rooms[rIdx].brightness = bri
            for idx in rooms[rIdx].lights.indices {
                rooms[rIdx].lights[idx].isOn = true
                rooms[rIdx].lights[idx].brightness = bri
                rooms[rIdx].lights[idx].kelvin = kel
                rooms[rIdx].lights[idx].hexColor = ColorMath.hex(fromKelvin: kel)
            }
            scheduleRoomLightsPush(rooms[rIdx])
        }
    }

    // MARK: - URL Scheme & CLI Router (`lumen://...`)

    @discardableResult
    public func handleURL(_ url: URL) -> Bool {
        guard url.scheme == "lumen" else { return false }
        let host = url.host ?? ""
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.value.map { (item.name, $0) } })

        switch host {
        case "all-off":
            allLightsOff(source: .mac)
            return true
        case "scene":
            let sceneName = query["name"] ?? ""
            let roomName = query["room"] ?? ""
            if !roomName.isEmpty {
                guard let room = rooms.first(where: { $0.name.localizedCaseInsensitiveCompare(roomName) == .orderedSame }),
                      let scene = scenes(forRoom: room).first(where: { $0.name.localizedCaseInsensitiveCompare(sceneName) == .orderedSame })
                else { return false }
                applyScene(scene.id, toRoom: room.id, source: .mac)
                return true
            } else if let scene = scenes.first(where: { $0.name.localizedCaseInsensitiveCompare(sceneName) == .orderedSame }),
                      let roomId = scene.roomId,
                      rooms.contains(where: { $0.id == roomId }) {
                applyScene(scene.id, toRoom: roomId, source: .mac)
                return true
            }
            return false
        case "room":
            let roomName = query["name"] ?? ""
            if let room = rooms.first(where: { $0.name.localizedCaseInsensitiveCompare(roomName) == .orderedSame }) {
                if let briStr = query["brightness"], let bri = Int(briStr) {
                    setRoomBrightness(room.id, targetAverage: bri)
                    logEvent(source: .mac, summary: "CLI set \(room.name) brightness to \(bri)%", transport: "URL")
                } else {
                    toggleRoom(room.id, source: .mac)
                }
                return true
            }
            return false
        default:
            return false
        }
    }

    // MARK: - JSON Bridge Config Backup

    public func makeBackupSnapshot() -> BridgeBackupSnapshot {
        BridgeBackupSnapshot(
            bridges: bridges,
            rooms: rooms,
            scenes: scenes,
            accessories: accessories,
            bridgeBehaviors: bridgeBehaviors,
            macAutomations: macAutomations
        )
    }

    public func exportBackupJSON(to directory: URL? = nil) -> URL? {
        let snapshot = makeBackupSnapshot()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return nil }

        let targetDir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Lumen/Backups", isDirectory: true)
        guard let targetDir else { return nil }

        try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: snapshot.exportedAt).replacingOccurrences(of: ":", with: "-")
        let fileURL = targetDir.appendingPathComponent("lumen-hue-backup-\(stamp).json")
        do {
            try data.write(to: fileURL)
            lastBackupDate = snapshot.exportedAt
            lastBackupPath = fileURL.path
            logEvent(source: .bridge, summary: "Exported JSON backup to \(fileURL.lastPathComponent)", transport: "JSON")
            showToast("Backup saved: \(fileURL.lastPathComponent)")
            return fileURL
        } catch {
            showToast("Backup failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Coalesced / Throttled Real Bridge HTTPS Dispatch

    private func pushRoomPowerToBridge(_ room: HueRoom) {
        guard let bridge = bridges.first(where: { $0.id == room.bridgeId }),
              let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id)
        else { return }
        if let groupedId = room.groupedLightId {
            Task {
                try? await client.putResource(
                    bridgeIP: bridge.ipAddress,
                    appKey: key,
                    endpoint: "grouped_light",
                    id: groupedId,
                    payload: ["on": ["on": room.isOn]]
                )
            }
        } else {
            scheduleRoomLightsPush(room)
        }
    }

    private func scheduleGroupedBrightnessPush(room: HueRoom, groupedLightId: String, target: Int) {
        guard let bridge = bridges.first(where: { $0.id == room.bridgeId }),
              let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id)
        else { return }
        let keyId = "group:\(groupedLightId)"
        pendingLightPushes[keyId]?.cancel()
        pendingLightPushes[keyId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self else { return }
            try? await self.client.putResource(
                bridgeIP: bridge.ipAddress,
                appKey: key,
                endpoint: "grouped_light",
                id: groupedLightId,
                payload: [
                    "on": ["on": true],
                    "dimming": ["brightness": Double(max(1, min(100, target)))]
                ]
            )
        }
    }

    private func scheduleRoomLightsPush(_ room: HueRoom) {
        for light in room.lights {
            scheduleSingleLightPush(light, preferColor: false)
        }
    }

    private func scheduleSingleLightPush(_ light: HueLight, preferColor: Bool, immediate: Bool = false) {
        guard let bridge = bridges.first(where: { $0.id == light.bridgeId }),
              let key = KeychainStore.loadApplicationKey(forBridgeId: bridge.id)
        else { return }

        let keyId = "light:\(light.id)"
        pendingLightPushes[keyId]?.cancel()
        pendingLightPushes[keyId] = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            try? await self.client.updateLight(
                bridgeIP: bridge.ipAddress,
                appKey: key,
                lightId: light.id,
                isOn: light.isOn,
                brightness: light.brightness,
                hexColor: (preferColor && light.supportsColor) ? light.hexColor : nil,
                kelvin: (!preferColor && light.supportsKelvin) ? light.kelvin : nil,
                gradientStops: (light.isGradient && !light.gradientStops.isEmpty) ? light.gradientStops : nil
            )
        }
    }
}
