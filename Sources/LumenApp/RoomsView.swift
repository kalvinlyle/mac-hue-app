import LumenCore
import SwiftUI

struct RoomsView: View {
    @ObservedObject var store: LumenStore
    var openPairing: () -> Void
    @State private var bridgeFilter: String = "all"
    @State private var sceneEditorMode: SceneEditorMode?
    @State private var pendingDeleteScene: HueScene?

    private var filteredRooms: [HueRoom] {
        store.rooms.filter { bridgeFilter == "all" || $0.bridgeId == bridgeFilter }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !store.hasPairedBridge {
                    BridgeSetupInlineView(store: store)
                } else {
                    // Header bar
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Rooms & Lights")
                                .font(.system(size: 22, weight: .bold))
                            Text("Live control over your local Philips Hue network via HTTPS CLIP v2.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()

                        if store.bridges.count > 1 {
                            Picker("Bridge", selection: $bridgeFilter) {
                                Text("All Bridges").tag("all")
                                ForEach(store.bridges) { b in
                                    Text(b.name).tag(b.id)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 320)
                        }

                        Button("Refresh") {
                            Task { await store.refreshRealBridges() }
                        }
                        .buttonStyle(.bordered)

                        if !store.rooms.isEmpty {
                            Button("All Off") {
                                store.allLightsOff()
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if store.rooms.isEmpty {
                        let needsPairing = store.bridges.first(where: { $0.status == .pairing })
                        VStack(alignment: .leading, spacing: 10) {
                            if let bridge = needsPairing {
                                Text("\(bridge.name) needs to be paired once")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("Previous macOS Keychain access was bound to an older build signature. Click below and press the physical button on \(bridge.name) (\(bridge.ipAddress)) — your key will now persist across updates.")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                Button("Pair \(bridge.name)") {
                                    openPairing()
                                    store.startPairing(ipAddress: bridge.ipAddress, preferredName: bridge.name)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(LumenTheme.accent)
                            } else {
                                Text("No rooms or zones loaded from your bridge yet.")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("Lumen syncs automatically over HTTPS SSE. If your bridge was just added or woke up, click Refresh.")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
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
                    } else {
                        // Room cards grid
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                            ForEach(filteredRooms) { room in
                                RoomCardView(
                                    room: room,
                                    isSelected: room.id == store.selectedRoomId,
                                    store: store
                                )
                                .onTapGesture {
                                    store.selectedRoomId = room.id
                                }
                            }
                        }

                        if let room = store.selectedRoom {
                            RoomInspectorView(
                                room: room,
                                store: store,
                                onCreateScene: { sceneEditorMode = .create(roomId: room.id) },
                                onEditScene: { scene in sceneEditorMode = .edit(scene: scene) },
                                onDeleteScene: { scene in pendingDeleteScene = scene }
                            )
                        }
                    }
                }
            }
            .padding(24)
        }
        .sheet(item: $sceneEditorMode) { mode in
            SceneEditorSheet(store: store, mode: mode) {
                sceneEditorMode = nil
            }
        }
        .alert(
            "Delete Scene?",
            isPresented: Binding(
                get: { pendingDeleteScene != nil },
                set: { if !$0 { pendingDeleteScene = nil } }
            ),
            presenting: pendingDeleteScene
        ) { scene in
            Button("Cancel", role: .cancel) {
                pendingDeleteScene = nil
            }
            Button("Delete", role: .destructive) {
                store.deleteScene(scene.id)
                pendingDeleteScene = nil
            }
        } message: { scene in
            Text("Delete \"\(scene.name)\" from your Hue Bridge? This cannot be undone.")
        }
    }
}

private struct RoomCardView: View {
    let room: HueRoom
    let isSelected: Bool
    @ObservedObject var store: LumenStore

    private var activeScene: HueScene? {
        store.scenes.first(where: { $0.id == room.activeSceneId })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(room.name)
                        .font(.system(size: 14.5, weight: .semibold))
                    Text("\(room.activeLightCount)/\(room.lights.count) lights · \(room.bridgeName)\(room.isZone ? " · Zone" : "")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { room.isOn },
                    set: { _ in store.toggleRoom(room.id) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
            }

            if let bri = room.brightness {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { Double(room.isOn ? bri : 1) },
                            set: { store.setRoomBrightness(room.id, targetAverage: Int($0.rounded())) }
                        ),
                        in: 1...100
                    )
                    .tint(room.primaryGlowHex.map { Color(hex: $0) } ?? LumenTheme.accent)

                    Text(room.isOn ? "\(bri)%" : "Off")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            HStack {
                if let sc = activeScene {
                    PillBadge(
                        text: sc.name + (sc.isDynamic ? " ✦" : ""),
                        tint: sc.isDynamic ? LumenTheme.accent : .secondary
                    )
                } else {
                    PillBadge(text: room.isOn ? "On" : "Off", tint: .secondary)
                }
                Spacer()
                HStack(spacing: 4) {
                    ForEach(room.lights.prefix(6)) { light in
                        Circle()
                            .fill(light.isOn ? (light.hexColor.map { Color(hex: $0) } ?? Color.primary.opacity(0.65)) : Color.secondary.opacity(0.3))
                            .frame(width: 9, height: 9)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? Color.primary.opacity(0.08) : Color.primary.opacity(0.04))
        )
        .overlay(alignment: .top) {
            if room.isOn, let glow = room.primaryGlowHex {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(hex: glow))
                    .frame(height: 3)
                    .padding(.horizontal, 8)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? LumenTheme.accent : Color.primary.opacity(0.1), lineWidth: isSelected ? 1.5 : 1)
        )
    }
}

private struct RoomInspectorView: View {
    let room: HueRoom
    @ObservedObject var store: LumenStore
    let onCreateScene: () -> Void
    let onEditScene: (HueScene) -> Void
    let onDeleteScene: (HueScene) -> Void

    private var roomScenes: [HueScene] {
        store.scenes(forRoom: room)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(room.name)
                            .font(.system(size: 17, weight: .bold))
                        PillBadge(text: room.bridgeName, tint: LumenTheme.info)
                    }
                    Text(store.dimmingMode == .proportional
                         ? "Proportional Dimming: dragging the room slider preserves each bulb's relative brightness offset."
                         : "Match All: dragging the room slider sets every bulb to the same brightness.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Picker("Dimming Mode", selection: $store.dimmingMode) {
                    ForEach(DimmingMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)

                Button("+ Save Scene", action: onCreateScene)
                    .buttonStyle(.borderedProminent)
                    .tint(LumenTheme.accent)
                    .controlSize(.small)
            }

            Divider()

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("INDIVIDUAL LIGHTS (\(room.lights.count))")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)

                    ForEach(room.lights) { light in
                        LightControlRow(roomId: room.id, light: light, store: store)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("BRIDGE SCENES (\(roomScenes.count))")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("✦ = Dynamic")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if roomScenes.isEmpty {
                        Text("No scenes saved for this room on your bridge yet. Use + Save Scene to create one.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(10)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(roomScenes) { scene in
                                let isActive = room.activeSceneId == scene.id
                                ZStack(alignment: .topTrailing) {
                                    Button {
                                        store.applyScene(scene.id, toRoom: room.id)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            if !scene.paletteHex.isEmpty {
                                                HStack(spacing: 4) {
                                                    ForEach(Array(scene.paletteHex.prefix(4).enumerated()), id: \.offset) { _, hex in
                                                        Circle()
                                                            .fill(Color(hex: hex))
                                                            .frame(width: 10, height: 10)
                                                    }
                                                }
                                            }
                                            HStack {
                                                Text(scene.name)
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .lineLimit(1)
                                                if scene.isDynamic {
                                                    Text("✦")
                                                        .foregroundStyle(LumenTheme.accent)
                                                }
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(10)
                                        .background(
                                            isActive ? LumenTheme.accent.opacity(0.16) : Color.primary.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 8)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(isActive ? LumenTheme.accent : Color.primary.opacity(0.1), lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)

                                    HStack(spacing: 4) {
                                        Button {
                                            onEditScene(scene)
                                        } label: {
                                            Image(systemName: "pencil")
                                                .font(.system(size: 10))
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(.secondary)
                                        .help("Edit scene")

                                        Button {
                                            onDeleteScene(scene)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 10))
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(.secondary)
                                        .help("Delete scene from bridge")
                                    }
                                    .padding(6)
                                }
                                .contextMenu {
                                    Button("Apply Scene") {
                                        store.applyScene(scene.id, toRoom: room.id)
                                    }
                                    Button("Edit Scene…") {
                                        onEditScene(scene)
                                    }
                                    Button("Duplicate Scene") {
                                        store.duplicateScene(scene.id)
                                    }
                                    if store.rooms.count > 1 {
                                        Menu("Copy to Room") {
                                            ForEach(store.rooms.filter { $0.id != room.id }) { dest in
                                                Button(dest.name) {
                                                    store.duplicateScene(scene.id, targetRoomId: dest.id)
                                                }
                                            }
                                        }
                                    }
                                    Divider()
                                    Button("Delete Scene…", role: .destructive) {
                                        onDeleteScene(scene)
                                    }
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Dynamic Scene Speed")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text("\(Int(store.dynamicSpeed * 100))%")
                                .font(.system(size: 11.5, design: .monospaced).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $store.dynamicSpeed, in: 0.1...1.0)
                            .tint(LumenTheme.accent)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                .frame(width: 300, alignment: .leading)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
    }
}

private struct LightControlRow: View {
    let roomId: String
    let light: HueLight
    @ObservedObject var store: LumenStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(light.isOn ? (light.hexColor.map { Color(hex: $0) } ?? Color.primary.opacity(0.7)) : Color.clear)
                    .overlay(Circle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
                    .frame(width: 13, height: 13)
                Text(light.name)
                    .font(.system(size: 13, weight: .semibold))
                if let kelvin = light.kelvin {
                    Text("\(String(kelvin))K")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if !light.isReachable {
                    PillBadge(text: "Unreachable", tint: LumenTheme.danger)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { light.isOn },
                    set: { _ in store.toggleLight(roomId: roomId, lightId: light.id) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }

            if let bri = light.brightness {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { Double(light.isOn ? bri : 1) },
                            set: { store.setLightBrightness(roomId: roomId, lightId: light.id, brightness: Int($0.rounded())) }
                        ),
                        in: 1...100
                    )
                    .tint(light.hexColor.map { Color(hex: $0) } ?? LumenTheme.accent)

                    Text(light.isOn ? "\(bri)%" : "Off")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            if light.supportsColor || light.supportsKelvin {
                HStack(spacing: 8) {
                    if light.supportsColor {
                        HStack(spacing: 5) {
                            ForEach(LumenTheme.colorSwatches, id: \.hex) { sw in
                                Button {
                                    store.setLightColor(roomId: roomId, lightId: light.id, hex: sw.hex)
                                } label: {
                                    Circle()
                                        .fill(Color(hex: sw.hex))
                                        .frame(width: 17, height: 17)
                                        .overlay(
                                            Circle().stroke(
                                                light.hexColor?.lowercased() == sw.hex.lowercased() ? Color.primary : Color.clear,
                                                lineWidth: 2
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(sw.label)
                            }
                        }
                    }
                    Spacer()
                    if light.supportsKelvin {
                        if let currentKelvin = light.kelvin {
                            HStack(spacing: 4) {
                                Text("K")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Slider(
                                    value: Binding(
                                        get: { Double(currentKelvin) },
                                        set: { store.setLightKelvin(roomId: roomId, lightId: light.id, kelvin: Int($0.rounded())) }
                                    ),
                                    in: 2000...6500,
                                    step: 100
                                )
                                .frame(width: 105)
                                .tint(LumenTheme.accent)
                            }
                        } else {
                            Button("White Mode") {
                                store.setLightKelvin(roomId: roomId, lightId: light.id, kelvin: 3000)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }

            if light.isGradient && !light.gradientStops.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Gradient Studio (\(light.gradientStops.count) stops · CLIP v2)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("+ Stop") {
                            store.addGradientStop(roomId: roomId, lightId: light.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(light.gradientStops.count >= 5)
                    }

                    LinearGradient(
                        colors: light.gradientStops.map { Color(hex: $0) },
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 14)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 1))

                    HStack(spacing: 6) {
                        ForEach(Array(light.gradientStops.enumerated()), id: \.offset) { idx, hex in
                            HStack(spacing: 4) {
                                ColorPicker(
                                    "",
                                    selection: Binding(
                                        get: { Color(hex: hex) },
                                        set: { store.setGradientStop(roomId: roomId, lightId: light.id, index: idx, hex: $0.toHexString()) }
                                    ),
                                    supportsOpacity: false
                                )
                                .labelsHidden()
                                Text("S\(idx + 1)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                if light.gradientStops.count > 2 {
                                    Button {
                                        store.removeGradientStop(roomId: roomId, lightId: light.id, index: idx)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .padding(8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}
