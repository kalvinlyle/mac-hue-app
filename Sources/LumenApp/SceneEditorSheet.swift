import LumenCore
import SwiftUI

enum SceneEditorMode: Identifiable {
    case create(roomId: String?)
    case edit(scene: HueScene)

    var id: String {
        switch self {
        case .create(let roomId): return "create-\(roomId ?? "any")"
        case .edit(let scene): return "edit-\(scene.id)"
        }
    }
}

struct SceneEditorSheet: View {
    @ObservedObject var store: LumenStore
    let mode: SceneEditorMode
    let onDismiss: () -> Void

    @State private var name: String = ""
    @State private var selectedRoomId: String = ""
    @State private var isDynamic: Bool = false
    @State private var speed: Double = 0.55
    @State private var structuredPalette: HueScenePalette = HueScenePalette()
    @State private var actions: [HueSceneLightAction] = []
    @State private var includedLightIds: Set<String> = []
    @State private var actionsDirty: Bool = false
    @State private var paletteDirty: Bool = false
    @State private var livePreview: Bool = false
    @State private var initialized: Bool = false

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var targetRoom: HueRoom? {
        store.rooms.first(where: { $0.id == selectedRoomId })
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && targetRoom != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isEditing ? "Edit Bridge Scene" : "New Bridge Scene")
                        .font(.system(size: 18, weight: .bold))
                    Text(isEditing
                         ? "Changes are saved directly to your Hue Bridge via CLIP v2."
                         : "Configure per-light states or capture your room's current lighting.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let room = targetRoom {
                    PillBadge(text: room.name, tint: LumenTheme.accent)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Basics section
                    VStack(alignment: .leading, spacing: 12) {
                        Text("SCENE DETAILS")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Name")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                TextField("e.g. Evening Focus, Movie Night", text: $name)
                                    .textFieldStyle(.roundedBorder)
                            }

                            if !isEditing {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Room / Zone")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    Picker("Room / Zone", selection: $selectedRoomId) {
                                        ForEach(store.rooms) { room in
                                            Text("\(room.name)\(room.isZone ? " (Zone)" : "")").tag(room.id)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 190)
                                    .onChange(of: selectedRoomId) { _, newId in
                                        guard initialized, !isEditing else { return }
                                        if let room = store.rooms.first(where: { $0.id == newId }) {
                                            actions = room.lights.map { HueSceneLightAction(from: $0) }
                                            includedLightIds = Set(room.lights.map(\.id))
                                            actionsDirty = true
                                        }
                                    }
                                }
                            }
                        }

                        // Dynamic scene settings
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Toggle(isOn: $isDynamic) {
                                    HStack(spacing: 6) {
                                        Text("Dynamic Scene")
                                            .font(.system(size: 12.5, weight: .semibold))
                                        Text("✦")
                                            .foregroundStyle(LumenTheme.accent)
                                    }
                                }
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .onChange(of: isDynamic) { _, enabled in
                                    guard initialized else { return }
                                    if enabled && structuredPalette.isEmpty {
                                        if populatePaletteFromLights() {
                                            paletteDirty = true
                                        }
                                    }
                                }

                                Spacer()

                                if isDynamic {
                                    HStack(spacing: 8) {
                                        Text("Speed")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                        Slider(value: $speed, in: 0.1...1.0)
                                            .frame(width: 130)
                                            .tint(LumenTheme.accent)
                                        Text("\(Int(round(speed * 100)))%")
                                            .font(.system(size: 11, design: .monospaced).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 34, alignment: .trailing)
                                    }
                                }
                            }

                            if isDynamic {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("Dynamic Palette (\(structuredPalette.colors.count)/9)")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Button("From Lights") {
                                            if populatePaletteFromLights() {
                                                paletteDirty = true
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)

                                        Button("+ Add Color") {
                                            if structuredPalette.colors.count < 9 {
                                                let nextHex = LumenTheme.colorSwatches[structuredPalette.colors.count % LumenTheme.colorSwatches.count].hex
                                                let defaultBri = structuredPalette.dimming.first
                                                structuredPalette.colors.append(HueScenePalette.ColorEntry(hex: nextHex, brightness: defaultBri))
                                                paletteDirty = true
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .disabled(structuredPalette.colors.count >= 9)
                                    }

                                    if structuredPalette.isEmpty {
                                        Text("Add 2 or more colors for smooth dynamic transitions on the Hue Bridge.")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                    } else {
                                        HStack(spacing: 8) {
                                            ForEach(Array(structuredPalette.colors.enumerated()), id: \.offset) { idx, entry in
                                                HStack(spacing: 3) {
                                                    ColorPicker(
                                                        "",
                                                        selection: Binding(
                                                            get: { Color(hex: entry.hex) },
                                                            set: {
                                                                let newHex = $0.toHexString()
                                                                if structuredPalette.colors[idx].hex.lowercased() != newHex.lowercased() {
                                                                    structuredPalette.colors[idx].hex = newHex
                                                                    structuredPalette.colors[idx].xy = nil
                                                                    paletteDirty = true
                                                                }
                                                            }
                                                        ),
                                                        supportsOpacity: false
                                                    )
                                                    .labelsHidden()

                                                    Button {
                                                        structuredPalette.colors.remove(at: idx)
                                                        paletteDirty = true
                                                    } label: {
                                                        Image(systemName: "xmark.circle.fill")
                                                            .font(.system(size: 11))
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .help("Remove palette color")
                                                }
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 4)
                                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                                            }
                                            ForEach(Array(structuredPalette.colorTemperatures.enumerated()), id: \.offset) { _, ct in
                                                let k = ColorMath.kelvin(fromMirek: ct.mirek)
                                                HStack(spacing: 4) {
                                                    Circle()
                                                        .fill(Color(hex: ColorMath.hex(fromKelvin: k)))
                                                        .frame(width: 12, height: 12)
                                                    Text("\(k)K")
                                                        .font(.system(size: 10.5, design: .monospaced))
                                                        .foregroundStyle(.secondary)
                                                }
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 4)
                                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                                            }
                                        }
                                    }
                                }
                                .padding(10)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

                    // Per-light actions section
                    if let room = targetRoom {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("LIGHTS IN SCENE (\(room.lights.count))")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.secondary)

                                Spacer()

                                Button("Capture Room") {
                                    captureCurrentRoomState(room)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Copy the current live state of all lights in \(room.name)")

                                Button("All On") {
                                    setAllLights(on: true)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("All Off") {
                                    setAllLights(on: false)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Toggle("Live Preview", isOn: $livePreview)
                                    .toggleStyle(.checkbox)
                                    .controlSize(.small)
                                    .onChange(of: livePreview) { _, on in
                                        if on { previewNow() }
                                    }

                                Button("Preview") {
                                    previewNow()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Send this draft to your lights to preview before saving")
                            }

                            if room.lights.isEmpty {
                                Text("This room has no lights yet.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .padding(12)
                            } else {
                                ForEach(room.lights) { light in
                                    if includedLightIds.contains(light.id),
                                       let idx = actions.firstIndex(where: { $0.lightId == light.id }) {
                                        SceneLightActionEditorRow(
                                            light: light,
                                            action: $actions[idx],
                                            canRemove: includedLightIds.count > 1,
                                            onRemove: {
                                                includedLightIds.remove(light.id)
                                                actionsDirty = true
                                            },
                                            onChanged: {
                                                actionsDirty = true
                                                if livePreview { previewNow() }
                                            }
                                        )
                                    } else {
                                        HStack {
                                            Circle()
                                                .fill(Color.primary.opacity(0.15))
                                                .frame(width: 11, height: 11)
                                            Text(light.name)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(.secondary)
                                            Text("Not included in scene")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.tertiary)
                                            Spacer()
                                            Button("+ Include") {
                                                includeLight(light)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                        }
                                        .padding(10)
                                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }

            Divider()

            // Footer
            HStack {
                if isEditing, case .edit(let scene) = mode {
                    Text("Bridge ID: \(scene.id.prefix(8))…")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", action: onDismiss)
                    .keyboardShortcut(.cancelAction)

                Button(isEditing ? "Save Changes" : "Create Scene") {
                    saveScene()
                }
                .buttonStyle(.borderedProminent)
                .tint(LumenTheme.accent)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 680, height: 640)
        .onAppear {
            guard !initialized else { return }
            loadInitialState()
            initialized = true
        }
    }

    private func loadInitialState() {
        let fallbackRoomId = store.selectedRoomId.isEmpty ? (store.rooms.first?.id ?? "") : store.selectedRoomId
        actionsDirty = false
        paletteDirty = false
        switch mode {
        case .create(let roomId):
            let resolvedRoomId = roomId ?? fallbackRoomId
            selectedRoomId = resolvedRoomId
            name = ""
            isDynamic = false
            speed = store.dynamicSpeed
            structuredPalette = HueScenePalette()
            if let room = store.rooms.first(where: { $0.id == resolvedRoomId }) {
                actions = room.lights.map { HueSceneLightAction(from: $0) }
                includedLightIds = Set(room.lights.map(\.id))
            }
            actionsDirty = true

        case .edit(let scene):
            selectedRoomId = scene.roomId ?? fallbackRoomId
            name = scene.name
            isDynamic = scene.isDynamic
            speed = scene.dynamicSpeed ?? store.dynamicSpeed
            if let existingPalette = scene.palette {
                structuredPalette = existingPalette
            } else {
                structuredPalette = HueScenePalette(
                    colors: scene.paletteHex.map { HueScenePalette.ColorEntry(hex: $0) }
                )
            }
            actions = scene.actions
            includedLightIds = Set(scene.actions.map(\.lightId))
        }
    }

    private func includeLight(_ light: HueLight) {
        if !actions.contains(where: { $0.lightId == light.id }) {
            actions.append(HueSceneLightAction(from: light))
        }
        includedLightIds.insert(light.id)
        actionsDirty = true
        if livePreview { previewNow() }
    }

    private func captureCurrentRoomState(_ room: HueRoom) {
        actions = room.lights.map { HueSceneLightAction(from: $0) }
        includedLightIds = Set(room.lights.map(\.id))
        actionsDirty = true
        if isDynamic {
            if populatePaletteFromLights() {
                paletteDirty = true
            }
        }
        if livePreview { previewNow() }
    }

    private func setAllLights(on: Bool) {
        for idx in actions.indices where includedLightIds.contains(actions[idx].lightId) {
            actions[idx].isOn = on
        }
        actionsDirty = true
        if livePreview { previewNow() }
    }

    @discardableResult
    private func populatePaletteFromLights() -> Bool {
        var colorEntries: [HueScenePalette.ColorEntry] = []
        var ctEntries: [HueScenePalette.ColorTemperatureEntry] = []
        for act in actions where includedLightIds.contains(act.lightId) && act.isOn {
            let bri = act.brightness.map(Double.init)
            if !act.gradientStops.isEmpty {
                for hex in act.gradientStops {
                    colorEntries.append(HueScenePalette.ColorEntry(hex: hex, brightness: bri))
                }
            } else if let hex = act.hexColor {
                colorEntries.append(HueScenePalette.ColorEntry(hex: hex, brightness: bri))
            } else if let k = act.kelvin, ctEntries.isEmpty {
                ctEntries.append(HueScenePalette.ColorTemperatureEntry(mirek: ColorMath.mirek(fromKelvin: k), brightness: bri))
            }
        }
        guard !colorEntries.isEmpty || !ctEntries.isEmpty else { return false }
        let updated = HueScenePalette(
            colors: Array(colorEntries.prefix(9)),
            colorTemperatures: ctEntries,
            dimming: structuredPalette.dimming
        )
        guard updated != structuredPalette else { return false }
        structuredPalette = updated
        return true
    }

    private func previewNow() {
        guard let room = targetRoom else { return }
        let includedActions = actions.filter { includedLightIds.contains($0.lightId) }
        store.previewSceneDraft(roomId: room.id, actions: includedActions)
    }

    private func saveScene() {
        guard let room = targetRoom else { return }
        let includedActions = actions.filter { includedLightIds.contains($0.lightId) }
        switch mode {
        case .create:
            store.createScene(
                name: trimmedName,
                roomId: room.id,
                actions: includedActions,
                isDynamic: isDynamic,
                speed: speed,
                paletteHex: isDynamic ? structuredPalette.displayHexColors : [],
                structuredPalette: (isDynamic && !structuredPalette.isEmpty) ? structuredPalette : nil
            )
        case .edit(let scene):
            store.updateScene(
                sceneId: scene.id,
                name: trimmedName,
                actions: actionsDirty ? includedActions : nil,
                isDynamic: isDynamic,
                speed: speed,
                paletteHex: (isDynamic && paletteDirty) ? structuredPalette.displayHexColors : nil,
                structuredPalette: (isDynamic && paletteDirty) ? structuredPalette : nil
            )
        }
        onDismiss()
    }
}

private struct SceneLightActionEditorRow: View {
    let light: HueLight
    @Binding var action: HueSceneLightAction
    let canRemove: Bool
    let onRemove: () -> Void
    let onChanged: () -> Void

    private var previewColor: Color {
        if !action.isOn { return .clear }
        if let first = action.gradientStops.first {
            return Color(hex: first)
        }
        if let hex = action.hexColor {
            return Color(hex: hex)
        }
        if let k = action.kelvin {
            return Color(hex: ColorMath.hex(fromKelvin: k))
        }
        return Color.primary.opacity(0.7)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(previewColor)
                    .overlay(Circle().stroke(Color.primary.opacity(0.3), lineWidth: 1))
                    .frame(width: 13, height: 13)

                Text(light.name)
                    .font(.system(size: 13, weight: .semibold))

                if action.isOn, let k = action.kelvin {
                    Text("\(k)K")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else if action.isOn, let hex = action.hexColor {
                    Text(hex.uppercased())
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if canRemove {
                    Button {
                        onRemove()
                    } label: {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Exclude light from scene")
                }

                Toggle("", isOn: Binding(
                    get: { action.isOn },
                    set: { newVal in
                        action.isOn = newVal
                        if newVal && action.brightness == nil && light.brightness != nil {
                            action.brightness = light.brightness ?? 100
                        }
                        onChanged()
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }

            if action.isOn {
                if light.brightness != nil || action.brightness != nil {
                    HStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { Double(action.brightness ?? 100) },
                                set: {
                                    action.brightness = Int($0.rounded())
                                    onChanged()
                                }
                            ),
                            in: 1...100
                        )
                        .tint(previewColor == .clear ? LumenTheme.accent : previewColor)

                        Text("\(action.brightness ?? 100)%")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }

                if light.supportsColor || light.supportsKelvin {
                    HStack(spacing: 8) {
                        if light.supportsColor {
                            HStack(spacing: 5) {
                                ForEach(LumenTheme.colorSwatches, id: \.hex) { sw in
                                    Button {
                                        action.hexColor = sw.hex
                                        action.kelvin = nil
                                        action.gradientStops = []
                                        onChanged()
                                    } label: {
                                        Circle()
                                            .fill(Color(hex: sw.hex))
                                            .frame(width: 17, height: 17)
                                            .overlay(
                                                Circle().stroke(
                                                    action.hexColor?.lowercased() == sw.hex.lowercased() ? Color.primary : Color.clear,
                                                    lineWidth: 2
                                                )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .help(sw.label)
                                }

                                ColorPicker(
                                    "",
                                    selection: Binding(
                                        get: {
                                            if let hex = action.hexColor { return Color(hex: hex) }
                                            if let k = action.kelvin { return Color(hex: ColorMath.hex(fromKelvin: k)) }
                                            return LumenTheme.accent
                                        },
                                        set: { newColor in
                                            action.hexColor = newColor.toHexString()
                                            action.kelvin = nil
                                            action.gradientStops = []
                                            onChanged()
                                        }
                                    ),
                                    supportsOpacity: false
                                )
                                .labelsHidden()
                                .help("Custom color")
                            }
                        }

                        Spacer()

                        if light.supportsKelvin {
                            if let currentKelvin = action.kelvin {
                                HStack(spacing: 4) {
                                    Text("K")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Slider(
                                        value: Binding(
                                            get: { Double(currentKelvin) },
                                            set: {
                                                action.kelvin = Int($0.rounded())
                                                action.hexColor = nil
                                                action.gradientStops = []
                                                onChanged()
                                            }
                                        ),
                                        in: 2000...6500,
                                        step: 100
                                    )
                                    .frame(width: 120)
                                    .tint(LumenTheme.accent)
                                }
                            } else {
                                Button("White Mode") {
                                    action.kelvin = light.kelvin ?? 3000
                                    action.hexColor = nil
                                    action.gradientStops = []
                                    onChanged()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }

                if light.isGradient {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Gradient Stops (\(action.gradientStops.count))")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if action.gradientStops.isEmpty {
                                Button("Use Gradient") {
                                    action.gradientStops = light.gradientStops.isEmpty
                                        ? ["#ff9e44", "#ffe4b5", "#8ec5ff"]
                                        : light.gradientStops
                                    action.hexColor = nil
                                    action.kelvin = nil
                                    onChanged()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            } else {
                                Button("+ Stop") {
                                    if action.gradientStops.count < 5 {
                                        action.gradientStops.append(action.gradientStops.last ?? "#ffd18c")
                                        onChanged()
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(action.gradientStops.count >= 5)
                            }
                        }

                        if !action.gradientStops.isEmpty {
                            LinearGradient(
                                colors: action.gradientStops.map { Color(hex: $0) },
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(height: 12)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 1))

                            HStack(spacing: 6) {
                                ForEach(Array(action.gradientStops.enumerated()), id: \.offset) { idx, hex in
                                    HStack(spacing: 3) {
                                        ColorPicker(
                                            "",
                                            selection: Binding(
                                                get: { Color(hex: hex) },
                                                set: {
                                                    action.gradientStops[idx] = $0.toHexString()
                                                    onChanged()
                                                }
                                            ),
                                            supportsOpacity: false
                                        )
                                        .labelsHidden()

                                        if action.gradientStops.count > 2 {
                                            Button {
                                                action.gradientStops.remove(at: idx)
                                                onChanged()
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 9))
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}
