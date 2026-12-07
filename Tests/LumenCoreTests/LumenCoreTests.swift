import Foundation
import Testing
@testable import LumenCore

@Suite("LumenCore Engine Tests")
struct LumenCoreTests {

    private func makeTestRoom() -> HueRoom {
        HueRoom(
            id: "r1",
            bridgeId: "b1",
            bridgeName: "Test Bridge",
            name: "Room 1",
            isOn: true,
            brightness: 74,
            lights: [
                HueLight(id: "l1", bridgeId: "b1", name: "Lamp A", isOn: true, brightness: 90, kelvin: 4000, hexColor: "#fff2dc", supportsColor: true, supportsKelvin: true),
                HueLight(id: "l2", bridgeId: "b1", name: "Strip B", isOn: true, brightness: 76, kelvin: 4000, hexColor: "#d6e8ff", supportsColor: true, supportsKelvin: true, isGradient: true, gradientStops: ["#ff9e44", "#ffe4b5", "#8ec5ff"]),
                HueLight(id: "l3", bridgeId: "b1", name: "Lamp C", isOn: true, brightness: 56, kelvin: 3200, hexColor: "#ffd18c", supportsColor: true, supportsKelvin: true)
            ]
        )
    }

    @Test("Mirek <-> Kelvin round-trip conversion")
    func mirekKelvinRoundTrip() {
        let mirek = ColorMath.mirek(fromKelvin: 4000)
        #expect(mirek == 250)
        #expect(ColorMath.kelvin(fromMirek: mirek) == 4000)
        #expect(ColorMath.mirek(fromKelvin: 2000) == 500)
        #expect(ColorMath.mirek(fromKelvin: 6500) == 154)
    }

    @Test("Hex <-> CIE xy conversion and private LAN TLS guard")
    func hexXYAndLANValidation() {
        let xy = ColorMath.xy(fromHex: "#ff9f43")
        #expect(xy.x > 0.45)
        #expect(xy.y > 0.35)

        let back = ColorMath.hex(fromXY: xy, brightness: 1.0)
        #expect(back.hasPrefix("#"))
        #expect(back.count == 7)

        #expect(HueBridgeTLSDelegate.isPrivateLANHost("192.168.1.10"))
        #expect(HueBridgeTLSDelegate.isPrivateLANHost("10.0.0.5"))
        #expect(HueBridgeTLSDelegate.isPrivateLANHost("172.16.4.8"))
        #expect(!HueBridgeTLSDelegate.isPrivateLANHost("8.8.8.8"))
        #expect(!HueBridgeTLSDelegate.isPrivateLANHost("example.com"))
    }

    @Test("Proportional dimming preserves relative bulb offsets vs Match All")
    func proportionalVsMatchAllDimming() {
        var room = makeTestRoom()
        DimmingEngine.applyRoomBrightness(room: &room, targetAverage: 37, mode: .proportional)

        #expect(room.brightness == 37)
        #expect(room.lights[0].brightness == 45)
        #expect(room.lights[1].brightness == 38)
        #expect(room.lights[2].brightness == 28)

        DimmingEngine.applyRoomBrightness(room: &room, targetAverage: 62, mode: .matchAll)
        #expect(room.lights.allSatisfy { $0.brightness == 62 })
    }

    @Test("Adaptive Circadian 24h warmth and brightness curve")
    func circadianCurveEngine() {
        let midnight = CircadianEngine.target(forHour: 0.5)
        #expect(midnight.kelvin == 2100)
        #expect(midnight.brightness == 18)

        let midday = CircadianEngine.target(forHour: 13.75)
        #expect(midday.kelvin > 5000)
        #expect(midday.brightness > 90)

        let evening = CircadianEngine.target(forHour: 19.5)
        #expect(evening.kelvin > midnight.kelvin)
        #expect(evening.kelvin < midday.kelvin)
    }

