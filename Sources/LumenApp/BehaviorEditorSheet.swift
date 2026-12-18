import LumenCore
import SwiftUI

enum BehaviorEditorMode: Identifiable {
    case edit(BridgeBehaviorInstance)
    case create(bridgeId: String, initialKind: BridgeAutomationKind, presetDevice: HueDevice? = nil)

    var id: String {
        switch self {
        case let .edit(b): return "edit-\(b.id)"
        case let .create(bridgeId, kind, dev): return "create-\(bridgeId)-\(kind.rawValue)-\(dev?.id ?? "none")"
        }
    }
}

struct BehaviorEditorSheet: View {
    @ObservedObject var store: LumenStore
    let mode: BehaviorEditorMode
    let onDismiss: () -> Void

    @State private var bridgeId: String = ""
    @State private var selectedKind: BridgeAutomationKind = .motionSensor
    @State private var selectedScriptId: String = ""
    @State private var name: String = ""
    @State private var isEnabled: Bool = true
    @State private var editorTab: Int = 0 // 0 = Visual, 1 = Raw JSON

    // Typed visual configs
    @State private var motionConfig: MotionAutomationConfig? = nil
    @State private var switchConfig: SwitchAutomationConfig? = nil
    @State private var wakeUpConfig: WakeUpAutomationConfig? = nil
    @State private var goToSleepConfig: GoToSleepAutomationConfig? = nil
    @State private var scheduleConfig: ScheduleAutomationConfig? = nil
    @State private var timerConfig: TimerAutomationConfig? = nil

    // Raw JSON backing string
    @State private var rawJSON: String = "{}"
    @State private var originalJSON: String? = nil

    @State private var isSaving: Bool = false
    @State private var errorMessage: String? = nil

    private var isCreating: Bool {
        if case .create = mode { return true }
        return false
    }

    private var bridgeRooms: [HueRoom] {
        store.rooms.filter { $0.bridgeId == bridgeId }
    }

    private var bridgeMotionDevices: [HueDevice] {
        store.devices.filter { $0.bridgeId == bridgeId && $0.motionResourceId != nil }
    }

    private var bridgeSwitchDevices: [HueDevice] {
        store.devices.filter { $0.bridgeId == bridgeId && !$0.buttonResourceIds.isEmpty }
    }

    private var bridgeScripts: [HueBehaviorScript] {
        store.behaviorScripts.filter { $0.bridgeId == bridgeId }
    }

    private var hasInvalidSceneSelection: Bool {
        if editorTab == 1 {
            return BridgeAutomationConfigCodec.hasEmptyRecallSceneId(in: rawJSON)
        }
        switch selectedKind {
        case .schedule:
            guard let cfg = scheduleConfig, cfg.actionMode == .scene else { return false }
            return (cfg.sceneId ?? "").isEmpty
        case .timer:
            guard let cfg = timerConfig, cfg.actionMode == .scene else { return false }
            return (cfg.sceneId ?? "").isEmpty
        default:
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isCreating ? "New Bridge Automation" : "Edit Bridge Automation")
                        .font(.system(size: 17, weight: .bold))
                    Text(isCreating
                         ? "Runs directly on your Hue Bridge even when your Mac is asleep."
                         : "Changes are saved directly to your Hue Bridge via CLIP v2.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Editor Mode", selection: $editorTab) {
                    Text("Visual").tag(0)
                    Text("Raw JSON").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
                .onChange(of: editorTab) { _, next in
                    if next == 1 {
                        rawJSON = encodeVisualConfigurationJSON()
                    } else {
                        originalJSON = rawJSON
                        syncVisualFromRawJSON(rawJSON)
                    }
                }
            }
            .padding(18)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Common metadata row
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("NAME")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                TextField("Automation Name", text: $name)
                                    .textFieldStyle(.roundedBorder)
                            }

