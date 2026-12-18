import Foundation

// MARK: - Shared Building Blocks for Bridge Automations

public struct HueGroupRef: Codable, Sendable, Equatable, Hashable {
    public var rid: String
    public var rtype: String // "room" or "zone"

    public init(rid: String, rtype: String = "room") {
        self.rid = rid
        self.rtype = rtype
    }
}

public enum HueBehaviorAction: Codable, Sendable, Equatable {
    case scene(rid: String)
    case lastOn
    case allOff
    case doNothing

    public var label: String {
        switch self {
        case .scene: return "Scene"
        case .lastOn: return "Last On State"
        case .allOff: return "Turn Off"
        case .doNothing: return "Do Nothing"
        }
    }

    public func toCLIPv2Dict() -> [String: Any] {
        switch self {
        case let .scene(rid):
            return ["action": ["recall": ["rid": rid, "rtype": "scene"]]]
        case .lastOn:
            return ["action": "last_on"]
        case .allOff:
            return ["action": "all_off"]
        case .doNothing:
            return ["action": "do_nothing"]
        }
    }

    public static func fromCLIPv2Dict(_ dict: [String: Any]) -> HueBehaviorAction {
        if let str = dict["action"] as? String {
            switch str {
            case "last_on": return .lastOn
            case "all_off": return .allOff
            case "do_nothing": return .doNothing
            default: return .doNothing
            }
        }
        if let actObj = dict["action"] as? [String: Any],
           let recall = actObj["recall"] as? [String: Any],
           let rid = recall["rid"] as? String {
            return .scene(rid: rid)
        }
        return .doNothing
    }
}

public enum HueWeekday: String, Codable, Sendable, CaseIterable, Identifiable {
    case monday, tuesday, wednesday, thursday, friday, saturday, sunday
    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .monday: return "Mon"
        case .tuesday: return "Tue"
        case .wednesday: return "Wed"
        case .thursday: return "Thu"
        case .friday: return "Fri"
        case .saturday: return "Sat"
        case .sunday: return "Sun"
        }
    }
}

// MARK: - 1. Motion Sensor Automation Config

public struct MotionTimeslot: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var startHour: Int
    public var startMinute: Int
    /// Parallel to `MotionAutomationConfig.whereGroups`.
    public var onMotionActions: [HueBehaviorAction]
    public var hasNoMotionAction: Bool
    /// Exact timeout in seconds (preserves sub-minute durations like 90s losslessly).
    public var noMotionAfterSeconds: Int
    /// Parallel to `MotionAutomationConfig.whereGroups`.
    public var onNoMotionActions: [HueBehaviorAction]

    public var noMotionAfterMinutes: Int {
        get { max(1, noMotionAfterSeconds / 60) }
        set { noMotionAfterSeconds = max(1, newValue) * 60 }
    }

    public init(
        id: String = UUID().uuidString,
        startHour: Int = 8,
        startMinute: Int = 0,
        onMotionActions: [HueBehaviorAction] = [.lastOn],
        hasNoMotionAction: Bool = true,
        noMotionAfterMinutes: Int = 10,
        noMotionAfterSeconds: Int? = nil,
        onNoMotionActions: [HueBehaviorAction] = [.allOff]
    ) {
        self.id = id
        self.startHour = max(0, min(23, startHour))
        self.startMinute = max(0, min(59, startMinute))
        self.onMotionActions = onMotionActions
        self.hasNoMotionAction = hasNoMotionAction
        if let secs = noMotionAfterSeconds {
            self.noMotionAfterSeconds = max(1, secs)
        } else {
            self.noMotionAfterSeconds = max(1, noMotionAfterMinutes) * 60
        }
        self.onNoMotionActions = onNoMotionActions
    }

    public var formattedStartTime: String {
        String(format: "%02d:%02d", startHour, startMinute)
    }
}

public struct MotionAutomationConfig: Codable, Sendable, Equatable {
    public var sourceDeviceId: String
    public var motionServiceId: String
    public var lightLevelServiceId: String?
    public var daylightEnabled: Bool
    /// 0...65534 (65534 = always trigger regardless of ambient light).
    public var darkThreshold: Int
    public var daylightOffset: Int
    public var whereGroups: [HueGroupRef]
    public var timeslots: [MotionTimeslot]