    @Test("CLIP v2 SSE event frame decoding")
    func clipv2SSEParsing() {
        let sample = #"data: [{"id":"evt-1","type":"update","creationtime":"2026-12-06T19:42:00Z","data":[{"id":"l1","type":"light","on":{"on":true},"dimming":{"brightness":82.5}}]}]"#
        let parsed = HueCLIPv2Client.parseSSEDataLine(sample)
        #expect(parsed.count == 1)
        #expect(parsed.first?.data?.first?.id == "l1")
        #expect(parsed.first?.data?.first?.on?.on == true)
        #expect(parsed.first?.data?.first?.dimming?.brightness == 82.5)
    }

    @Test("CLIP v2 light & scene mapping never fabricates missing bridge state")
    func clipv2MappingDoesNotFabricateMissingFields() throws {
        // Light in color mode with null mirek and mirek_valid=false
        let colorLightJSON = """
        {
          "id": "light-1",
          "metadata": { "name": "Desk Strip" },
          "on": { "on": true },
          "dimming": { "brightness": 64.0 },
          "color": { "xy": { "x": 0.65, "y": 0.32 } },
          "color_temperature": { "mirek": null, "mirek_valid": false }
        }
        """
        let rawColorLight = try JSONDecoder().decode(CLIPv2Light.self, from: Data(colorLightJSON.utf8))
        let mappedColorLight = HueCLIPv2Client.mapLight(rawColorLight, bridgeId: "b1", isReachable: true)
        #expect(mappedColorLight.brightness == 64)
        #expect(mappedColorLight.supportsKelvin == true)
        #expect(mappedColorLight.kelvin == nil)
        #expect(mappedColorLight.hexColor != nil)

        // On/off smart plug with no dimming, color, or color_temperature
        let plugJSON = """
        {
          "id": "plug-1",
          "metadata": { "name": "Coffee Plug" },
          "on": { "on": false }
        }
        """
        let rawPlug = try JSONDecoder().decode(CLIPv2Light.self, from: Data(plugJSON.utf8))
        let mappedPlug = HueCLIPv2Client.mapLight(rawPlug, bridgeId: "b1", isReachable: true)
        #expect(mappedPlug.brightness == nil)
        #expect(mappedPlug.kelvin == nil)
        #expect(mappedPlug.hexColor == nil)

        // Static Hue scenes like Energize/Bright carry default speed: 0.5 with auto_dynamic: false — must NOT be treated as dynamic!
        let energizeJSON = """
        {
          "id": "sc-energize",
          "metadata": { "name": "Energize" },
          "group": { "rid": "room-a", "rtype": "room" },
          "speed": 0.5,
          "auto_dynamic": false,
          "palette": { "color": [], "dimming": [], "color_temperature": [{ "color_temperature": { "mirek": 156 }, "dimming": { "brightness": 100.0 } }] }
        }
        """
        let rawEnergize = try JSONDecoder().decode(CLIPv2Scene.self, from: Data(energizeJSON.utf8))
        let mappedEnergize = HueCLIPv2Client.mapScene(rawEnergize, bridgeId: "b1")
        #expect(mappedEnergize.isDynamic == false)
        #expect(mappedEnergize.dynamicSpeed == nil)
        #expect(mappedEnergize.brightness == 100)
        #expect(mappedEnergize.kelvin == ColorMath.kelvin(fromMirek: 156))

        // Scene with no palette, no brightness, no kelvin
        let sparseSceneJSON = """
        {
          "id": "sc-empty",
          "metadata": { "name": "Plain Scene" },
          "group": { "rid": "room-a", "rtype": "room" }
        }
        """
        let rawScene = try JSONDecoder().decode(CLIPv2Scene.self, from: Data(sparseSceneJSON.utf8))
        let mappedScene = HueCLIPv2Client.mapScene(rawScene, bridgeId: "b1")
        #expect(mappedScene.paletteHex.isEmpty)
        #expect(mappedScene.brightness == nil)
        #expect(mappedScene.kelvin == nil)
        #expect(mappedScene.dynamicSpeed == nil)
        #expect(mappedScene.roomId == "room-a")
    }

