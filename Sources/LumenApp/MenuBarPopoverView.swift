import AppKit
import LumenCore
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var store: LumenStore
    var openStudio: () -> Void
    var openPairing: () -> Void
    @State private var expandedRoomIds: Set<String> = []
    @State private var showingQuickSettings: Bool = false
    @State private var launchAtLogin: Bool = MacSystemMonitor.isLaunchAtLoginEnabled()

    private var headerDotColor: Color {
        guard store.hasPairedBridge else { return LumenTheme.warning }
        if store.bridges.contains(where: { $0.status == .connected }) { return LumenTheme.success }
        if store.bridges.contains(where: { $0.status == .pairing || $0.status == .reconnecting }) { return LumenTheme.warning }
        return LumenTheme.danger
    }

    private var headerStatusText: String {
        guard store.hasPairedBridge else { return "No Bridge Paired" }
        let connectedCount = store.bridges.filter { $0.status == .connected }.count
        if connectedCount > 0 {
            return "\(connectedCount) Bridge\(connectedCount == 1 ? "" : "s") · SSE Live"
        }
        if store.bridges.contains(where: { $0.status == .pairing }) {
            return "Pairing Required"
        }
        if store.bridges.contains(where: { $0.status == .reconnecting }) {
            return "Reconnecting…"
        }
        return "Bridge Offline"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                StatusDot(
                    color: headerDotColor,
                    glowing: headerDotColor == LumenTheme.success
                )
                Text(headerStatusText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showingQuickSettings.toggle()
                    }
                } label: {
                    Image(systemName: showingQuickSettings ? "slider.horizontal.3" : "gearshape")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(showingQuickSettings ? LumenTheme.accent : .primary)
                .controlSize(.small)
                .help(showingQuickSettings ? "Back to Controls" : "Quick Settings")

                if !store.rooms.isEmpty && !showingQuickSettings {
                    Button("All Off") {
                        store.allLightsOff()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button("Studio") {
                    openStudio()
                }
                .buttonStyle(.borderedProminent)
                .tint(LumenTheme.accent)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if showingQuickSettings {
                quickSettingsBody
            } else {
                controlsBody
            }

            Divider()

            // Footer
            HStack {
                Text("⌃⌥0 All Off")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(showingQuickSettings ? "Controls" : "Quick Settings") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showingQuickSettings.toggle()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LumenTheme.accent)

                Text("·").foregroundStyle(.secondary)

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 348)
    }

    // MARK: - Quick Settings Panel

    private var quickSettingsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("DIMMING MODE")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    Picker("Dimming Mode", selection: $store.dimmingMode) {
                        ForEach(DimmingMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(store.dimmingMode == .proportional
                         ? "Preserves relative brightness between bulbs in a room."
                         : "Sets every bulb in a room to the same level.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("DYNAMIC SCENE SPEED")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(store.dynamicSpeed * 100))%")
                            .font(.system(size: 11, design: .monospaced).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $store.dynamicSpeed, in: 0.1...1.0)
                        .tint(LumenTheme.accent)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Circadian respects manual overrides", isOn: $store.circadianRespectManualOverrides)
                        .font(.system(size: 12))
                        .controlSize(.small)

                    Toggle("Launch Lumen at Login", isOn: $launchAtLogin)
                        .font(.system(size: 12))
                        .controlSize(.small)
                        .onChange(of: launchAtLogin) { _, next in
                            MacSystemMonitor.setLaunchAtLogin(next)
                        }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("BRIDGE ACTIONS")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Button {
                            Task { await store.refreshRealBridges() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!store.hasPairedBridge)

                        Button {
                            openPairing()
                        } label: {
                            Label("Pair Bridge", systemImage: "wifi")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if store.hasPairedBridge {
                        Button {
                            if let url = store.exportBackupJSON() {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            }
                        } label: {
                            Label("Backup Bridges to JSON", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
        }
        .frame(minHeight: 340, maxHeight: 400)
    }

    // MARK: - Quick Controls Panel

    @ViewBuilder
    private var controlsBody: some View {
        if !store.hasPairedBridge {
            VStack(alignment: .leading, spacing: 10) {
                if store.isDiscovering {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Scanning local network for Hue Bridges…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } else if store.discoveredBridges.isEmpty {
                    Text("No paired Hue Bridge yet.")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Click Rescan or open Studio to connect your Hue Bridge.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Button("Rescan Network") {
                        Task { await store.scanForBridges() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Text("Discovered on your network:")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(store.discoveredBridges) { found in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(found.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(found.ipAddress)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Pair") {
                                openStudio()
                                store.startPairing(ipAddress: found.ipAddress, preferredName: found.name)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(LumenTheme.accent)
                            .controlSize(.small)
                        }
                        .padding(8)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(14)
        } else if store.rooms.isEmpty {
            let needsPairing = store.bridges.contains { $0.status == .pairing }
            VStack(spacing: 8) {
                if needsPairing, let bridge = store.bridges.first(where: { $0.status == .pairing }) {
                    Text("\(bridge.name) needs pairing")
                        .font(.system(size: 13, weight: .semibold))
                    Text("macOS Keychain blocked the previous build's key. Pair once to save permanently.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Pair \(bridge.name)") {
                        openStudio()
                        store.startPairing(ipAddress: bridge.ipAddress, preferredName: bridge.name)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(LumenTheme.accent)
                    .controlSize(.small)
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Syncing rooms from bridge…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    Button("Refresh") {
                        Task { await store.refreshRealBridges() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(16)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.rooms) { room in
                        PopoverRoomRow(
                            room: room,
                            isExpanded: expandedRoomIds.contains(room.id),
                            onToggleExpand: {
                                store.selectedRoomId = room.id
                                if expandedRoomIds.contains(room.id) {
                                    expandedRoomIds.remove(room.id)
                                } else {
                                    expandedRoomIds.insert(room.id)
                                }
                            },
                            store: store
                        )
                    }
                }
                .padding(12)
            }
            .frame(minHeight: 240, maxHeight: 340)

            if let room = store.selectedRoom {
                let roomScenes = store.scenes(forRoom: room)
                if !roomScenes.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("SCENES · \(room.name.uppercased())")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(store.dimmingMode.rawValue)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6)], spacing: 6) {
                            ForEach(roomScenes.prefix(6)) { scene in
                                let isActive = room.activeSceneId == scene.id
                                Button {
                                    store.applyScene(scene.id, toRoom: room.id)
                                } label: {
                                    HStack(spacing: 5) {
                                        if let firstHex = scene.paletteHex.first {
                                            Circle()
                                                .fill(Color(hex: firstHex))
                                                .frame(width: 7, height: 7)
                                        }
                                        Text(scene.name + (scene.isDynamic ? " ✦" : ""))
                                            .font(.system(size: 11.5, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 8)
                                    .background(
                                        isActive ? LumenTheme.accent.opacity(0.20) : Color.primary.opacity(0.06),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().stroke(isActive ? LumenTheme.accent : Color.primary.opacity(0.1), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
        }
    }
}

private struct PopoverRoomRow: View {
    let room: HueRoom
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    @ObservedObject var store: LumenStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(action: onToggleExpand) {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(room.name)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { room.isOn },
                    set: { _ in store.toggleRoom(room.id) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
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
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            if isExpanded {
                Divider()
                VStack(spacing: 6) {
                    ForEach(room.lights) { light in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(light.isOn ? (light.hexColor.map { Color(hex: $0) } ?? Color.primary.opacity(0.65)) : Color.clear)
                                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                                .frame(width: 10, height: 10)
                            Text(light.name)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            if let lbri = light.brightness {
                                Slider(
                                    value: Binding(
                                        get: { Double(light.isOn ? lbri : 1) },
                                        set: { store.setLightBrightness(roomId: room.id, lightId: light.id, brightness: Int($0.rounded())) }
                                    ),
                                    in: 1...100
                                )
                                .frame(width: 82)
                                .tint(light.hexColor.map { Color(hex: $0) } ?? LumenTheme.accent)

                                Text(light.isOn ? "\(lbri)%" : "Off")
                                    .font(.system(size: 10.5, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 30, alignment: .trailing)
                            } else {
                                Text(light.isOn ? "On" : "Off")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .leading) {
            if room.isOn, let glow = room.primaryGlowHex {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(hex: glow))
                    .frame(width: 3)
                    .padding(.vertical, 6)
            }
        }
    }
}