    public init(
        sourceDeviceId: String,
        motionServiceId: String,
        lightLevelServiceId: String? = nil,
        daylightEnabled: Bool = true,
        darkThreshold: Int = 16000,
        daylightOffset: Int = 7000,
        whereGroups: [HueGroupRef] = [],
        timeslots: [MotionTimeslot] = [
            MotionTimeslot(startHour: 8, startMinute: 0, onMotionActions: [.lastOn], hasNoMotionAction: true, noMotionAfterMinutes: 10, onNoMotionActions: [.allOff]),
            MotionTimeslot(startHour: 23, startMinute: 0, onMotionActions: [.lastOn], hasNoMotionAction: true, noMotionAfterMinutes: 5, onNoMotionActions: [.allOff])
        ]
    ) {
        self.sourceDeviceId = sourceDeviceId
        self.motionServiceId = motionServiceId
        self.lightLevelServiceId = lightLevelServiceId
        self.daylightEnabled = daylightEnabled
        self.darkThreshold = max(0, min(65534, darkThreshold))
        self.daylightOffset = max(0, daylightOffset)
        self.whereGroups = whereGroups
        self.timeslots = timeslots
    }

    public mutating func updateWhereGroups(_ newGroups: [HueGroupRef]) {
        let oldGroups = whereGroups
        whereGroups = newGroups
        guard !newGroups.isEmpty else { return }

        for idx in timeslots.indices {
            var motionByRid: [String: HueBehaviorAction] = [:]
            var noMotionByRid: [String: HueBehaviorAction] = [:]
            for (gIdx, grp) in oldGroups.enumerated() {
                if gIdx < timeslots[idx].onMotionActions.count {
                    motionByRid[grp.rid] = timeslots[idx].onMotionActions[gIdx]
                }
                if gIdx < timeslots[idx].onNoMotionActions.count {
                    noMotionByRid[grp.rid] = timeslots[idx].onNoMotionActions[gIdx]
                }
            }
            timeslots[idx].onMotionActions = newGroups.map { motionByRid[$0.rid] ?? .lastOn }
            timeslots[idx].onNoMotionActions = newGroups.map { noMotionByRid[$0.rid] ?? .allOff }
        }
    }

    public mutating func alignActionsToGroupCount() {
        let count = max(1, whereGroups.count)
        for idx in timeslots.indices {
            while timeslots[idx].onMotionActions.count < count {
                timeslots[idx].onMotionActions.append(.lastOn)
            }
            if timeslots[idx].onMotionActions.count > count {
                timeslots[idx].onMotionActions = Array(timeslots[idx].onMotionActions.prefix(count))
            }
            while timeslots[idx].onNoMotionActions.count < count {
                timeslots[idx].onNoMotionActions.append(.allOff)
            }
            if timeslots[idx].onNoMotionActions.count > count {
                timeslots[idx].onNoMotionActions = Array(timeslots[idx].onNoMotionActions.prefix(count))
            }
        }
    }
}

// MARK: - 2. Switch / Button Automation Config

public struct SwitchTimeslot: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var startHour: Int
    public var startMinute: Int
    public var actions: [HueBehaviorAction]

    public init(
        id: String = UUID().uuidString,
        startHour: Int = 7,
        startMinute: Int = 0,
        actions: [HueBehaviorAction] = [.lastOn]
    ) {
        self.id = id
        self.startHour = max(0, min(23, startHour))
        self.startMinute = max(0, min(59, startMinute))
        self.actions = actions
    }
}

public struct SwitchButtonConfig: Identifiable, Codable, Sendable, Equatable {
    public var id: String // button resource ID
    public var whereGroups: [HueGroupRef]
    public var withOffEnabled: Bool
    public var slots: [SwitchTimeslot]

    public init(
        id: String,
        whereGroups: [HueGroupRef] = [],
        withOffEnabled: Bool = true,
        slots: [SwitchTimeslot] = []
    ) {
        self.id = id
        self.whereGroups = whereGroups
        self.withOffEnabled = withOffEnabled
        self.slots = slots
    }

    public mutating func updateWhereGroups(_ newGroups: [HueGroupRef]) {
        let oldGroups = whereGroups
        whereGroups = newGroups
        guard !newGroups.isEmpty else { return }

        for idx in slots.indices {
            var actionsByRid: [String: HueBehaviorAction] = [:]
            for (gIdx, grp) in oldGroups.enumerated() {
                if gIdx < slots[idx].actions.count {
                    actionsByRid[grp.rid] = slots[idx].actions[gIdx]
                }
            }
            slots[idx].actions = newGroups.map { actionsByRid[$0.rid] ?? .lastOn }
        }
    }

    public mutating func alignActionsToGroupCount() {
        let count = max(1, whereGroups.count)
        for idx in slots.indices {
            while slots[idx].actions.count < count {
                slots[idx].actions.append(.lastOn)
            }
            if slots[idx].actions.count > count {
                slots[idx].actions = Array(slots[idx].actions.prefix(count))
            }
        }
    }
}