    @Test("Room scene lookup never leaks scenes belonging to other rooms")
    @MainActor
    func roomSceneScopingIsStrict() {
        let store = LumenStore(autoConnect: false)
        let roomA = HueRoom(id: "room-a", bridgeId: "b1", bridgeName: "Bridge", name: "Room A", isOn: true, lights: [])
        let roomB = HueRoom(id: "room-b", bridgeId: "b1", bridgeName: "Bridge", name: "Room B", isOn: true, lights: [])
        store.rooms = [roomA, roomB]
        store.scenes = [
            HueScene(id: "sc-a", bridgeId: "b1", roomId: "room-a", name: "Scene A", paletteHex: [])
        ]

        #expect(store.scenes(forRoom: roomA).map(\.id) == ["sc-a"])
        #expect(store.scenes(forRoom: roomB).isEmpty)
        #expect(!store.handleURL(URL(string: "lumen://scene?name=Scene%20A&room=Room%20B")!))
    }

    @Test("CLIP v2 response validation throws on 2xx JSON errors array and passes on empty errors")
    func clipv2ResponseValidationDetects2xxErrors() throws {
        let okBody = Data(#"{"data":[{"rid":"sc-1","rtype":"scene"}],"errors":[]}"#.utf8)
        try HueCLIPv2Client.validateCLIPv2Response(data: okBody, statusCode: 200)

        let errBody = Data(#"{"data":[],"errors":[{"description":"dynamic_palette not supported for scene"}]}"#.utf8)
        #expect(throws: HueClientError.self) {
            try HueCLIPv2Client.validateCLIPv2Response(data: errBody, statusCode: 200)
        }
        #expect(throws: HueClientError.self) {
            try HueCLIPv2Client.validateCLIPv2Response(data: errBody, statusCode: 207)
        }
    }

    @Test("Partial snapshot failure preserves previously loaded zones and scenes")
    @MainActor
    func partialSnapshotPreservesZonesAndScenes() {
        let store = LumenStore(autoConnect: false)
        let existingRoom = makeTestRoom()
        let existingZone = HueRoom(id: "z1", bridgeId: "b1", bridgeName: "Bridge", name: "Downstairs", isZone: true, isOn: true, lights: [])
        let existingScene = HueScene(id: "sc-1", bridgeId: "b1", roomId: "r1", name: "Warm", paletteHex: [])
        store.rooms = [existingRoom, existingZone]
        store.scenes = [existingScene]

        // Simulate /zone and /scene failing transiently (nil) while /room succeeds
        let partialSnap = BridgeSnapshotResult(rooms: [existingRoom], zones: nil, scenes: nil, accessories: nil, behaviors: nil, config: nil)
        store.mergeBridgeSnapshot(partialSnap, forBridgeId: "b1")

        #expect(store.rooms.contains(where: { $0.id == "z1" && $0.isZone }))
        #expect(store.scenes.map(\.id) == ["sc-1"])
    }

    @Test("SSE motion, temperature, and battery updates mutate accessory health live")
    @MainActor
    func sseAccessoryUpdatesLive() {
        let store = LumenStore(autoConnect: false)
        var acc = AccessoryHealth(
            id: "dev-1",
            bridgeId: "b1",
            bridgeName: "Bridge",
            name: "Entry Sensor",
            productName: "Hue motion sensor",
            detail: "Hue motion sensor · 20.0 °C · Idle",
            batteryPercent: 80,
            isReachable: true,
            temperatureC: 20.0,
            motionDetected: false,
            motionResourceId: "mot-1",
            temperatureResourceId: "tmp-1",
            powerResourceId: "pwr-1"
        )
        acc.rebuildDetail()
        store.accessories = [acc]

        let sseLine = """
        data: [{"id":"e2","type":"update","data":[
          {"id":"mot-1","type":"motion","motion":{"motion":true}},
          {"id":"tmp-1","type":"temperature","temperature":{"temperature":21.5}},
          {"id":"pwr-1","type":"device_power","power_state":{"battery_level":75}}
        ]}]
        """
        let events = HueCLIPv2Client.parseSSEDataLine(sseLine.replacingOccurrences(of: "\n", with: ""))
        store.applySSEEvents(events, bridgeId: "b1", bridgeName: "Bridge")

        #expect(store.accessories[0].motionDetected == true)
        #expect(store.accessories[0].temperatureC == 21.5)
        #expect(store.accessories[0].batteryPercent == 75)
        #expect(store.accessories[0].detail.contains("Motion active"))
        #expect(store.accessories[0].detail.contains("21.5 °C"))
    }