                            if isCreating && store.bridges.count > 1 {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("BRIDGE")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.secondary)
                                    Picker("Bridge", selection: $bridgeId) {
                                        ForEach(store.bridges) { b in
                                            Text(b.name).tag(b.id)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 160)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("STATUS")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                Toggle("Enabled", isOn: $isEnabled)
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }
                        }

                        if isCreating {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("AUTOMATION TYPE")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.secondary)
                                    Picker("Type", selection: $selectedKind) {
                                        Text("Motion Sensor").tag(BridgeAutomationKind.motionSensor)
                                        Text("Switch / Button").tag(BridgeAutomationKind.switchButton)
                                        Text("Wake Up Routine").tag(BridgeAutomationKind.wakeUp)
                                        Text("Go to Sleep Routine").tag(BridgeAutomationKind.goToSleep)
                                        Text("Schedule").tag(BridgeAutomationKind.schedule)
                                        Text("Countdown Timer").tag(BridgeAutomationKind.timer)
                                        Text("Custom Bridge Script (JSON)").tag(BridgeAutomationKind.other)
                                    }
                                    .labelsHidden()
                                    .onChange(of: selectedKind) { _, newKind in
                                        applyTemplate(for: newKind, presetDevice: nil)
                                    }
                                }

                                if selectedKind == .other && !bridgeScripts.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("BRIDGE SCRIPT")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.secondary)
                                        Picker("Script", selection: $selectedScriptId) {
                                            ForEach(bridgeScripts) { sc in
                                                Text("\(sc.name) (\(sc.category))").tag(sc.id)
                                            }
                                        }
                                        .labelsHidden()
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))

                    if editorTab == 1 || selectedKind == .other {
                        rawJSONSection
                    } else {
                        visualEditorBody
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(LumenTheme.danger)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LumenTheme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(18)
            }

            Divider()

            // Footer
            HStack {
                if case let .edit(b) = mode {
                    Button("Delete Automation", role: .destructive) {
                        store.deleteBridgeBehavior(b.id)
                        onDismiss()
                    }
                    .buttonStyle(.bordered)
                    .foregroundStyle(LumenTheme.danger)
                }
                Spacer()
                Button("Cancel", action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                Button(isSaving ? "Saving…" : (isCreating ? "Create on Bridge" : "Save Changes")) {
                    Task { await save() }
                }
                .buttonStyle(.borderedProminent)
                .tint(LumenTheme.accent)
                .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty || hasInvalidSceneSelection)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 680, height: 640)
        .onAppear(perform: initializeState)
    }

    // MARK: - Visual Editors

    @ViewBuilder
    private var visualEditorBody: some View {
        switch selectedKind {
        case .motionSensor:
            if motionConfig != nil {
                motionEditorSection
            } else {
                rawJSONSection
            }
        case .switchButton:
            if switchConfig != nil {
                switchEditorSection
            } else {
                rawJSONSection
            }
        case .wakeUp:
            if wakeUpConfig != nil {
                wakeUpEditorSection
            } else {
                rawJSONSection
            }
        case .goToSleep:
            if goToSleepConfig != nil {
                goToSleepEditorSection
            } else {
                rawJSONSection
            }
        case .schedule:
            if scheduleConfig != nil {
                scheduleEditorSection
            } else {
                rawJSONSection
            }
        case .timer:
            if timerConfig != nil {
                timerEditorSection
            } else {
                rawJSONSection
            }
        case .other:
            rawJSONSection
        }
    }

    // MARK: - Motion Sensor Visual Editor

    private var motionEditorSection: some View {
        let binding = Binding<MotionAutomationConfig>(
            get: { motionConfig ?? MotionAutomationConfig(sourceDeviceId: "", motionServiceId: "") },
            set: { motionConfig = $0 }
        )

        return VStack(alignment: .leading, spacing: 14) {
            // Sensor & Daylight
            VStack(alignment: .leading, spacing: 10) {
                Text("MOTION SENSOR & DAYLIGHT")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)

                if !bridgeMotionDevices.isEmpty {
                    HStack {
                        Text("Sensor:")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 70, alignment: .leading)
                        Picker("Sensor", selection: Binding(
                            get: { binding.wrappedValue.sourceDeviceId },
                            set: { newDevId in
                                var copy = binding.wrappedValue
                                copy.sourceDeviceId = newDevId
                                if let dev = bridgeMotionDevices.first(where: { $0.id == newDevId }) {
                                    copy.motionServiceId = dev.motionResourceId ?? copy.motionServiceId
                                    copy.lightLevelServiceId = dev.lightLevelResourceId
                                }
                                binding.wrappedValue = copy
                            }
                        )) {
                            ForEach(bridgeMotionDevices) { dev in
                                Text(dev.name).tag(dev.id)
                            }
                        }
                        .labelsHidden()
                    }
                }

                if binding.wrappedValue.lightLevelServiceId != nil {
                    Divider()
                    Toggle("Only trigger when ambient light is dark enough (Daylight Sensitivity)", isOn: Binding(
                        get: { binding.wrappedValue.daylightEnabled },
                        set: { next in
                            var copy = binding.wrappedValue
                            copy.daylightEnabled = next
                            if next && copy.darkThreshold >= 65534 {
                                copy.darkThreshold = 16000
                            }
                            binding.wrappedValue = copy
                        }
                    ))
                    .font(.system(size: 12.5))

                    if binding.wrappedValue.daylightEnabled {
                        HStack(spacing: 10) {
                            Text("Dark threshold:")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Slider(
                                value: Binding(
                                    get: { Double(min(40000, max(0, binding.wrappedValue.darkThreshold))) },
                                    set: {
                                        var copy = binding.wrappedValue
                                        copy.darkThreshold = Int($0.rounded())
                                        binding.wrappedValue = copy
                                    }
                                ),
                                in: 1000...40000,
                                step: 500
                            )
                            .tint(LumenTheme.accent)
                            let approxLux = pow(10.0, Double(max(0, binding.wrappedValue.darkThreshold - 1)) / 10000.0)
                            Text(String(format: "%.0f lux", approxLux))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .trailing)
                        }
                    } else {
                        Text("Triggers at any ambient brightness (daylight check bypassed).")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))

            // Target Rooms / Zones
            GroupMultiSelector(
                title: "CONTROLLED ROOMS & ZONES",
                rooms: bridgeRooms,
                selected: Binding(
                    get: { binding.wrappedValue.whereGroups },
                    set: { newGroups in
                        var copy = binding.wrappedValue
                        copy.updateWhereGroups(newGroups)
                        binding.wrappedValue = copy
                    }
                )
            )

            // Time Slots
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("TIME SLOTS (\(binding.wrappedValue.timeslots.count))")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("+ Add Time Slot") {
                        var copy = binding.wrappedValue
                        let roomCount = max(1, copy.whereGroups.count)
                        copy.timeslots.append(MotionTimeslot(
                            startHour: 18,
                            startMinute: 0,
                            onMotionActions: Array(repeating: .lastOn, count: roomCount),
                            hasNoMotionAction: true,
                            noMotionAfterMinutes: 10,
                            onNoMotionActions: Array(repeating: .allOff, count: roomCount)
                        ))
                        binding.wrappedValue = copy
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                ForEach(Array(binding.wrappedValue.timeslots.enumerated()), id: \.element.id) { slotIdx, slot in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Text("Starts at")
                                .font(.system(size: 12, weight: .semibold))
                            TimeHourMinutePicker(
                                hour: Binding(
                                    get: { slot.startHour },
                                    set: { binding.wrappedValue.timeslots[slotIdx].startHour = $0 }
                                ),
                                minute: Binding(
                                    get: { slot.startMinute },
                                    set: { binding.wrappedValue.timeslots[slotIdx].startMinute = $0 }
                                )
                            )
                            Spacer()
                            if binding.wrappedValue.timeslots.count > 1 {
                                Button(role: .destructive) {
                                    binding.wrappedValue.timeslots.remove(at: slotIdx)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }

                        // On Motion actions per room
                        VStack(alignment: .leading, spacing: 6) {
                            Text("When motion is detected:")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            ForEach(Array(binding.wrappedValue.whereGroups.enumerated()), id: \.offset) { gIdx, grp in
                                let room = bridgeRooms.first(where: { $0.id == grp.rid })
                                let roomScenes = room.map { store.scenes(forRoom: $0) } ?? []
                                HStack {
                                    Text(room?.name ?? grp.rid)
                                        .font(.system(size: 12))
                                        .frame(width: 120, alignment: .leading)
                                    BehaviorActionPicker(
                                        action: Binding(
                                            get: {
                                                let arr = binding.wrappedValue.timeslots[slotIdx].onMotionActions
                                                return gIdx < arr.count ? arr[gIdx] : .lastOn
                                            },
                                            set: { newAction in
                                                var copy = binding.wrappedValue
                                                copy.alignActionsToGroupCount()
                                                if gIdx < copy.timeslots[slotIdx].onMotionActions.count {
                                                    copy.timeslots[slotIdx].onMotionActions[gIdx] = newAction
                                                }
                                                binding.wrappedValue = copy
                                            }
                                        ),
                                        scenes: roomScenes
                                    )
                                }
                            }
                        }

                        Divider()

                        // On No Motion
                        HStack(spacing: 10) {
                            Toggle("After no motion for", isOn: Binding(
                                get: { slot.hasNoMotionAction },
                                set: { binding.wrappedValue.timeslots[slotIdx].hasNoMotionAction = $0 }
                            ))
                            .font(.system(size: 12))

                            if slot.hasNoMotionAction {
                                Stepper(
                                    value: Binding(
                                        get: { slot.noMotionAfterMinutes },
                                        set: { binding.wrappedValue.timeslots[slotIdx].noMotionAfterMinutes = max(1, $0) }
                                    ),
                                    in: 1...240
                                ) {
                                    Text(slot.noMotionAfterSeconds % 60 == 0
                                         ? "\(slot.noMotionAfterMinutes) min"
                                         : "\(slot.noMotionAfterSeconds) sec")
                                        .font(.system(size: 12, design: .monospaced).monospacedDigit())
                                }
                                .frame(width: 130)
                            }
                        }

                        if slot.hasNoMotionAction {
                            ForEach(Array(binding.wrappedValue.whereGroups.enumerated()), id: \.offset) { gIdx, grp in
                                let room = bridgeRooms.first(where: { $0.id == grp.rid })
                                let roomScenes = room.map { store.scenes(forRoom: $0) } ?? []
                                HStack {
                                    Text(room?.name ?? grp.rid)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 120, alignment: .leading)
                                    BehaviorActionPicker(
                                        action: Binding(
                                            get: {
                                                let arr = binding.wrappedValue.timeslots[slotIdx].onNoMotionActions
                                                return gIdx < arr.count ? arr[gIdx] : .allOff
                                            },
                                            set: { newAction in
                                                var copy = binding.wrappedValue
                                                copy.alignActionsToGroupCount()
                                                if gIdx < copy.timeslots[slotIdx].onNoMotionActions.count {
                                                    copy.timeslots[slotIdx].onNoMotionActions[gIdx] = newAction
                                                }
                                                binding.wrappedValue = copy
                                            }
                                        ),
                                        scenes: roomScenes
                                    )
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }

    // MARK: - Switch / Button Visual Editor

    private var switchEditorSection: some View {
        let binding = Binding<SwitchAutomationConfig>(
            get: { switchConfig ?? SwitchAutomationConfig(deviceId: "") },
            set: { switchConfig = $0 }
        )

        return VStack(alignment: .leading, spacing: 14) {
            if !bridgeSwitchDevices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("SWITCH / BUTTON DEVICE")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    Picker("Switch Device", selection: Binding(
                        get: { binding.wrappedValue.deviceId },
                        set: { newDevId in
                            var copy = binding.wrappedValue
                            copy.deviceId = newDevId
                            if let dev = bridgeSwitchDevices.first(where: { $0.id == newDevId }) {
                                copy.modelId = dev.modelId
                                let defaultRoom = bridgeRooms.first.map { [HueGroupRef(rid: $0.id, rtype: $0.isZone ? "zone" : "room")] } ?? []
                                if copy.buttons.isEmpty || !dev.buttonResourceIds.isEmpty {
                                    copy.buttons = dev.buttonResourceIds.map { btnId in
                                        SwitchButtonConfig(
                                            id: btnId,
                                            whereGroups: defaultRoom,
                                            withOffEnabled: true,
                                            slots: [SwitchTimeslot(startHour: 7, startMinute: 0, actions: Array(repeating: .lastOn, count: max(1, defaultRoom.count)))]
                                        )
                                    }
                                }
                            }
                            binding.wrappedValue = copy
                        }
                    )) {
                        ForEach(bridgeSwitchDevices) { dev in
                            Text(dev.name).tag(dev.id)
                        }
                    }
                    .labelsHidden()
                }
                .padding(14)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            }

            ForEach(Array(binding.wrappedValue.buttons.enumerated()), id: \.element.id) { bIdx, btn in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("BUTTON \(bIdx + 1)")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("Turn off if lights are already on", isOn: Binding(
                            get: { btn.withOffEnabled },
                            set: { binding.wrappedValue.buttons[bIdx].withOffEnabled = $0 }
                        ))
                        .font(.system(size: 12))
                    }

                    GroupMultiSelector(
                        title: "CONTROLLED ROOMS & ZONES",
                        rooms: bridgeRooms,
                        selected: Binding(
                            get: { btn.whereGroups },
                            set: { newGroups in
                                var copy = binding.wrappedValue
                                copy.buttons[bIdx].updateWhereGroups(newGroups)
                                binding.wrappedValue = copy
                            }
                        )
                    )

                    HStack {
                        Text("TIME-BASED PRESS SLOTS (\(btn.slots.count))")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("+ Add Slot") {
                            var copy = binding.wrappedValue
                            let count = max(1, copy.buttons[bIdx].whereGroups.count)
                            copy.buttons[bIdx].slots.append(SwitchTimeslot(startHour: 18, startMinute: 0, actions: Array(repeating: .lastOn, count: count)))
                            binding.wrappedValue = copy
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    ForEach(Array(btn.slots.enumerated()), id: \.element.id) { sIdx, slot in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("From")
                                    .font(.system(size: 12, weight: .semibold))
                                TimeHourMinutePicker(
                                    hour: Binding(
                                        get: { slot.startHour },
                                        set: { binding.wrappedValue.buttons[bIdx].slots[sIdx].startHour = $0 }
                                    ),
                                    minute: Binding(
                                        get: { slot.startMinute },
                                        set: { binding.wrappedValue.buttons[bIdx].slots[sIdx].startMinute = $0 }
                                    )
                                )
                                Spacer()
                                if btn.slots.count > 1 {
                                    Button(role: .destructive) {
                                        binding.wrappedValue.buttons[bIdx].slots.remove(at: sIdx)
                                    } label: {
                                        Image(systemName: "trash").font(.system(size: 11))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }

                            ForEach(Array(btn.whereGroups.enumerated()), id: \.offset) { gIdx, grp in
                                let room = bridgeRooms.first(where: { $0.id == grp.rid })
                                let roomScenes = room.map { store.scenes(forRoom: $0) } ?? []
                                HStack {
                                    Text(room?.name ?? grp.rid)
                                        .font(.system(size: 12))
                                        .frame(width: 120, alignment: .leading)
                                    BehaviorActionPicker(
                                        action: Binding(
                                            get: {
                                                let arr = binding.wrappedValue.buttons[bIdx].slots[sIdx].actions
                                                return gIdx < arr.count ? arr[gIdx] : .lastOn
                                            },
                                            set: { newAction in
                                                var copy = binding.wrappedValue
                                                copy.buttons[bIdx].alignActionsToGroupCount()
                                                if gIdx < copy.buttons[bIdx].slots[sIdx].actions.count {
                                                    copy.buttons[bIdx].slots[sIdx].actions[gIdx] = newAction
                                                }
                                                binding.wrappedValue = copy
                                            }
                                        ),
                                        scenes: roomScenes
                                    )
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(14)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            }
        }
    }

    // MARK: - Wake Up Visual Editor

    private var wakeUpEditorSection: some View {
        let binding = Binding<WakeUpAutomationConfig>(
            get: { wakeUpConfig ?? WakeUpAutomationConfig() },
            set: { wakeUpConfig = $0 }
        )

        return VStack(alignment: .leading, spacing: 14) {
            GroupMultiSelector(title: "ROOMS & ZONES", rooms: bridgeRooms, selected: binding.whereGroups)

            VStack(alignment: .leading, spacing: 12) {
                Text("WAKE UP SCHEDULE")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 14) {
                    Text("Wake time:")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    TimeHourMinutePicker(hour: binding.hour, minute: binding.minute)
                    Spacer()
                    Text("Fade in:")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Stepper(value: binding.fadeInMinutes, in: 1...60) {
                        Text("\(binding.wrappedValue.fadeInMinutes) min")
                            .font(.system(size: 12, design: .monospaced))
                    }
                    .frame(width: 120)
                }

                WeekdaySelector(days: binding.recurrenceDays)

                HStack(spacing: 12) {
                    Text("End brightness: \(Int(binding.wrappedValue.endBrightness.rounded()))%")
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 155, alignment: .leading)
                    Slider(value: binding.endBrightness, in: 1...100)
                        .tint(LumenTheme.accent)
                }

                HStack {
                    Text("Style:")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Picker("Style", selection: binding.style) {
                        Text("Sunrise").tag("sunrise")
                        Text("Basic").tag("basic")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 200)
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }

    // MARK: - Go to Sleep Visual Editor

    private var goToSleepEditorSection: some View {
        let binding = Binding<GoToSleepAutomationConfig>(
            get: { goToSleepConfig ?? GoToSleepAutomationConfig() },
            set: { goToSleepConfig = $0 }
        )

        return VStack(alignment: .leading, spacing: 14) {
            GroupMultiSelector(title: "ROOMS & ZONES", rooms: bridgeRooms, selected: binding.whereGroups)

            VStack(alignment: .leading, spacing: 12) {
                Text("GO TO SLEEP SCHEDULE")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 14) {
                    Text("Start time:")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    TimeHourMinutePicker(hour: binding.hour, minute: binding.minute)
                    Spacer()
                    Text("Fade out:")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Stepper(value: binding.fadeOutMinutes, in: 1...60) {
                        Text("\(binding.wrappedValue.fadeOutMinutes) min")
                            .font(.system(size: 12, design: .monospaced))
                    }
                    .frame(width: 120)
                }

                WeekdaySelector(days: binding.recurrenceDays)

                HStack(spacing: 16) {
                    HStack {
                        Text("Style:")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Picker("Style", selection: binding.style) {
                            Text("Sunset").tag("sunset")
                            Text("Dim to Off").tag("dim_to_off")
                        }
                        .labelsHidden()
                        .frame(width: 130)
                    }
                    HStack {
                        Text("End state:")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Picker("End state", selection: binding.endState) {
                            Text("Turn Off").tag("turn_off")
                            Text("Dim to Min").tag("dim_to_min")
                            Text("Do Nothing").tag("do_nothing")
                        }
                        .labelsHidden()
                        .frame(width: 130)
                    }
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }

    private func scenesForGroups(_ groups: [HueGroupRef]) -> [HueScene] {
        let groupIds = Set(groups.map(\.rid))
        return store.scenes.filter { $0.bridgeId == bridgeId && ($0.roomId.map { groupIds.contains($0) } ?? false) }
    }

    // MARK: - Schedule Visual Editor

    private var scheduleEditorSection: some View {
        let binding = Binding<ScheduleAutomationConfig>(
            get: { scheduleConfig ?? ScheduleAutomationConfig() },
            set: { scheduleConfig = $0 }
        )

        return VStack(alignment: .leading, spacing: 14) {
            GroupMultiSelector(
                title: "ROOMS & ZONES",
                rooms: bridgeRooms,
                selected: Binding(
                    get: { binding.wrappedValue.whereGroups },
                    set: { newGroups in
                        var copy = binding.wrappedValue
                        copy.whereGroups = newGroups
                        let validScenes = scenesForGroups(newGroups)
                        if let currentId = copy.sceneId, !validScenes.contains(where: { $0.id == currentId }) {
                            copy.sceneId = validScenes.first?.id
                        } else if copy.actionMode == .scene && copy.sceneId == nil {
                            copy.sceneId = validScenes.first?.id
                        }
                        binding.wrappedValue = copy
                    }
                )
            )

            VStack(alignment: .leading, spacing: 12) {
                Text("SCHEDULE & ACTION")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 14) {
                    Text("Time:")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    TimeHourMinutePicker(hour: binding.hour, minute: binding.minute)
                }

                WeekdaySelector(days: binding.recurrenceDays)

                HStack(spacing: 12) {
                    Text("Action:")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Picker("Action", selection: Binding(
                        get: { binding.wrappedValue.actionMode },
                        set: { nextMode in
                            var copy = binding.wrappedValue
                            copy.actionMode = nextMode
                            if nextMode == .scene {
                                let validScenes = scenesForGroups(copy.whereGroups)
                                if let cur = copy.sceneId, validScenes.contains(where: { $0.id == cur }) {
                                    // keep current valid scene
                                } else {
                                    copy.sceneId = validScenes.first?.id
                                }
                            }
                            binding.wrappedValue = copy
                        }
                    )) {
                        ForEach(ScheduleActionMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if binding.wrappedValue.actionMode == .scene {
                    let roomScenes = scenesForGroups(binding.wrappedValue.whereGroups)
                    if !roomScenes.isEmpty {
                        Picker("Scene", selection: Binding(
                            get: { binding.wrappedValue.sceneId ?? roomScenes.first?.id ?? "" },
                            set: { binding.wrappedValue.sceneId = $0 }
                        )) {
                            ForEach(roomScenes) { sc in
                                Text(sc.name).tag(sc.id)
                            }
                        }
                    } else {
                        Text("No scenes available for the selected room(s). Choose Turn On / Turn Off or select a room with scenes to save.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(LumenTheme.warning)
                    }
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }

    // MARK: - Timer Visual Editor

    private var timerEditorSection: some View {
        let binding = Binding<TimerAutomationConfig>(
            get: { timerConfig ?? TimerAutomationConfig() },
            set: { timerConfig = $0 }
        )

        return VStack(alignment: .leading, spacing: 14) {
            GroupMultiSelector(
                title: "ROOMS & ZONES",
                rooms: bridgeRooms,
                selected: Binding(
                    get: { binding.wrappedValue.whereGroups },
                    set: { newGroups in
                        var copy = binding.wrappedValue
                        copy.whereGroups = newGroups
                        let validScenes = scenesForGroups(newGroups)
                        if let currentId = copy.sceneId, !validScenes.contains(where: { $0.id == currentId }) {
                            copy.sceneId = validScenes.first?.id
                        } else if copy.actionMode == .scene && copy.sceneId == nil {
                            copy.sceneId = validScenes.first?.id
                        }
                        binding.wrappedValue = copy
                    }
                )
            )

            VStack(alignment: .leading, spacing: 12) {
                Text("COUNTDOWN TIMER")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)

                Stepper(value: binding.durationMinutes, in: 1...1440) {
                    Text("Duration: \(binding.wrappedValue.durationMinutes) minutes")
                        .font(.system(size: 12.5, design: .monospaced))
                }

                HStack(spacing: 12) {
                    Text("When finished:")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Picker("Action", selection: Binding(
                        get: { binding.wrappedValue.actionMode },
                        set: { nextMode in
                            var copy = binding.wrappedValue
                            copy.actionMode = nextMode
                            if nextMode == .scene {
                                let validScenes = scenesForGroups(copy.whereGroups)
                                if let cur = copy.sceneId, validScenes.contains(where: { $0.id == cur }) {
                                    // keep current valid scene
                                } else {
                                    copy.sceneId = validScenes.first?.id
                                }
                            }
                            binding.wrappedValue = copy
                        }
                    )) {
                        ForEach(ScheduleActionMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if binding.wrappedValue.actionMode == .scene {
                    let roomScenes = scenesForGroups(binding.wrappedValue.whereGroups)
                    if !roomScenes.isEmpty {
                        Picker("Scene", selection: Binding(
                            get: { binding.wrappedValue.sceneId ?? roomScenes.first?.id ?? "" },
                            set: { binding.wrappedValue.sceneId = $0 }
                        )) {
                            ForEach(roomScenes) { sc in
                                Text(sc.name).tag(sc.id)
                            }
                        }
                    } else {
                        Text("No scenes available for the selected room(s). Choose Turn On / Turn Off or select a room with scenes to save.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(LumenTheme.warning)
                    }
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }

    // MARK: - Raw JSON Editor

    private var rawJSONSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CLIP v2 CONFIGURATION JSON")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Direct bridge schema")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $rawJSON)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 320)
                .padding(6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }

    // MARK: - State Lifecycle & Save

    private func initializeState() {
        switch mode {
        case let .edit(b):
            bridgeId = b.bridgeId
            selectedKind = b.kind
            selectedScriptId = b.scriptId
            name = b.name
            isEnabled = b.isEnabled
            rawJSON = b.configurationJSON
            originalJSON = b.configurationJSON
            syncVisualFromRawJSON(b.configurationJSON)
            if b.kind == .other { editorTab = 1 }

        case let .create(bId, kind, presetDevice):
            bridgeId = bId
            selectedKind = kind
            isEnabled = true
            applyTemplate(for: kind, presetDevice: presetDevice)
        }
    }

    private func applyTemplate(for kind: BridgeAutomationKind, presetDevice: HueDevice?) {
        let defaultRoom = bridgeRooms.first.map { [HueGroupRef(rid: $0.id, rtype: $0.isZone ? "zone" : "room")] } ?? []
        switch kind {
        case .motionSensor:
            selectedScriptId = BridgeAutomationConfigCodec.hueAccessoriesScriptId
            let sensor = presetDevice ?? bridgeMotionDevices.first
            if name.isEmpty { name = sensor.map { "\($0.name) Motion" } ?? "Motion Automation" }
            let cfg = MotionAutomationConfig(
                sourceDeviceId: sensor?.id ?? "",
                motionServiceId: sensor?.motionResourceId ?? "",
                lightLevelServiceId: sensor?.lightLevelResourceId,
                daylightEnabled: false,
                darkThreshold: 65534,
                daylightOffset: 7000,
                whereGroups: defaultRoom
            )
            motionConfig = cfg
            rawJSON = BridgeAutomationConfigCodec.encodeMotionConfig(cfg)

        case .wakeUp:
            selectedScriptId = BridgeAutomationConfigCodec.wakeUpScriptId
            if name.isEmpty { name = "Wake Up" }
            let cfg = WakeUpAutomationConfig(whereGroups: defaultRoom)
            wakeUpConfig = cfg
            rawJSON = BridgeAutomationConfigCodec.encodeWakeUpConfig(cfg)

        case .goToSleep:
            selectedScriptId = BridgeAutomationConfigCodec.goToSleepScriptId
            if name.isEmpty { name = "Go to Sleep" }
            let cfg = GoToSleepAutomationConfig(whereGroups: defaultRoom)
            goToSleepConfig = cfg
            rawJSON = BridgeAutomationConfigCodec.encodeGoToSleepConfig(cfg)

        case .schedule:
            selectedScriptId = BridgeAutomationConfigCodec.scheduleScriptId
            if name.isEmpty { name = "Schedule" }
            let cfg = ScheduleAutomationConfig(whereGroups: defaultRoom)
            scheduleConfig = cfg
            rawJSON = BridgeAutomationConfigCodec.encodeScheduleConfig(cfg)

        case .timer:
            selectedScriptId = BridgeAutomationConfigCodec.timerScriptId
            if name.isEmpty { name = "Timer" }
            let cfg = TimerAutomationConfig(whereGroups: defaultRoom)
            timerConfig = cfg
            rawJSON = BridgeAutomationConfigCodec.encodeTimerConfig(cfg)

        case .switchButton:
            selectedScriptId = BridgeAutomationConfigCodec.hueAccessoriesScriptId
            let swDev = presetDevice ?? bridgeSwitchDevices.first
            if name.isEmpty { name = swDev.map { "\($0.name) Switch" } ?? "Switch Automation" }
            let btnIds = (swDev?.buttonResourceIds.isEmpty == false) ? (swDev?.buttonResourceIds ?? []) : []
            let buttons = btnIds.map { btnId in
                SwitchButtonConfig(
                    id: btnId,
                    whereGroups: defaultRoom,
                    withOffEnabled: true,
                    slots: [
                        SwitchTimeslot(
                            startHour: 7,
                            startMinute: 0,
                            actions: Array(repeating: .lastOn, count: max(1, defaultRoom.count))
                        )
                    ]
                )
            }
            let cfg = SwitchAutomationConfig(
                deviceId: swDev?.id ?? "",
                modelId: swDev?.modelId ?? "",
                buttons: buttons
            )
            switchConfig = cfg
            rawJSON = BridgeAutomationConfigCodec.encodeSwitchConfig(cfg)

        case .other:
            selectedScriptId = bridgeScripts.first?.id ?? BridgeAutomationConfigCodec.scheduleScriptId
            if name.isEmpty { name = "Custom Automation" }
            rawJSON = "{\n  \"where\": []\n}"
            editorTab = 1
        }
    }

    private func syncVisualFromRawJSON(_ json: String) {
        switch selectedKind {
        case .motionSensor:
            motionConfig = BridgeAutomationConfigCodec.decodeMotionConfig(from: json)
        case .switchButton:
            switchConfig = BridgeAutomationConfigCodec.decodeSwitchConfig(from: json)
        case .wakeUp:
            wakeUpConfig = BridgeAutomationConfigCodec.decodeWakeUpConfig(from: json)
        case .goToSleep:
            goToSleepConfig = BridgeAutomationConfigCodec.decodeGoToSleepConfig(from: json)
        case .schedule:
            scheduleConfig = BridgeAutomationConfigCodec.decodeScheduleConfig(from: json)
        case .timer:
            timerConfig = BridgeAutomationConfigCodec.decodeTimerConfig(from: json)
        case .other:
            break
        }
    }

    private func encodeVisualConfigurationJSON() -> String {
        switch selectedKind {
        case .motionSensor:
            if let cfg = motionConfig {
                return BridgeAutomationConfigCodec.encodeMotionConfig(cfg, mergingInto: originalJSON)
            }
        case .switchButton:
            if let cfg = switchConfig {
                return BridgeAutomationConfigCodec.encodeSwitchConfig(cfg, mergingInto: originalJSON)
            }
        case .wakeUp:
            if let cfg = wakeUpConfig {
                return BridgeAutomationConfigCodec.encodeWakeUpConfig(cfg, mergingInto: originalJSON)
            }
        case .goToSleep:
            if let cfg = goToSleepConfig {
                return BridgeAutomationConfigCodec.encodeGoToSleepConfig(cfg, mergingInto: originalJSON)
            }
        case .schedule:
            if let cfg = scheduleConfig {
                return BridgeAutomationConfigCodec.encodeScheduleConfig(cfg, mergingInto: originalJSON)
            }
        case .timer:
            if let cfg = timerConfig {
                return BridgeAutomationConfigCodec.encodeTimerConfig(cfg, mergingInto: originalJSON)
            }
        case .other:
            break
        }
        return rawJSON
    }

    private func currentConfigurationJSON() -> String {
        if editorTab == 1 || selectedKind == .other {
            return rawJSON
        }
        return encodeVisualConfigurationJSON()
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let configJSON = currentConfigurationJSON()

        let err: String?
        switch mode {
        case let .edit(b):
            err = await store.updateBridgeBehavior(
                behaviorId: b.id,
                name: trimmedName,
                enabled: isEnabled,
                configurationJSON: configJSON
            )
        case .create:
            err = await store.createBridgeBehavior(
                bridgeId: bridgeId,
                scriptId: selectedScriptId,
                name: trimmedName,
                enabled: isEnabled,
                configurationJSON: configJSON
            )
        }

        isSaving = false
        if let err {
            errorMessage = err
        } else {
            onDismiss()
        }
    }
}

// MARK: - Reusable Sub-Controls

private struct GroupMultiSelector: View {
    let title: String
    let rooms: [HueRoom]
    @Binding var selected: [HueGroupRef]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.secondary)
            if rooms.isEmpty {
                Text("No rooms or zones available on this bridge.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    ForEach(rooms) { room in
                        let isSelected = selected.contains(where: { $0.rid == room.id })
                        Button {
                            if isSelected {
                                if selected.count > 1 {
                                    selected.removeAll { $0.rid == room.id }
                                }
                            } else {
                                selected.append(HueGroupRef(rid: room.id, rtype: room.isZone ? "zone" : "room"))
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? LumenTheme.accent : .secondary)
                                Text(room.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? LumenTheme.accent.opacity(0.16) : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(isSelected ? LumenTheme.accent : Color.primary.opacity(0.1), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
    }
}

private struct TimeHourMinutePicker: View {
    @Binding var hour: Int
    @Binding var minute: Int

    var body: some View {
        HStack(spacing: 4) {
            Picker("Hour", selection: $hour) {
                ForEach(0..<24, id: \.self) { h in
                    Text(String(format: "%02d", h)).tag(h)
                }
            }
            .labelsHidden()
            .frame(width: 62)

            Text(":").font(.system(size: 13, weight: .bold, design: .monospaced))

            Picker("Minute", selection: $minute) {
                ForEach(stride(from: 0, to: 60, by: 5).map { $0 }, id: \.self) { m in
                    Text(String(format: "%02d", m)).tag(m)
                }
            }
            .labelsHidden()
            .frame(width: 62)
        }
    }
}

private struct WeekdaySelector: View {
    @Binding var days: [HueWeekday]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(HueWeekday.allCases) { day in
                let isOn = days.contains(day)
                Button {
                    if isOn {
                        days.removeAll { $0 == day }
                    } else {
                        days.append(day)
                    }
                } label: {
                    Text(day.shortLabel)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            isOn ? LumenTheme.accent.opacity(0.22) : Color.primary.opacity(0.06),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().stroke(isOn ? LumenTheme.accent : Color.primary.opacity(0.12), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct BehaviorActionPicker: View {
    @Binding var action: HueBehaviorAction
    let scenes: [HueScene]

    private var selectedTag: String {
        switch action {
        case .lastOn: return "last_on"
        case .allOff: return "all_off"
        case .doNothing: return "do_nothing"
        case let .scene(rid): return "scene:\(rid)"
        }
    }

    var body: some View {
        Picker("Action", selection: Binding(
            get: { selectedTag },
            set: { tag in
                switch tag {
                case "last_on": action = .lastOn
                case "all_off": action = .allOff
                case "do_nothing": action = .doNothing
                default:
                    if tag.hasPrefix("scene:") {
                        action = .scene(rid: String(tag.dropFirst(6)))
                    }
                }
            }
        )) {
            Text("Last On State").tag("last_on")
            Text("Turn Off").tag("all_off")
            Text("Do Nothing").tag("do_nothing")
            if !scenes.isEmpty {
                Divider()
                ForEach(scenes) { sc in
                    Text("Scene: \(sc.name)").tag("scene:\(sc.id)")
                }
            }
        }
        .labelsHidden()
    }
}