public struct SwitchAutomationConfig: Codable, Sendable, Equatable {
    public var deviceId: String
    public var modelId: String
    public var buttons: [SwitchButtonConfig]

    public init(deviceId: String, modelId: String = "", buttons: [SwitchButtonConfig] = []) {
        self.deviceId = deviceId
        self.modelId = modelId
        self.buttons = buttons
    }
}

// MARK: - 3. Wake Up Routine Config

public struct WakeUpAutomationConfig: Codable, Sendable, Equatable {
    public var whereGroups: [HueGroupRef]
    public var hour: Int
    public var minute: Int
    public var recurrenceDays: [HueWeekday]
    public var fadeInMinutes: Int
    public var endBrightness: Double
    public var style: String // "sunrise", "basic"

    public init(
        whereGroups: [HueGroupRef] = [],
        hour: Int = 7,
        minute: Int = 30,
        recurrenceDays: [HueWeekday] = [.monday, .tuesday, .wednesday, .thursday, .friday],
        fadeInMinutes: Int = 30,
        endBrightness: Double = 100,
        style: String = "sunrise"
    ) {
        self.whereGroups = whereGroups
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
        self.recurrenceDays = recurrenceDays
        self.fadeInMinutes = max(1, min(60, fadeInMinutes))
        self.endBrightness = max(1, min(100, endBrightness))
        self.style = style
    }
}

// MARK: - 4. Go to Sleep Routine Config

public struct GoToSleepAutomationConfig: Codable, Sendable, Equatable {
    public var whereGroups: [HueGroupRef]
    public var hour: Int
    public var minute: Int
    public var recurrenceDays: [HueWeekday]
    public var fadeOutMinutes: Int
    public var endState: String // "turn_off", "dim_to_min", "do_nothing"
    public var style: String // "sunset", "dim_to_off"

    public init(
        whereGroups: [HueGroupRef] = [],
        hour: Int = 23,
        minute: Int = 0,
        recurrenceDays: [HueWeekday] = [.monday, .tuesday, .wednesday, .thursday, .friday],
        fadeOutMinutes: Int = 30,
        endState: String = "turn_off",
        style: String = "sunset"
    ) {
        self.whereGroups = whereGroups
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
        self.recurrenceDays = recurrenceDays
        self.fadeOutMinutes = max(1, min(60, fadeOutMinutes))
        self.endState = endState
        self.style = style
    }
}

// MARK: - 5. Schedule Automation Config

public enum ScheduleActionMode: String, Codable, Sendable, CaseIterable {
    case turnOn = "Turn On"
    case turnOff = "Turn Off"
    case scene = "Activate Scene"
}

public struct ScheduleAutomationConfig: Codable, Sendable, Equatable {
    public var whereGroups: [HueGroupRef]
    public var hour: Int
    public var minute: Int
    public var recurrenceDays: [HueWeekday]
    public var actionMode: ScheduleActionMode
    public var sceneId: String?

    public init(
        whereGroups: [HueGroupRef] = [],
        hour: Int = 18,
        minute: Int = 0,
        recurrenceDays: [HueWeekday] = HueWeekday.allCases,
        actionMode: ScheduleActionMode = .turnOn,
        sceneId: String? = nil
    ) {
        self.whereGroups = whereGroups
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
        self.recurrenceDays = recurrenceDays
        self.actionMode = actionMode
        self.sceneId = sceneId
    }
}

// MARK: - 6. Countdown Timer Config

public struct TimerAutomationConfig: Codable, Sendable, Equatable {
    public var whereGroups: [HueGroupRef]
    public var durationMinutes: Int
    public var actionMode: ScheduleActionMode
    public var sceneId: String?

    public init(
        whereGroups: [HueGroupRef] = [],
        durationMinutes: Int = 15,
        actionMode: ScheduleActionMode = .turnOff,
        sceneId: String? = nil
    ) {
        self.whereGroups = whereGroups
        self.durationMinutes = max(1, min(1440, durationMinutes))
        self.actionMode = actionMode
        self.sceneId = sceneId
    }
}

// MARK: - Codec & Classifier

public enum BridgeAutomationConfigCodec {
    // Well-known Hue CLIP v2 behavior_script IDs
    public static let hueAccessoriesScriptId = "67d9395b-4403-42cc-b5f0-740b699d67c6"
    public static let wakeUpScriptId = "ff8957e3-2eb9-4699-a0c8-ad2cb3ede704"
    public static let goToSleepScriptId = "7e571ac6-f363-42e1-809a-4cbf6523ed72"
    public static let scheduleScriptId = "7238c707-8693-4f19-9095-ccdc1444d228"
    public static let timerScriptId = "e73bc72d-96b1-46f8-aa57-729861f80c78"