    @Test("Mixed SSE batch with string zigbee status and object scene status updates lights without dropping")
    @MainActor
    func mixedSSEBatchDoesNotDropLightUpdates() {
        let store = LumenStore(autoConnect: false)
        var room = makeTestRoom()
        room.isOn = false
        room.lights[0].isOn = false
        room.lights[0].brightness = 1
        room.lights[0].kelvin = 2717
        store.rooms = [room]
        store.scenes = [HueScene(id: "sc-energize", bridgeId: "b1", roomId: "r1", name: "Energize", paletteHex: [])]

        // Real Hue Bridge SSE batches combine zigbee_connectivity (string status), scene (object status), and light updates
        let mixedBatch = """
        data: [{"id":"evt-mix","type":"update","data":[
          {"id":"zig-1","type":"zigbee_connectivity","status":"connected"},
          {"id":"l1","type":"light","on":{"on":true},"dimming":{"brightness":100.0},"color_temperature":{"mirek":155,"mirek_valid":true},"color":{"xy":{"x":0.3136,"y":0.3295}}},
          {"id":"sc-energize","type":"scene","status":{"active":"static"}}
        ]}]
        """.replacingOccurrences(of: "\n", with: "")

        let parsed = HueCLIPv2Client.parseSSEDataLine(mixedBatch)
        #expect(parsed.count == 1)
        store.applySSEEvents(parsed, bridgeId: "b1", bridgeName: "Test Bridge")

        #expect(store.rooms[0].isOn == true)
        #expect(store.rooms[0].lights[0].isOn == true)
        #expect(store.rooms[0].lights[0].brightness == 100)
        #expect(store.rooms[0].lights[0].kelvin == ColorMath.kelvin(fromMirek: 155))
        #expect(store.rooms[0].activeSceneId == "sc-energize")

        // Verify D65 / Energize xy converts to crisp neutral white (not shifted)
        let rgb = RGBColor(hex: store.rooms[0].lights[0].hexColor ?? "")
        #expect((rgb?.r ?? 0) > 0.92)
        #expect((rgb?.g ?? 0) > 0.92)
        #expect((rgb?.b ?? 0) > 0.92)
    }

    @Test("Rich SSE updates sync color, kelvin, dimming, and scene active state live")
    @MainActor
    func richSSEUpdatesSyncLiveWithoutRefresh() throws {
        let store = LumenStore(autoConnect: false)
        store.rooms = [makeTestRoom()]
        store.scenes = [
            HueScene(id: "sc-1", bridgeId: "b1", roomId: "r1", name: "Warm", paletteHex: [])
        ]

        let sseLine = """
        data: [{"id":"e1","type":"update","data":[
          {"id":"l1","type":"light","on":{"on":true},"dimming":{"brightness":42.0},"color_temperature":{"mirek":370,"mirek_valid":true}},
          {"id":"sc-1","type":"scene","status":{"active":"static"}}
        ]}]
        """
        let events = HueCLIPv2Client.parseSSEDataLine(sseLine.replacingOccurrences(of: "\n", with: ""))
        #expect(events.count == 1)

        store.applySSEEvents(events, bridgeId: "b1", bridgeName: "Test Bridge")
        #expect(store.rooms[0].lights[0].brightness == 42)
        #expect(store.rooms[0].lights[0].kelvin == ColorMath.kelvin(fromMirek: 370))
        #expect(store.rooms[0].activeSceneId == "sc-1")
    }

