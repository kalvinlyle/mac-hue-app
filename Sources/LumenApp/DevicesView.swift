import LumenCore
import SwiftUI

struct DevicesView: View {
    @ObservedObject var store: LumenStore
    @State private var categoryFilter: HueDeviceCategory? = nil
    @State private var searchText: String = ""
    @State private var editorMode: BehaviorEditorMode? = nil

    private var filteredDevices: [HueDevice] {
        store.devices.filter { dev in
            if let cat = categoryFilter, dev.category != cat { return false }
            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                let q = searchText.lowercased()
                let match = dev.name.lowercased().contains(q)
                    || dev.productName.lowercased().contains(q)
                    || (dev.roomName?.lowercased().contains(q) ?? false)
                    || dev.modelId.lowercased().contains(q)
                if !match { return false }
            }
            return true
        }
    }

    var body: some View {
        Group {
            if !store.hasPairedBridge {
                ScrollView {
                    BridgeSetupInlineView(store: store)
                        .padding(24)
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    // Header
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Devices")
                                .font(.system(size: 22, weight: .bold))
                            Text("Every Hue light, plug, motion sensor, switch, and bridge on your account.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Refresh") {
                            Task { await store.refreshRealBridges() }
                        }
                        .buttonStyle(.bordered)
                    }

                    // Filter Bar
                    HStack(spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                CategoryChip(label: "All (\(store.devices.count))", isSelected: categoryFilter == nil) {
                                    categoryFilter = nil
                                }
                                ForEach(HueDeviceCategory.allCases, id: \.self) { cat in
                                    let count = store.devices.filter { $0.category == cat }.count
                                    if count > 0 {
                                        CategoryChip(label: "\(cat.rawValue) (\(count))", isSelected: categoryFilter == cat) {
                                            categoryFilter = cat
                                        }
                                    }
                                }
                            }
                        }

                        TextField("Search devices…", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                    }

                    if filteredDevices.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(store.devices.isEmpty ? "No devices loaded from your bridge yet." : "No devices match this filter.")
                                .font(.system(size: 14, weight: .semibold))
                            if store.devices.isEmpty {
                                Button("Refresh from Bridge") {
                                    Task { await store.refreshRealBridges() }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(LumenTheme.accent)
                            }
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                        Spacer()
                    } else {
                        // Master-detail split
                        HStack(alignment: .top, spacing: 16) {
                            // Left: Device List
                            ScrollView {
                                VStack(spacing: 8) {
                                    ForEach(filteredDevices) { dev in
                                        DeviceListRow(
                                            device: dev,
                                            isSelected: (store.selectedDevice?.id == dev.id),
                                            linkedCount: store.behaviors(forDevice: dev).count
                                        )
                                        .onTapGesture {
                                            store.selectedDeviceId = dev.id
                                        }
                                    }
                                }
                            }
                            .frame(width: 300)

                            // Right: Device Inspector
                            ScrollView {
                                if let selected = filteredDevices.first(where: { $0.id == store.selectedDeviceId }) ?? filteredDevices.first {
                                    DeviceInspectorView(
                                        device: selected,
                                        store: store,
                                        onEditBehavior: { b in editorMode = .edit(b) },
                                        onCreateBehaviorForDevice: { dev in
                                            let kind: BridgeAutomationKind
                                            if dev.motionResourceId != nil {
                                                kind = .motionSensor
                                            } else if !dev.buttonResourceIds.isEmpty {
                                                kind = .switchButton
                                            } else {
                                                kind = .schedule
                                            }
                                            editorMode = .create(bridgeId: dev.bridgeId, initialKind: kind, presetDevice: dev)
                                        }
                                    )
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(24)
            }
        }
        .sheet(item: $editorMode) { mode in
            BehaviorEditorSheet(store: store, mode: mode) {
                editorMode = nil
            }
        }
    }
}

private struct CategoryChip: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    isSelected ? LumenTheme.accent.opacity(0.22) : Color.primary.opacity(0.06),
                    in: Capsule()
                )
                .overlay(
                    Capsule().stroke(isSelected ? LumenTheme.accent : Color.primary.opacity(0.1), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct DeviceListRow: View {
    let device: HueDevice
    let isSelected: Bool
    let linkedCount: Int

    private var iconName: String {
        switch device.category {
        case .motionSensor: return "sensor.tag.radiowaves.forward.fill"
        case .switchButton: return "switch.2"
        case .light: return "lightbulb.fill"
        case .plug: return "powerplug.fill"
        case .bridge: return "wifi.router.fill"
        case .other: return "cpu"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 14))
                .foregroundStyle(device.isReachable ? LumenTheme.accent : .secondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if device.motionDetected == true {
                        StatusDot(color: LumenTheme.warning, glowing: true)
                    }
                }
                Text(device.summarySubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                if let pct = device.batteryPercent {
                    Text("\(pct)%")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(pct <= 20 ? LumenTheme.danger : .secondary)
                }
                if linkedCount > 0 {
                    PillBadge(text: "\(linkedCount) rule\(linkedCount == 1 ? "" : "s")", tint: LumenTheme.info)
                }
            }
        }
        .padding(10)
        .background(
            isSelected ? Color.primary.opacity(0.09) : Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? LumenTheme.accent : Color.primary.opacity(0.1), lineWidth: isSelected ? 1.5 : 1)
        )
    }
}