    public static func prettyJSON(from object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8)
        else { return "{}" }
        return str
    }

    public static func parseJSONObject(_ json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return obj
    }

    public static func classify(
        scriptId: String,
        scriptName: String,
        config: [String: Any]
    ) -> BridgeAutomationKind {
        if config["motion"] != nil { return .motionSensor }
        if config["buttons"] != nil { return .switchButton }
        if scriptId == wakeUpScriptId || scriptName.localizedCaseInsensitiveContains("wake up") { return .wakeUp }
        if scriptId == goToSleepScriptId || scriptName.localizedCaseInsensitiveContains("go to sleep") { return .goToSleep }
        if scriptId == scheduleScriptId || scriptName.localizedCaseInsensitiveContains("schedule") { return .schedule }
        if scriptId == timerScriptId || scriptName.localizedCaseInsensitiveContains("timer") { return .timer }
        return .other
    }

    public static func extractSourceDeviceId(config: [String: Any], dependees: [[String: Any]]? = nil) -> String? {
        if let src = config["source"] as? [String: Any], let rid = src["rid"] as? String {
            return rid
        }
        if let dev = config["device"] as? [String: Any], let rid = dev["rid"] as? String {
            return rid
        }
        if let deps = dependees {
            for dep in deps {
                if let target = dep["target"] as? [String: Any],
                   (target["rtype"] as? String) == "device",
                   let rid = target["rid"] as? String {
                    return rid
                }
            }
        }
        return nil
    }

    public static func extractTargetRoomIds(config: [String: Any]) -> [String] {
        var ids: [String] = []
        func collect(from whereArray: Any?) {
            guard let arr = whereArray as? [[String: Any]] else { return }
            for entry in arr {
                if let grp = entry["group"] as? [String: Any], let rid = grp["rid"] as? String {
                    if !ids.contains(rid) { ids.append(rid) }
                }
            }
        }
        collect(from: config["where"])
        if let motion = config["motion"] as? [String: Any] {
            collect(from: motion["where"])
        }
        if let buttons = config["buttons"] as? [String: Any] {
            for (_, val) in buttons {
                if let bDict = val as? [String: Any] {
                    collect(from: bDict["where"])
                }
            }
        }
        return ids
    }

    // MARK: - Motion Sensor Decode / Encode

    public static func decodeMotionConfig(from json: String) -> MotionAutomationConfig? {
        guard let root = parseJSONObject(json),
              let motion = root["motion"] as? [String: Any],
              let motionSvc = motion["motion_service"] as? [String: Any],
              let motionSvcId = motionSvc["rid"] as? String
        else { return nil }

        let sourceId = (root["source"] as? [String: Any])?["rid"] as? String ?? ""
        let groups = parseWhereGroups(motion["where"])

        var llServiceId: String? = nil
        var daylightEnabled = false
        var darkThreshold = 65534
        var daylightOffset = 7000

        if let ll = root["light_level"] as? [String: Any],
           let daylight = ll["daylight"] as? [String: Any],
           let sens = daylight["daylight_sensitivity"] as? [String: Any] {
            llServiceId = (sens["light_level_service"] as? [String: Any])?["rid"] as? String
            if let settings = sens["settings"] as? [String: Any] {
                darkThreshold = (settings["dark_threshold"] as? NSNumber)?.intValue ?? 65534
                daylightOffset = (settings["offset"] as? NSNumber)?.intValue ?? 7000
                daylightEnabled = darkThreshold < 65534
            }
        }

        var slots: [MotionTimeslot] = []
        if let when = motion["when"] as? [String: Any],
           let rawSlots = when["timeslots"] as? [[String: Any]] {
            for slot in rawSlots {
                let startTimeObj = (slot["start_time"] as? [String: Any])?["time"] as? [String: Any]
                let hour = (startTimeObj?["hour"] as? NSNumber)?.intValue ?? 8
                let minute = (startTimeObj?["minute"] as? NSNumber)?.intValue ?? 0

                let onMotionRaw = (slot["on_motion"] as? [String: Any])?["recall_single"] as? [[String: Any]] ?? []
                let onMotionActions = onMotionRaw.map { HueBehaviorAction.fromCLIPv2Dict($0) }

                let noMotionObj = slot["on_no_motion"] as? [String: Any]
                let hasNoMotion = noMotionObj != nil
                var afterSeconds = 600
                if let after = noMotionObj?["after"] as? [String: Any] {
                    if let h = (after["hours"] as? NSNumber)?.intValue {
                        afterSeconds = max(1, h * 3600)
                    } else if let m = (after["minutes"] as? NSNumber)?.intValue {
                        afterSeconds = max(1, m * 60)
                    } else if let s = (after["seconds"] as? NSNumber)?.intValue {
                        afterSeconds = max(1, s)
                    }
                }
                let onNoMotionRaw = noMotionObj?["recall_single"] as? [[String: Any]] ?? []
                let onNoMotionActions = onNoMotionRaw.map { HueBehaviorAction.fromCLIPv2Dict($0) }

                slots.append(MotionTimeslot(
                    startHour: hour,
                    startMinute: minute,
                    onMotionActions: onMotionActions.isEmpty ? Array(repeating: .lastOn, count: max(1, groups.count)) : onMotionActions,
                    hasNoMotionAction: hasNoMotion,
                    noMotionAfterSeconds: afterSeconds,
                    onNoMotionActions: onNoMotionActions.isEmpty ? Array(repeating: .allOff, count: max(1, groups.count)) : onNoMotionActions
                ))
            }
        }

        var cfg = MotionAutomationConfig(
            sourceDeviceId: sourceId,
            motionServiceId: motionSvcId,
            lightLevelServiceId: llServiceId,
            daylightEnabled: daylightEnabled,
            darkThreshold: darkThreshold,
            daylightOffset: daylightOffset,
            whereGroups: groups,
            timeslots: slots
        )
        cfg.alignActionsToGroupCount()
        return cfg
    }

    public static func encodeMotionConfig(_ cfg: MotionAutomationConfig, mergingInto existingJSON: String? = nil) -> String {
        var root = existingJSON.flatMap { parseJSONObject($0) } ?? [:]
        var copy = cfg
        copy.alignActionsToGroupCount()

        if !copy.sourceDeviceId.isEmpty {
            var srcDict = (root["source"] as? [String: Any]) ?? [:]
            srcDict["rid"] = copy.sourceDeviceId
            srcDict["rtype"] = "device"
            root["source"] = srcDict
        }

        if let llId = copy.lightLevelServiceId, !llId.isEmpty {
            let threshold = copy.daylightEnabled ? min(65533, max(0, copy.darkThreshold)) : 65534
            var llRoot = (root["light_level"] as? [String: Any]) ?? [:]
            var daylight = (llRoot["daylight"] as? [String: Any]) ?? [:]
            var sensitivity = (daylight["daylight_sensitivity"] as? [String: Any]) ?? [:]
            var settings = (sensitivity["settings"] as? [String: Any]) ?? [:]
            settings["dark_threshold"] = threshold
            settings["offset"] = copy.daylightOffset
            var llSvc = (sensitivity["light_level_service"] as? [String: Any]) ?? [:]
            llSvc["rid"] = llId
            llSvc["rtype"] = "light_level"
            sensitivity["light_level_service"] = llSvc
            sensitivity["settings"] = settings
            daylight["daylight_sensitivity"] = sensitivity
            llRoot["daylight"] = daylight
            root["light_level"] = llRoot
        }

        var motionDict = (root["motion"] as? [String: Any]) ?? [:]
        var whenDict = (motionDict["when"] as? [String: Any]) ?? [:]
        let existingSlots = (whenDict["timeslots"] as? [[String: Any]]) ?? []

        let mergeRecallSingle: ([[String: Any]], [HueBehaviorAction]) -> [[String: Any]] = { existing, actions in
            actions.enumerated().map { aIdx, action in
                var entry = aIdx < existing.count ? existing[aIdx] : [:]
                switch action {
                case let .scene(rid):
                    var actionDict = (entry["action"] as? [String: Any]) ?? [:]
                    var recallDict = (actionDict["recall"] as? [String: Any]) ?? [:]
                    recallDict["rid"] = rid
                    recallDict["rtype"] = "scene"
                    actionDict["recall"] = recallDict
                    entry["action"] = actionDict
                default:
                    let fresh = action.toCLIPv2Dict()
                    entry["action"] = fresh["action"]
                }
                return entry
            }
        }

        let encodedSlots: [[String: Any]] = copy.timeslots.enumerated().map { idx, slot in
            var dict = idx < existingSlots.count ? existingSlots[idx] : [:]
            var startTime = (dict["start_time"] as? [String: Any]) ?? [:]
            var timeDict = (startTime["time"] as? [String: Any]) ?? [:]
            timeDict["hour"] = slot.startHour
            timeDict["minute"] = slot.startMinute
            startTime["time"] = timeDict
            startTime["type"] = "time"
            dict["start_time"] = startTime

            var onMotion = (dict["on_motion"] as? [String: Any]) ?? [:]
            let existingOnMotionActions = (onMotion["recall_single"] as? [[String: Any]]) ?? []
            onMotion["recall_single"] = mergeRecallSingle(existingOnMotionActions, slot.onMotionActions)
            dict["on_motion"] = onMotion

            if slot.hasNoMotionAction {
                let secs = max(1, slot.noMotionAfterSeconds)
                var onNoMotion = (dict["on_no_motion"] as? [String: Any]) ?? [:]
                var afterObj = (onNoMotion["after"] as? [String: Any]) ?? [:]
                afterObj.removeValue(forKey: "hours")
                afterObj.removeValue(forKey: "minutes")
                afterObj.removeValue(forKey: "seconds")
                if secs >= 3600 && secs % 3600 == 0 {
                    afterObj["hours"] = secs / 3600
                } else if secs >= 60 && secs % 60 == 0 {
                    afterObj["minutes"] = secs / 60
                } else {
                    afterObj["seconds"] = secs
                }
                onNoMotion["after"] = afterObj
                let existingNoMotionActions = (onNoMotion["recall_single"] as? [[String: Any]]) ?? []
                onNoMotion["recall_single"] = mergeRecallSingle(existingNoMotionActions, slot.onNoMotionActions)
                dict["on_no_motion"] = onNoMotion
            } else {
                dict.removeValue(forKey: "on_no_motion")
            }
            return dict
        }

        whenDict["timeslots"] = encodedSlots
        var motionSvc = (motionDict["motion_service"] as? [String: Any]) ?? [:]
        motionSvc["rid"] = copy.motionServiceId
        motionSvc["rtype"] = "motion"
        motionDict["motion_service"] = motionSvc
        motionDict["when"] = whenDict
        motionDict["where"] = encodeWhereGroups(copy.whereGroups)
        root["motion"] = motionDict

        return prettyJSON(from: root)
    }

    // MARK: - Switch / Button Decode / Encode

    public static func decodeSwitchConfig(from json: String) -> SwitchAutomationConfig? {
        guard let root = parseJSONObject(json),
              let buttonsObj = root["buttons"] as? [String: Any]
        else { return nil }

        let deviceId = (root["device"] as? [String: Any])?["rid"] as? String ?? ""
        let modelId = root["model_id"] as? String ?? ""

        var parsedButtons: [SwitchButtonConfig] = []
        for (btnId, rawVal) in buttonsObj.sorted(by: { $0.key < $1.key }) {
            guard let bDict = rawVal as? [String: Any] else { continue }
            let groups = parseWhereGroups(bDict["where"])
            let shortRel = bDict["on_short_release"] as? [String: Any]
            let tbe = shortRel?["time_based_extended"] as? [String: Any]
            let withOff = ((tbe?["with_off"] as? [String: Any])?["enabled"] as? Bool) ?? true
            let rawSlots = tbe?["slots"] as? [[String: Any]] ?? []
            let slots: [SwitchTimeslot] = rawSlots.map { s in
                let st = s["start_time"] as? [String: Any]
                let h = (st?["hour"] as? NSNumber)?.intValue ?? 7
                let m = (st?["minute"] as? NSNumber)?.intValue ?? 0
                let acts = (s["actions"] as? [[String: Any]] ?? []).map { HueBehaviorAction.fromCLIPv2Dict($0) }
                return SwitchTimeslot(startHour: h, startMinute: m, actions: acts)
            }
            var btn = SwitchButtonConfig(id: btnId, whereGroups: groups, withOffEnabled: withOff, slots: slots)
            btn.alignActionsToGroupCount()
            parsedButtons.append(btn)
        }

        return SwitchAutomationConfig(deviceId: deviceId, modelId: modelId, buttons: parsedButtons)
    }

    public static func encodeSwitchConfig(_ cfg: SwitchAutomationConfig, mergingInto existingJSON: String? = nil) -> String {
        var root = existingJSON.flatMap { parseJSONObject($0) } ?? [:]
        if !cfg.deviceId.isEmpty {
            root["device"] = ["rid": cfg.deviceId, "rtype": "device"]
        }
        if !cfg.modelId.isEmpty {
            root["model_id"] = cfg.modelId
        }
        let existingButtonsDict = (root["buttons"] as? [String: Any]) ?? [:]
        var nextButtonsDict: [String: Any] = [:]
        for var btn in cfg.buttons {
            btn.alignActionsToGroupCount()
            var existingBtn = (existingButtonsDict[btn.id] as? [String: Any]) ?? [:]
            existingBtn["where"] = encodeWhereGroups(btn.whereGroups)
            let encodedSlots: [[String: Any]] = btn.slots.map { slot in
                [
                    "start_time": ["hour": slot.startHour, "minute": slot.startMinute],
                    "actions": slot.actions.map { $0.toCLIPv2Dict() }
                ]
            }
            var shortRel = (existingBtn["on_short_release"] as? [String: Any]) ?? [:]
            shortRel["time_based_extended"] = [
                "slots": encodedSlots,
                "with_off": ["enabled": btn.withOffEnabled]
            ]
            existingBtn["on_short_release"] = shortRel
            nextButtonsDict[btn.id] = existingBtn
        }
        root["buttons"] = nextButtonsDict
        return prettyJSON(from: root)
    }

    // MARK: - Wake Up Decode / Encode

    public static func decodeWakeUpConfig(from json: String) -> WakeUpAutomationConfig? {
        guard let root = parseJSONObject(json) else { return nil }
        let groups = parseWhereGroups(root["where"])
        let (h, m, days) = parseWhenSchedule(root["when"])
        let fadeSec = ((root["fade_in_duration"] as? [String: Any])?["seconds"] as? NSNumber)?.intValue ?? 1800
        let endBri = (root["end_brightness"] as? NSNumber)?.doubleValue ?? 100
        let style = root["style"] as? String ?? "sunrise"
        return WakeUpAutomationConfig(
            whereGroups: groups,
            hour: h,
            minute: m,
            recurrenceDays: days,
            fadeInMinutes: max(1, fadeSec / 60),
            endBrightness: endBri,
            style: style
        )
    }

    public static func encodeWakeUpConfig(_ cfg: WakeUpAutomationConfig, mergingInto existingJSON: String? = nil) -> String {
        var root = existingJSON.flatMap { parseJSONObject($0) } ?? [:]
        root["where"] = encodeWhereGroups(cfg.whereGroups)
        root["when"] = encodeWhenSchedule(hour: cfg.hour, minute: cfg.minute, days: cfg.recurrenceDays)
        root["fade_in_duration"] = ["seconds": max(60, cfg.fadeInMinutes * 60)]
        root["end_brightness"] = max(1.0, min(100.0, cfg.endBrightness))
        root["style"] = cfg.style
        return prettyJSON(from: root)
    }

    // MARK: - Go to Sleep Decode / Encode

    public static func decodeGoToSleepConfig(from json: String) -> GoToSleepAutomationConfig? {
        guard let root = parseJSONObject(json) else { return nil }
        let groups = parseWhereGroups(root["where"])
        let (h, m, days) = parseWhenSchedule(root["when"])
        let fadeSec = ((root["fade_out_duration"] as? [String: Any])?["seconds"] as? NSNumber)?.intValue ?? 1800
        let endState = root["end_state"] as? String ?? "turn_off"
        let style = root["style"] as? String ?? "sunset"
        return GoToSleepAutomationConfig(
            whereGroups: groups,
            hour: h,
            minute: m,
            recurrenceDays: days,
            fadeOutMinutes: max(1, fadeSec / 60),
            endState: endState,
            style: style
        )
    }

    public static func encodeGoToSleepConfig(_ cfg: GoToSleepAutomationConfig, mergingInto existingJSON: String? = nil) -> String {
        var root = existingJSON.flatMap { parseJSONObject($0) } ?? [:]
        root["where"] = encodeWhereGroups(cfg.whereGroups)
        root["when"] = encodeWhenSchedule(hour: cfg.hour, minute: cfg.minute, days: cfg.recurrenceDays)
        root["fade_out_duration"] = ["seconds": max(60, cfg.fadeOutMinutes * 60)]
        root["end_state"] = cfg.endState
        root["style"] = cfg.style
        return prettyJSON(from: root)
    }

    // MARK: - Schedule Decode / Encode

    public static func decodeScheduleConfig(from json: String) -> ScheduleAutomationConfig? {
        guard let root = parseJSONObject(json) else { return nil }
        let groups = parseWhereGroups(root["where"])
        let (h, m, days) = parseWhenSchedule(root["when"])

        var mode: ScheduleActionMode = .turnOn
        var sceneId: String? = nil
        if let what = (root["what"] as? [[String: Any]])?.first {
            if let recall = what["recall"] as? [String: Any], let rid = recall["rid"] as? String {
                mode = .scene
                sceneId = rid.isEmpty ? nil : rid
            } else if let onObj = what["on"] as? [String: Any], let isOn = onObj["on"] as? Bool {
                mode = isOn ? .turnOn : .turnOff
            }
        }
        return ScheduleAutomationConfig(whereGroups: groups, hour: h, minute: m, recurrenceDays: days, actionMode: mode, sceneId: sceneId)
    }

    public static func encodeScheduleConfig(_ cfg: ScheduleAutomationConfig, mergingInto existingJSON: String? = nil) -> String {
        var root = existingJSON.flatMap { parseJSONObject($0) } ?? [:]
        root["where"] = encodeWhereGroups(cfg.whereGroups)
        root["when"] = encodeWhenSchedule(hour: cfg.hour, minute: cfg.minute, days: cfg.recurrenceDays)
        switch cfg.actionMode {
        case .turnOn:
            root["what"] = [["on": ["on": true]]]
        case .turnOff:
            root["what"] = [["on": ["on": false]]]
        case .scene:
            root["what"] = [["recall": ["rid": cfg.sceneId ?? "", "rtype": "scene"]]]
        }
        return prettyJSON(from: root)
    }

    // MARK: - Timer Decode / Encode

    public static func decodeTimerConfig(from json: String) -> TimerAutomationConfig? {
        guard let root = parseJSONObject(json) else { return nil }
        let groups = parseWhereGroups(root["where"])
        let sec = ((root["duration"] as? [String: Any])?["seconds"] as? NSNumber)?.intValue ?? 900
        var mode: ScheduleActionMode = .turnOff
        var sceneId: String? = nil
        if let what = (root["what"] as? [[String: Any]])?.first {
            if let recall = what["recall"] as? [String: Any], let rid = recall["rid"] as? String {
                mode = .scene
                sceneId = rid.isEmpty ? nil : rid
            } else if let onObj = what["on"] as? [String: Any], let isOn = onObj["on"] as? Bool {
                mode = isOn ? .turnOn : .turnOff
            }
        }
        return TimerAutomationConfig(whereGroups: groups, durationMinutes: max(1, sec / 60), actionMode: mode, sceneId: sceneId)
    }

    public static func encodeTimerConfig(_ cfg: TimerAutomationConfig, mergingInto existingJSON: String? = nil) -> String {
        var root = existingJSON.flatMap { parseJSONObject($0) } ?? [:]
        root["where"] = encodeWhereGroups(cfg.whereGroups)
        root["duration"] = ["seconds": max(60, cfg.durationMinutes * 60)]
        switch cfg.actionMode {
        case .turnOn:
            root["what"] = [["on": ["on": true]]]
        case .turnOff:
            root["what"] = [["on": ["on": false]]]
        case .scene:
            root["what"] = [["recall": ["rid": cfg.sceneId ?? "", "rtype": "scene"]]]
        }
        return prettyJSON(from: root)
    }

    public static func hasEmptyRecallSceneId(in json: String) -> Bool {
        guard let root = parseJSONObject(json),
              let what = root["what"] as? [[String: Any]]
        else { return false }
        return what.contains { entry in
            guard let recall = entry["recall"] as? [String: Any],
                  (recall["rtype"] as? String) == "scene"
            else { return false }
            let rid = (recall["rid"] as? String) ?? ""
            return rid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // MARK: - Helpers

    private static func parseWhereGroups(_ raw: Any?) -> [HueGroupRef] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        return arr.compactMap { entry in
            guard let grp = entry["group"] as? [String: Any],
                  let rid = grp["rid"] as? String
            else { return nil }
            return HueGroupRef(rid: rid, rtype: grp["rtype"] as? String ?? "room")
        }
    }

    private static func encodeWhereGroups(_ groups: [HueGroupRef]) -> [[String: Any]] {
        groups.map { ["group": ["rid": $0.rid, "rtype": $0.rtype]] }
    }

    private static func parseWhenSchedule(_ raw: Any?) -> (hour: Int, minute: Int, days: [HueWeekday]) {
        guard let when = raw as? [String: Any] else {
            return (8, 0, HueWeekday.allCases)
        }
        let tp = when["time_point"] as? [String: Any]
        let time = tp?["time"] as? [String: Any]
        let h = (time?["hour"] as? NSNumber)?.intValue ?? 8
        let m = (time?["minute"] as? NSNumber)?.intValue ?? 0
        let rawDays = when["recurrence_days"] as? [String] ?? []
        let days = rawDays.compactMap { HueWeekday(rawValue: $0.lowercased()) }
        return (h, m, days)
    }

    private static func encodeWhenSchedule(hour: Int, minute: Int, days: [HueWeekday]) -> [String: Any] {
        var obj: [String: Any] = [
            "time_point": [
                "time": ["hour": hour, "minute": minute],
                "type": "time"
            ]
        ]
        if !days.isEmpty {
            obj["recurrence_days"] = days.map(\.rawValue)
        }
        return obj
    }
}