    @Test("Local 0600 credentials file persists and deletes keys cleanly")
    func localCredentialsFilePersistence() throws {
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumen-creds-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        KeychainStore.saveToLocalFile(key: "secret-test-key", bridgeId: "BRIDGE123", fileURL: tmpFile)
        #expect(KeychainStore.loadFromLocalFile(bridgeId: "BRIDGE123", fileURL: tmpFile) == "secret-test-key")

        let attrs = try FileManager.default.attributesOfItem(atPath: tmpFile.path)
        let perms = attrs[.posixPermissions] as? Int
        #expect(perms == 0o600)

        KeychainStore.deleteFromLocalFile(bridgeId: "BRIDGE123", fileURL: tmpFile)
        #expect(KeychainStore.loadFromLocalFile(bridgeId: "BRIDGE123", fileURL: tmpFile) == nil)
    }

    @Test("Fresh store starts completely empty with zero placeholder data")
    @MainActor
    func freshStoreHasZeroPlaceholderData() {
        let store = LumenStore(autoConnect: false)
        #expect(store.rooms.isEmpty)
        #expect(store.scenes.isEmpty)
        #expect(store.accessories.isEmpty)
        #expect(store.bridgeBehaviors.isEmpty)
        #expect(store.events.isEmpty)
    }

    @Test("Camera On Air snapshots and restores exact prior room state when user rule exists")
    @MainActor
    func cameraOnAirSnapshotAndExactRestore() {
        let store = LumenStore(autoConnect: false)
        let original = makeTestRoom()
        store.rooms = [original]
        store.macAutomations = [
            AutomationRule(
                layer: .mac,
                name: "Camera Rule",
                isEnabled: true,
                trigger: MacTriggerType.cameraOnAir.rawValue,
                macTrigger: .cameraOnAir,
                targetRoomId: "r1",
                targetRoomName: "Room 1",
                actionType: .setBrightnessKelvin,
                brightness: 85,
                kelvin: 4200,
                restorePriorState: true
            )
        ]

        store.handleCameraStateChanged(true)
        #expect(store.isCameraOnAir)
        #expect(store.rooms[0].lights[0].brightness == 85)
        #expect(store.rooms[0].lights[0].kelvin == 4200)

        store.handleCameraStateChanged(false)
        #expect(!store.isCameraOnAir)
        #expect(store.rooms[0].lights == original.lights)
    }

    @Test("Gradient Studio, URL router & JSON Backup round-trip")
    @MainActor
    func gradientURLAndBackup() throws {
        let store = LumenStore(autoConnect: false)
        store.rooms = [makeTestRoom()]
        store.scenes = [
            HueScene(id: "s1", bridgeId: "b1", roomId: "r1", name: "Evening", isDynamic: false, brightness: 60, kelvin: 2700, paletteHex: ["#ff9e44"])
        ]

        store.addGradientStop(roomId: "r1", lightId: "l2")
        #expect(store.rooms[0].lights[1].gradientStops.count == 4)
        store.setGradientStop(roomId: "r1", lightId: "l2", index: 3, hex: "#123456")
        #expect(store.rooms[0].lights[1].gradientStops[3] == "#123456")
        store.removeGradientStop(roomId: "r1", lightId: "l2", index: 3)
        #expect(store.rooms[0].lights[1].gradientStops.count == 3)

        #expect(store.handleURL(URL(string: "lumen://scene?name=Evening&room=Room%201")!))
        #expect(store.rooms[0].activeSceneId == "s1")

        #expect(store.handleURL(URL(string: "lumen://all-off")!))
        #expect(store.activeRoomCount == 0)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumen-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = try #require(store.exportBackupJSON(to: tmpDir))
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(BridgeBackupSnapshot.self, from: data)
        #expect(decoded.rooms.count == 1)
        #expect(decoded.scenes.count == 1)
    }
}