private struct DeviceInspectorView: View {
    let device: HueDevice
    @ObservedObject var store: LumenStore
    let onEditBehavior: (BridgeBehaviorInstance) -> Void
    let onCreateBehaviorForDevice: (HueDevice) -> Void

    @State private var editedName: String = ""

    private var linkedBehaviors: [BridgeBehaviorInstance] {
        store.behaviors(forDevice: device)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Identity & Rename Header
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(device.name)
                                .font(.system(size: 18, weight: .bold))
                            PillBadge(text: device.category.singularLabel, tint: LumenTheme.accent)
                            PillBadge(
                                text: device.isReachable ? "Connected" : device.zigbeeStatus,
                                tint: device.isReachable ? LumenTheme.success : LumenTheme.danger
                            )
                        }
                        Text("\(device.productName) · Model \(device.modelId.isEmpty ? "—" : device.modelId) · FW \(device.softwareVersion.isEmpty ? "—" : device.softwareVersion) · \(device.bridgeName)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    if device.category != .bridge {
                        Button {
                            store.identifyDevice(device.id)
                        } label: {
                            Label("Identify", systemImage: "sparkle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Blink / identify this physical device")
                    }
                }

                // Rename row
                HStack(spacing: 8) {
                    Text("Name:")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("Device Name", text: $editedName)
                        .textFieldStyle(.roundedBorder)
                    Button("Save Name") {
                        store.renameDevice(device.id, to: editedName)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(LumenTheme.accent)
                    .controlSize(.small)
                    .disabled(
                        editedName.trimmingCharacters(in: .whitespaces).isEmpty
                        || editedName.trimmingCharacters(in: .whitespaces) == device.name
                    )
                }

                // Live Telemetry Pills
                HStack(spacing: 10) {
                    if let roomName = device.roomName {
                        TelemetryBadge(label: "ROOM", value: roomName)
                    }
                    if let pct = device.batteryPercent {
                        TelemetryBadge(label: "BATTERY", value: "\(pct)%")
                    }
                    if let temp = device.temperatureC {
                        TelemetryBadge(label: "TEMPERATURE", value: String(format: "%.1f °C", temp))
                    }
                    if let lux = device.ambientLux {
                        TelemetryBadge(label: "AMBIENT LIGHT", value: String(format: "%.0f lux", lux))
                    }
                    if let detected = device.motionDetected {
                        TelemetryBadge(label: "MOTION", value: detected ? "Detected" : "Clear")
                    }
                }
            }
            .padding(16)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))

            // Motion / Sensor Settings Card
            if device.motionResourceId != nil || device.lightLevelResourceId != nil || device.temperatureResourceId != nil {
                VStack(alignment: .leading, spacing: 12) {
                    Text("SENSOR SETTINGS")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)

                    if device.motionResourceId != nil {
                        Toggle("Motion Sensor Enabled", isOn: Binding(
                            get: { device.motionEnabled ?? true },
                            set: { store.setMotionSensorEnabled(device.id, enabled: $0) }
                        ))
                        .font(.system(size: 13, weight: .medium))

                        if let sens = device.motionSensitivity {
                            let maxSens = max(1, device.motionSensitivityMax ?? 4)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Motion Sensitivity")
                                        .font(.system(size: 12.5, weight: .medium))
                                    Spacer()
                                    Text("\(sensitivityLabel(sens, max: maxSens)) (\(sens)/\(maxSens))")
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Slider(
                                    value: Binding(
                                        get: { Double(sens) },
                                        set: { store.setMotionSensitivity(device.id, sensitivity: Int($0.rounded())) }
                                    ),
                                    in: 0...Double(maxSens),
                                    step: 1
                                )
                                .tint(LumenTheme.accent)
                            }
                        }
                    }

                    if device.lightLevelResourceId != nil {
                        Divider()
                        Toggle("Ambient Light Level Sensor Enabled", isOn: Binding(
                            get: { device.lightLevelEnabled ?? true },
                            set: { store.setLightLevelSensorEnabled(device.id, enabled: $0) }
                        ))
                        .font(.system(size: 13, weight: .medium))
                    }

                    if device.temperatureResourceId != nil {
                        Divider()
                        Toggle("Temperature Sensor Enabled", isOn: Binding(
                            get: { device.temperatureEnabled ?? true },
                            set: { store.setTemperatureSensorEnabled(device.id, enabled: $0) }
                        ))
                        .font(.system(size: 13, weight: .medium))
                    }
                }
                .padding(16)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            }

            // Light / Plug Direct Controls Card
            if let pair = store.lightAndRoom(forDevice: device) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("LIGHT / PLUG CONTROL")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { pair.light.isOn },
                            set: { _ in store.toggleLight(roomId: pair.room.id, lightId: pair.light.id) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }

                    if let bri = pair.light.brightness {
                        HStack(spacing: 10) {
                            Text("Brightness")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 75, alignment: .leading)
                            Slider(
                                value: Binding(
                                    get: { Double(pair.light.isOn ? bri : 1) },
                                    set: { store.setLightBrightness(roomId: pair.room.id, lightId: pair.light.id, brightness: Int($0.rounded())) }
                                ),
                                in: 1...100
                            )
                            .tint(pair.light.hexColor.map { Color(hex: $0) } ?? LumenTheme.accent)
                            Text(pair.light.isOn ? "\(bri)%" : "Off")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 36, alignment: .trailing)
                        }
                    }

                    if pair.light.supportsColor {
                        HStack(spacing: 8) {
                            Text("Color")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 75, alignment: .leading)
                            ForEach(LumenTheme.colorSwatches, id: \.hex) { sw in
                                Button {
                                    store.setLightColor(roomId: pair.room.id, lightId: pair.light.id, hex: sw.hex)
                                } label: {
                                    Circle()
                                        .fill(Color(hex: sw.hex))
                                        .frame(width: 19, height: 19)
                                        .overlay(
                                            Circle().stroke(
                                                pair.light.hexColor?.lowercased() == sw.hex.lowercased() ? Color.primary : Color.clear,
                                                lineWidth: 2
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(sw.label)
                            }
                        }
                    }

                    if pair.light.supportsKelvin {
                        HStack(spacing: 10) {
                            Text("White")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 75, alignment: .leading)
                            if let k = pair.light.kelvin {
                                Slider(
                                    value: Binding(
                                        get: { Double(k) },
                                        set: { store.setLightKelvin(roomId: pair.room.id, lightId: pair.light.id, kelvin: Int($0.rounded())) }
                                    ),
                                    in: 2000...6500,
                                    step: 100
                                )
                                .tint(LumenTheme.accent)
                                Text("\(k)K")
                                    .font(.system(size: 12, design: .monospaced))
                                    .frame(width: 48, alignment: .trailing)
                            } else {
                                Button("Switch to White Mode (3000K)") {
                                    store.setLightKelvin(roomId: pair.room.id, lightId: pair.light.id, kelvin: 3000)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(16)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            }

            // Linked Bridge Automations Card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("DEVICE AUTOMATIONS (\(linkedBehaviors.count))")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text("Hue Bridge automations triggered by or linked to this device.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if device.motionResourceId != nil {
                        Button("+ New Motion Automation") {
                            onCreateBehaviorForDevice(device)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LumenTheme.accent)
                        .controlSize(.small)
                    } else if !device.buttonResourceIds.isEmpty {
                        Button("+ New Switch Automation") {
                            onCreateBehaviorForDevice(device)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LumenTheme.accent)
                        .controlSize(.small)
                    }
                }

                if linkedBehaviors.isEmpty {
                    Text("No bridge automations linked to this device yet.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(10)
                } else {
                    ForEach(linkedBehaviors) { b in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(b.name)
                                        .font(.system(size: 13, weight: .semibold))
                                    PillBadge(text: b.kind.rawValue, tint: LumenTheme.info)
                                }
                                let roomNames = b.targetRoomIds.compactMap { rid in
                                    store.rooms.first(where: { $0.id == rid })?.name
                                }
                                Text(roomNames.isEmpty ? "Status: \(b.status)" : "Controls: \(roomNames.joined(separator: ", ")) · \(b.status)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Edit") {
                                onEditBehavior(b)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Toggle("", isOn: Binding(
                                get: { b.isEnabled },
                                set: { _ in store.toggleBridgeBehavior(b.id) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(16)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
        .onAppear { editedName = device.name }
        .onChange(of: device.id) { _, _ in editedName = device.name }
    }

    private func sensitivityLabel(_ val: Int, max: Int) -> String {
        if val == 0 { return "Low" }
        if val >= max { return "Very High" }
        if Double(val) / Double(max) >= 0.7 { return "High" }
        return "Medium"
    }
}

private struct TelemetryBadge: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}
