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

    @Test("CLIP v2 device mapping categorizes motion sensors, switches, plugs, and lights with full sensor telemetry")
    func clipv2DeviceMappingCoversAllDeviceTypes() throws {
        let sensorDevJSON = """
        {
          "id": "dev-mot-1",
          "metadata": { "name": "Hallway Eye", "archetype": "unknown_archetype" },
          "product_data": { "product_name": "Hue motion sensor", "model_id": "SML003", "software_version": "2.77.35" },
          "services": [
            { "rid": "mot-1", "rtype": "motion" },
            { "rid": "ll-1", "rtype": "light_level" },
            { "rid": "tmp-1", "rtype": "temperature" },
            { "rid": "pwr-1", "rtype": "device_power" }
          ]
        }
        """
        let motJSON = """
        {
          "id": "mot-1",
          "owner": { "rid": "dev-mot-1", "rtype": "device" },
          "enabled": true,
          "motion": { "motion": false },
          "sensitivity": { "status": "set", "sensitivity": 2, "sensitivity_max": 4 }
        }
        """
        let llJSON = """
        {
          "id": "ll-1",
          "owner": { "rid": "dev-mot-1", "rtype": "device" },
          "enabled": true,
          "light": { "light_level": 10001, "light_level_valid": true }
        }
        """
        let dev = try JSONDecoder().decode(CLIPv2Device.self, from: Data(sensorDevJSON.utf8))
        let mot = try JSONDecoder().decode(CLIPv2Motion.self, from: Data(motJSON.utf8))
        let ll = try JSONDecoder().decode(CLIPv2LightLevel.self, from: Data(llJSON.utf8))

        let mapped = HueCLIPv2Client.mapDevice(
            dev,
            bridgeId: "b1",
            bridgeName: "Main Bridge",
            power: nil,
            temp: nil,
            motion: mot,
            lightLevel: ll,
            light: nil,
            zigbeeStatus: "connected",
            roomId: nil,
            roomName: nil
        )
        #expect(mapped.category == .motionSensor)
        #expect(mapped.motionSensitivity == 2)
        #expect(mapped.motionSensitivityMax == 4)
        #expect(mapped.motionEnabled == true)
        #expect(mapped.lightLevel == 10001)
        #expect(abs((mapped.ambientLux ?? 0) - 10.0) < 0.01)

        let plugDevJSON = """
        {
          "id": "dev-plug-1",
          "metadata": { "name": "Desk Plug", "archetype": "plug" },
          "product_data": { "product_name": "Hue smart plug", "model_id": "LOM007", "software_version": "1.116.3" },
          "services": [{ "rid": "light-plug-1", "rtype": "light" }]
        }
        """
        let plugDev = try JSONDecoder().decode(CLIPv2Device.self, from: Data(plugDevJSON.utf8))
        let mappedPlug = HueCLIPv2Client.mapDevice(
            plugDev,
            bridgeId: "b1",
            bridgeName: "Main Bridge",
            power: nil,
            temp: nil,
            motion: nil,
            lightLevel: nil,
            light: nil,
            zigbeeStatus: "connected",
            roomId: "r1",
            roomName: "Living Room"
        )
        #expect(mappedPlug.category == .plug)
        #expect(mappedPlug.roomName == "Living Room")
    }

    @Test("BridgeAutomationConfigCodec round-trips real Hue Motion Sensor, Switch, Wake Up, and Go to Sleep configs")
    func bridgeAutomationConfigRoundTrips() throws {
        let motionJSON = """
        {
          "source": { "rid": "dev-mot-1", "rtype": "device" },
          "light_level": {
            "daylight": {
              "daylight_sensitivity": {
                "light_level_service": { "rid": "ll-1", "rtype": "light_level" },
                "settings": { "dark_threshold": 16000, "offset": 7000 }
              }
            }
          },
          "motion": {
            "motion_service": { "rid": "mot-1", "rtype": "motion" },
            "where": [{ "group": { "rid": "room-1", "rtype": "room" } }],
            "when": {
              "timeslots": [
                {
                  "start_time": { "time": { "hour": 8, "minute": 0 }, "type": "time" },
                  "on_motion": { "recall_single": [{ "action": { "recall": { "rid": "sc-1", "rtype": "scene" } } }] },
                  "on_no_motion": { "after": { "minutes": 10 }, "recall_single": [{ "action": "all_off" }] }
                }
              ]
            }
          }
        }
        """
        var decoded = try #require(BridgeAutomationConfigCodec.decodeMotionConfig(from: motionJSON))
        #expect(decoded.sourceDeviceId == "dev-mot-1")
        #expect(decoded.daylightEnabled == true)
        #expect(decoded.darkThreshold == 16000)
        #expect(decoded.timeslots.count == 1)
        #expect(decoded.timeslots[0].noMotionAfterMinutes == 10)
        #expect(decoded.timeslots[0].onMotionActions == [.scene(rid: "sc-1")])

        decoded.timeslots[0].noMotionAfterMinutes = 15
        decoded.daylightEnabled = false
        let reencoded = BridgeAutomationConfigCodec.encodeMotionConfig(decoded, mergingInto: motionJSON)
        let roundTripped = try #require(BridgeAutomationConfigCodec.decodeMotionConfig(from: reencoded))
        #expect(roundTripped.timeslots[0].noMotionAfterMinutes == 15)
        #expect(roundTripped.daylightEnabled == false)
        #expect(roundTripped.darkThreshold == 65534)

        // Wake Up round-trip
        let wakeCfg = WakeUpAutomationConfig(
            whereGroups: [HueGroupRef(rid: "room-1", rtype: "room")],
            hour: 7,
            minute: 30,
            recurrenceDays: [.monday, .wednesday, .friday],
            fadeInMinutes: 20,
            endBrightness: 80,
            style: "sunrise"
        )
        let wakeJSON = BridgeAutomationConfigCodec.encodeWakeUpConfig(wakeCfg)
        let wakeBack = try #require(BridgeAutomationConfigCodec.decodeWakeUpConfig(from: wakeJSON))
        #expect(wakeBack == wakeCfg)

        // Go to Sleep round-trip
        let gtsCfg = GoToSleepAutomationConfig(
            whereGroups: [HueGroupRef(rid: "room-1", rtype: "room")],
            hour: 23,
            minute: 0,
            recurrenceDays: [.monday, .tuesday],
            fadeOutMinutes: 30,
            endState: "turn_off",
            style: "sunset"
        )
        let gtsJSON = BridgeAutomationConfigCodec.encodeGoToSleepConfig(gtsCfg)
        let gtsBack = try #require(BridgeAutomationConfigCodec.decodeGoToSleepConfig(from: gtsJSON))
        #expect(gtsBack == gtsCfg)
    }

    @Test("SSE light_level, motion, and behavior_instance updates mutate store.devices and store.bridgeBehaviors live")
    @MainActor
    func sseDeviceAndBehaviorUpdatesLive() {
        let store = LumenStore(autoConnect: false)
        store.devices = [
            HueDevice(
                id: "dev-1",
                bridgeId: "b1",
                bridgeName: "Bridge",
                name: "Hallway Sensor",
                productName: "Hue motion sensor",
                category: .motionSensor,
                motionResourceId: "mot-1",
                motionEnabled: true,
                motionDetected: false,
                lightLevelResourceId: "ll-1",
                lightLevelEnabled: true,
                lightLevel: 100
            )
        ]
        store.bridgeBehaviors = [
            BridgeBehaviorInstance(
                id: "beh-1",
                bridgeId: "b1",
                bridgeName: "Bridge",
                name: "Hallway Sensor",
                scriptId: BridgeAutomationConfigCodec.hueAccessoriesScriptId,
                isEnabled: true,
                status: "running",
                kind: .motionSensor
            )
        ]

        let sseLine = """
        data: [{"id":"e3","type":"update","data":[
          {"id":"mot-1","type":"motion","enabled":false,"motion":{"motion":true}},
          {"id":"ll-1","type":"light_level","light":{"light_level":12345}},
          {"id":"beh-1","type":"behavior_instance","enabled":false,"status":"disabled","metadata":{"name":"Hallway Sensor Updated"},"configuration":{"source":{"rid":"dev-1","rtype":"device"},"motion":{"motion_service":{"rid":"mot-1","rtype":"motion"},"where":[{"group":{"rid":"room-2","rtype":"room"}}],"when":{"timeslots":[]}}}}
        ]}]
        """.replacingOccurrences(of: "\n", with: "")

        let events = HueCLIPv2Client.parseSSEDataLine(sseLine)
        store.applySSEEvents(events, bridgeId: "b1", bridgeName: "Bridge")

        #expect(store.devices[0].motionEnabled == false)
        #expect(store.devices[0].motionDetected == true)
        #expect(store.devices[0].lightLevel == 12345)
        #expect(store.bridgeBehaviors[0].isEnabled == false)
        #expect(store.bridgeBehaviors[0].name == "Hallway Sensor Updated")
        #expect(store.bridgeBehaviors[0].status == "disabled")
        #expect(store.bridgeBehaviors[0].targetRoomIds == ["room-2"])
    }

    @Test("Removing an earlier room retains each remaining room's exact automation action")
    func removingEarlierRoomRetainsRemainingRoomActions() {
        var motionCfg = MotionAutomationConfig(
            sourceDeviceId: "dev-1",
            motionServiceId: "mot-1",
            whereGroups: [HueGroupRef(rid: "room-a"), HueGroupRef(rid: "room-b")],
            timeslots: [
                MotionTimeslot(
                    startHour: 8,
                    startMinute: 0,
                    onMotionActions: [.scene(rid: "scene-a"), .lastOn],
                    hasNoMotionAction: true,
                    noMotionAfterMinutes: 10,
                    onNoMotionActions: [.doNothing, .allOff]
                )
            ]
        )
        // Remove room-a (first room); room-b must keep its .lastOn and .allOff actions!
        motionCfg.updateWhereGroups([HueGroupRef(rid: "room-b")])
        #expect(motionCfg.timeslots[0].onMotionActions == [.lastOn])
        #expect(motionCfg.timeslots[0].onNoMotionActions == [.allOff])

        var switchBtn = SwitchButtonConfig(
            id: "btn-1",
            whereGroups: [HueGroupRef(rid: "room-a"), HueGroupRef(rid: "room-b")],
            withOffEnabled: true,
            slots: [
                SwitchTimeslot(startHour: 7, startMinute: 0, actions: [.scene(rid: "scene-a"), .scene(rid: "scene-b")])
            ]
        )
        switchBtn.updateWhereGroups([HueGroupRef(rid: "room-b")])
        #expect(switchBtn.slots[0].actions == [.scene(rid: "scene-b")])
    }

    @Test("Countdown timer with selected scene and switch automation encode/decode cleanly")
    func timerSceneAndSwitchRoundTrip() throws {
        let timerCfg = TimerAutomationConfig(
            whereGroups: [HueGroupRef(rid: "room-1", rtype: "room")],
            durationMinutes: 25,
            actionMode: .scene,
            sceneId: "sc-relax"
        )
        let timerJSON = BridgeAutomationConfigCodec.encodeTimerConfig(timerCfg)
        let timerBack = try #require(BridgeAutomationConfigCodec.decodeTimerConfig(from: timerJSON))
        #expect(timerBack == timerCfg)

        let swCfg = SwitchAutomationConfig(
            deviceId: "dev-sw-1",
            modelId: "RDM001",
            buttons: [
                SwitchButtonConfig(
                    id: "btn-1",
                    whereGroups: [HueGroupRef(rid: "room-1", rtype: "room")],
                    withOffEnabled: true,
                    slots: [SwitchTimeslot(startHour: 7, startMinute: 0, actions: [.scene(rid: "sc-morning")])]
                )
            ]
        )
        let swJSON = BridgeAutomationConfigCodec.encodeSwitchConfig(swCfg)
        let swBack = try #require(BridgeAutomationConfigCodec.decodeSwitchConfig(from: swJSON))
        #expect(swBack.deviceId == "dev-sw-1")
        #expect(swBack.buttons.count == 1)
        #expect(swBack.buttons[0].slots[0].actions == [.scene(rid: "sc-morning")])
    }

    @Test("Motion config preserves sub-minute timeouts and nested custom keys; switch replacement removes old buttons")
    func motionPreservesSubMinuteAndNestedKeysAndSwitchRemovesOldButtons() throws {
        let rawMotionJSON = """
        {
          "source": { "rid": "dev-1", "rtype": "device" },
          "motion": {
            "custom_motion_flag": true,
            "motion_service": { "rid": "mot-1", "rtype": "motion", "custom_service_key": "svc-keep" },
            "where": [{ "group": { "rid": "room-1", "rtype": "room" } }],
            "when": {
              "custom_when_key": "keep-me",
              "timeslots": [
                {
                  "custom_slot_key": 42,
                  "start_time": { "time": { "hour": 8, "minute": 0, "custom_time_key": "tz" }, "type": "time" },
                  "on_motion": { "recall_single": [{ "action": { "recall": { "rid": "sc-1", "rtype": "scene", "custom_recall_key": "rec-1" }, "custom_inner_action_key": "in-1" }, "custom_action_key": "act-1" }] },
                  "on_no_motion": { "after": { "seconds": 90, "custom_after_key": "keep" }, "recall_single": [{ "action": "all_off", "custom_no_motion_key": "act-2" }] }
                }
              ]
            }
          }
        }
        """
        let decoded = try #require(BridgeAutomationConfigCodec.decodeMotionConfig(from: rawMotionJSON))
        #expect(decoded.timeslots[0].noMotionAfterSeconds == 90)

        let reencoded = BridgeAutomationConfigCodec.encodeMotionConfig(decoded, mergingInto: rawMotionJSON)
        let root = try #require(BridgeAutomationConfigCodec.parseJSONObject(reencoded))
        let motion = try #require(root["motion"] as? [String: Any])
        #expect(motion["custom_motion_flag"] as? Bool == true)
        let motionSvc = try #require(motion["motion_service"] as? [String: Any])
        #expect(motionSvc["custom_service_key"] as? String == "svc-keep")
        let when = try #require(motion["when"] as? [String: Any])
        #expect(when["custom_when_key"] as? String == "keep-me")
        let slots = try #require(when["timeslots"] as? [[String: Any]])
        #expect((slots[0]["custom_slot_key"] as? NSNumber)?.intValue == 42)
        let startTimeObj = ((slots[0]["start_time"] as? [String: Any])?["time"] as? [String: Any])
        #expect(startTimeObj?["custom_time_key"] as? String == "tz")
        let onMotionActions = try #require((slots[0]["on_motion"] as? [String: Any])?["recall_single"] as? [[String: Any]])
        #expect(onMotionActions[0]["custom_action_key"] as? String == "act-1")
        let innerAction = try #require(onMotionActions[0]["action"] as? [String: Any])
        #expect(innerAction["custom_inner_action_key"] as? String == "in-1")
        let innerRecall = try #require(innerAction["recall"] as? [String: Any])
        #expect(innerRecall["rid"] as? String == "sc-1")
        #expect(innerRecall["custom_recall_key"] as? String == "rec-1")
        let after = ((slots[0]["on_no_motion"] as? [String: Any])?["after"] as? [String: Any])
        #expect((after?["seconds"] as? NSNumber)?.intValue == 90)
        #expect(after?["custom_after_key"] as? String == "keep")
        let noMotionActions = try #require((slots[0]["on_no_motion"] as? [String: Any])?["recall_single"] as? [[String: Any]])
        #expect(noMotionActions[0]["custom_no_motion_key"] as? String == "act-2")

        // Schedule & Timer with .scene and nil sceneId must never silently turn into Turn On / Turn Off
        let emptySceneSchedule = ScheduleAutomationConfig(whereGroups: [HueGroupRef(rid: "room-1")], actionMode: .scene, sceneId: nil)
        let schedJSON = BridgeAutomationConfigCodec.encodeScheduleConfig(emptySceneSchedule)
        #expect(BridgeAutomationConfigCodec.hasEmptyRecallSceneId(in: schedJSON) == true)
        #expect(BridgeAutomationConfigCodec.decodeScheduleConfig(from: schedJSON)?.actionMode == .scene)

        let emptySceneTimer = TimerAutomationConfig(whereGroups: [HueGroupRef(rid: "room-1")], actionMode: .scene, sceneId: nil)
        let timerJSON = BridgeAutomationConfigCodec.encodeTimerConfig(emptySceneTimer)
        #expect(BridgeAutomationConfigCodec.hasEmptyRecallSceneId(in: timerJSON) == true)
        #expect(BridgeAutomationConfigCodec.decodeTimerConfig(from: timerJSON)?.actionMode == .scene)

        // Switching to a different switch must drop old button IDs
        let oldSwitchJSON = """
        {
          "device": { "rid": "old-sw", "rtype": "device" },
          "model_id": "RDM001",
          "buttons": {
            "old-btn-1": { "where": [{ "group": { "rid": "room-1", "rtype": "room" } }], "on_short_release": { "time_based_extended": { "slots": [], "with_off": { "enabled": true } } } }
          }
        }
        """
        let newSwitch = SwitchAutomationConfig(
            deviceId: "new-sw",
            modelId: "RWL022",
            buttons: [
                SwitchButtonConfig(id: "new-btn-1", whereGroups: [HueGroupRef(rid: "room-2")], withOffEnabled: true, slots: [SwitchTimeslot(startHour: 7, startMinute: 0, actions: [.lastOn])])
            ]
        )
        let encodedNewSwitch = BridgeAutomationConfigCodec.encodeSwitchConfig(newSwitch, mergingInto: oldSwitchJSON)
        let swRoot = try #require(BridgeAutomationConfigCodec.parseJSONObject(encodedNewSwitch))
        let buttons = try #require(swRoot["buttons"] as? [String: Any])
        #expect(buttons["old-btn-1"] == nil)
        #expect(buttons["new-btn-1"] != nil)
    }

    @Test("CLIP v2 scene mapping decodes per-light actions and buildScenePayload encodes create & update cleanly")
    func clipv2SceneActionsAndPayloadBuilder() throws {
        let sceneJSON = """
        {
          "id": "sc-42",
          "metadata": { "name": "Evening Studio" },
          "group": { "rid": "room-1", "rtype": "room" },
          "auto_dynamic": true,
          "speed": 0.65,
          "actions": [
            {
              "target": { "rid": "l1", "rtype": "light" },
              "action": {
                "on": { "on": true },
                "dimming": { "brightness": 80.0 },
                "color_temperature": { "mirek": 333, "mirek_valid": true }
              }
            },
            {
              "target": { "rid": "l2", "rtype": "light" },
              "action": {
                "on": { "on": false }
              }
            }
          ]
        }
        """
        let raw = try JSONDecoder().decode(CLIPv2Scene.self, from: Data(sceneJSON.utf8))
        let mapped = HueCLIPv2Client.mapScene(raw, bridgeId: "b1")
        #expect(mapped.name == "Evening Studio")
        #expect(mapped.isDynamic == true)
        #expect(mapped.dynamicSpeed == 0.65)
        #expect(mapped.actions.count == 2)
        #expect(mapped.actions[0].lightId == "l1")
        #expect(mapped.actions[0].isOn == true)
        #expect(mapped.actions[0].brightness == 80)
        #expect(mapped.actions[0].kelvin == ColorMath.kelvin(fromMirek: 333))
        #expect(mapped.actions[1].lightId == "l2")
        #expect(mapped.actions[1].isOn == false)

        // Build create payload (with group & dynamic palette)
        let createPayload = HueCLIPv2Client.buildScenePayload(
            name: "Aurora",
            group: (id: "room-1", isZone: false),
            actions: [
                HueSceneLightAction(lightId: "l1", isOn: true, brightness: 70, hexColor: "#4ecdc4"),
                HueSceneLightAction(lightId: "l2", isOn: false)
            ],
            isDynamic: true,
            speed: 0.4,
            paletteHex: ["#4ecdc4", "#7c8cff"]
        )
        #expect((createPayload["metadata"] as? [String: Any])?["name"] as? String == "Aurora")
        #expect((createPayload["group"] as? [String: Any])?["rid"] as? String == "room-1")
        #expect(createPayload["auto_dynamic"] as? Bool == true)
        #expect((createPayload["actions"] as? [[String: Any]])?.count == 2)
        let palette = try #require(createPayload["palette"] as? [String: Any])
        #expect((palette["color"] as? [[String: Any]])?.count == 2)

        // Build update payload (no group field, nil actions & palette omits them to preserve bridge state)
        let nameOnlyPayload = HueCLIPv2Client.buildScenePayload(
            name: "Aurora Renamed",
            group: nil,
            actions: nil,
            isDynamic: true,
            speed: 0.72,
            paletteHex: nil
        )
        #expect(nameOnlyPayload["group"] == nil)
        #expect(nameOnlyPayload["actions"] == nil)
        #expect(nameOnlyPayload["palette"] == nil)
        #expect((nameOnlyPayload["metadata"] as? [String: Any])?["name"] as? String == "Aurora Renamed")
        #expect(nameOnlyPayload["speed"] as? Double == 0.72)

        // Structured palette preserves per-entry brightness and color_temperature entries
        let structuredPalette = HueScenePalette(
            colors: [
                HueScenePalette.ColorEntry(hex: "#4ecdc4", brightness: 35.0),
                HueScenePalette.ColorEntry(hex: "#7c8cff", brightness: 90.0)
            ],
            colorTemperatures: [
                HueScenePalette.ColorTemperatureEntry(mirek: 333, brightness: 60.0)
            ],
            dimming: [70.0]
        )
        let structuredPayload = HueCLIPv2Client.buildScenePayload(
            name: "Mixed Palette",
            group: nil,
            actions: nil,
            isDynamic: true,
            speed: 0.5,
            structuredPalette: structuredPalette
        )
        let encodedPalette = try #require(structuredPayload["palette"] as? [String: Any])
        let encodedColors = try #require(encodedPalette["color"] as? [[String: Any]])
        let encodedCTs = try #require(encodedPalette["color_temperature"] as? [[String: Any]])
        #expect(encodedColors.count == 2)
        #expect((encodedColors[0]["dimming"] as? [String: Any])?["brightness"] as? Double == 35.0)
        #expect((encodedColors[1]["dimming"] as? [String: Any])?["brightness"] as? Double == 90.0)
        #expect(encodedCTs.count == 1)
        #expect((encodedCTs[0]["color_temperature"] as? [String: Any])?["mirek"] as? Int == 333)
        #expect((encodedCTs[0]["dimming"] as? [String: Any])?["brightness"] as? Double == 60.0)

        // Exact bridge xy coordinates are preserved for untouched swatches when another swatch is edited
        let paletteSceneJSON = """
        {
          "id": "sc-pal",
          "metadata": { "name": "Pastel" },
          "group": { "rid": "room-1", "rtype": "room" },
          "auto_dynamic": true,
          "speed": 0.5,
          "palette": {
            "color": [
              { "color": { "xy": { "x": 0.3127, "y": 0.3290 } }, "dimming": { "brightness": 80.0 } },
              { "color": { "xy": { "x": 0.6500, "y": 0.3200 } }, "dimming": { "brightness": 55.0 } }
            ],
            "color_temperature": [],
            "dimming": [{ "brightness": 80.0 }]
          }
        }
        """
        let rawPaletteScene = try JSONDecoder().decode(CLIPv2Scene.self, from: Data(paletteSceneJSON.utf8))
        let mappedPaletteScene = HueCLIPv2Client.mapScene(rawPaletteScene, bridgeId: "b1")
        var editedPalette = try #require(mappedPaletteScene.palette)
        // Edit only the second swatch (clearing its cached xy)
        editedPalette.colors[1].hex = "#4ecdc4"
        editedPalette.colors[1].xy = nil

        let reencoded = HueCLIPv2Client.buildScenePayload(
            name: "Pastel",
            group: nil,
            actions: nil,
            isDynamic: true,
            speed: 0.5,
            structuredPalette: editedPalette
        )
        let reencodedPalette = try #require(reencoded["palette"] as? [String: Any])
        let reencodedColors = try #require(reencodedPalette["color"] as? [[String: Any]])
        let untouchedXY = try #require((reencodedColors[0]["color"] as? [String: Any])?["xy"] as? [String: Any])
        #expect(untouchedXY["x"] as? Double == 0.3127)
        #expect(untouchedXY["y"] as? Double == 0.3290)
        #expect((reencodedColors[0]["dimming"] as? [String: Any])?["brightness"] as? Double == 80.0)
        #expect((reencodedColors[1]["dimming"] as? [String: Any])?["brightness"] as? Double == 55.0)
    }

    @Test("Scene management: partial edit preservation, per-scene speed, gradient preview clearing, and delete error handling")
    @MainActor
    func sceneManagementStoreOperations() async throws {
        // Legacy HueScene JSON without `actions` key decodes cleanly
        let legacyJSON = """
        {"id":"sc-old","bridgeId":"b1","roomId":"r1","name":"Warm","isDynamic":false,"paletteHex":["#ffd18c"]}
        """
        let decodedLegacy = try JSONDecoder().decode(HueScene.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.actions.isEmpty)

        let store = LumenStore(autoConnect: false)
        var room = makeTestRoom()
        room.activeSceneId = "sc-1"
        store.rooms = [room]
        store.dynamicSpeed = 0.55

        let originalAction = HueSceneLightAction(lightId: "l1", isOn: true, brightness: 85, kelvin: 3000)
        store.scenes = [
            HueScene(id: "sc-1", bridgeId: "b1", roomId: "r1", name: "Bright", isDynamic: true, dynamicSpeed: 0.82, brightness: 85, kelvin: 3000, paletteHex: ["#fff4e0"], actions: [originalAction]),
            HueScene(id: "sc-2", bridgeId: "b1", roomId: "r1", name: "Relax", isDynamic: true, dynamicSpeed: nil, brightness: 45, kelvin: 2200, paletteHex: ["#ff9f43"]),
            HueScene(id: "sc-3", bridgeId: "b1", roomId: "r1", name: "Focus", brightness: 90, kelvin: 5000, paletteHex: ["#d6e8ff"])
        ]

        // Per-scene dynamic speed takes precedence over global dynamicSpeed
        #expect(store.effectiveDynamicSpeed(for: store.scenes[0]) == 0.82)
        #expect(store.effectiveDynamicSpeed(for: store.scenes[1]) == 0.55)
        #expect(store.effectiveDynamicSpeed(for: store.scenes[2]) == nil)

        // Name-only edit (actions: nil, paletteHex: nil) preserves partial scene actions & palette untouched
        store.updateScene(
            sceneId: "sc-1",
            name: "Bright Renamed",
            actions: nil,
            isDynamic: true,
            speed: 0.9,
            paletteHex: nil
        )
        let renamed = try #require(store.scenes.first(where: { $0.id == "sc-1" }))
        #expect(renamed.name == "Bright Renamed")
        #expect(renamed.dynamicSpeed == 0.9)
        #expect(renamed.actions == [originalAction])
        #expect(renamed.paletteHex == ["#fff4e0"])

        // Full edit updates actions and palette
        let editedActions = [
            HueSceneLightAction(lightId: "l1", isOn: true, brightness: 60, hexColor: "#4ecdc4"),
            HueSceneLightAction(lightId: "l2", isOn: true, brightness: 75, hexColor: "#ff6b6b"), // solid color on gradient strip
            HueSceneLightAction(lightId: "l3", isOn: true, brightness: 40, kelvin: 2700)
        ]
        store.updateScene(
            sceneId: "sc-1",
            name: "Night Teal",
            actions: editedActions,
            isDynamic: true,
            speed: 0.75,
            paletteHex: ["#4ecdc4", "#ffd18c"]
        )
        let updated = try #require(store.scenes.first(where: { $0.id == "sc-1" }))
        #expect(updated.name == "Night Teal")
        #expect(updated.brightness == 58)
        #expect(updated.actions.count == 3)
        #expect(updated.paletteHex == ["#4ecdc4", "#ffd18c"])

        // Live preview updates room light states AND clears stale gradientStops when a gradient light switches to solid color
        #expect(!store.rooms[0].lights[1].gradientStops.isEmpty)
        store.previewSceneDraft(roomId: "r1", actions: editedActions)
        #expect(store.rooms[0].lights[0].hexColor == "#4ecdc4")
        #expect(store.rooms[0].lights[0].brightness == 60)
        #expect(store.rooms[0].lights[1].hexColor == "#ff6b6b")
        #expect(store.rooms[0].lights[1].gradientStops.isEmpty)
        #expect(store.rooms[0].lights[2].kelvin == 2700)

        // When a paired bridge record exists without an application key, deleteScenesAsync fails cleanly and keeps scenes intact
        store.bridges = [HueBridgeConfig(id: "b1", name: "Unpaired Bridge", ipAddress: "192.168.1.99", model: .bridgeV2, status: .pairing)]
        let unpairedResult = await store.deleteScenesAsync(["sc-1", "sc-2"])
        #expect(unpairedResult.deleted == 0)
        #expect(unpairedResult.failed == 2)
        #expect(store.scenes.count == 3)
        #expect(store.rooms[0].activeSceneId == "sc-1")
        #expect(store.statusToast?.contains("Unpaired Bridge is not paired") == true)

        // When no bridge record exists at all, deleteScenesAsync must NOT falsely report success or delete locally
        store.bridges = []
        let missingBridgeResult = await store.deleteScenesAsync(["sc-1"])
        #expect(missingBridgeResult.deleted == 0)
        #expect(missingBridgeResult.failed == 1)
        #expect(store.scenes.count == 3)
        #expect(store.rooms[0].activeSceneId == "sc-1")
        #expect(store.statusToast?.contains("Bridge unavailable") == true)

        // Mixed deletion (1 succeeds, 1 fails) removes only succeeded scene and reports failure reason
        struct TestDeleteError: LocalizedError {
            let message: String
            var errorDescription: String? { message }
        }
        let mixedResult = await store.deleteScenesAsync(["sc-1", "sc-2"]) { scene in
            if scene.id == "sc-2" {
                throw TestDeleteError(message: "Bridge busy")
            }
        }
        #expect(mixedResult.deleted == 1)
        #expect(mixedResult.failed == 1)
        #expect(store.scenes.count == 2)
        #expect(store.rooms[0].activeSceneId == nil)
        #expect(store.statusToast?.contains("Bridge busy") == true)

        // Multiple failures retain all distinct error reasons
        let multiFailResult = await store.deleteScenesAsync(["sc-2", "sc-3"]) { scene in
            throw TestDeleteError(message: scene.id == "sc-2" ? "Timeout" : "Forbidden")
        }
        #expect(multiFailResult.deleted == 0)
        #expect(multiFailResult.failed == 2)
        #expect(store.scenes.count == 2)
        #expect(store.statusToast?.contains("Timeout") == true)
        #expect(store.statusToast?.contains("Forbidden") == true)

        // Confirmed bridge bulk delete removes all remaining selected scenes
        let bulkResult = await store.deleteScenesAsync(["sc-2", "sc-3"]) { _ in }
        #expect(bulkResult.deleted == 2)
        #expect(bulkResult.failed == 0)
        #expect(store.scenes.isEmpty)
    }
}
