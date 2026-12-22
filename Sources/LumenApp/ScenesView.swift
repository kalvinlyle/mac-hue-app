import LumenCore
import SwiftUI

private enum SceneTypeFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case staticOnly = "Static"
    case dynamicOnly = "Dynamic ✦"

    var id: String { rawValue }
}

struct ScenesView: View {
    @ObservedObject var store: LumenStore
    var openPairing: () -> Void

    @State private var searchText: String = ""
    @State private var roomFilter: String = "all"
    @State private var bridgeFilter: String = "all"
    @State private var typeFilter: SceneTypeFilter = .all
    @State private var editorMode: SceneEditorMode?
    @State private var pendingDeleteScene: HueScene?
    @State private var isSelecting: Bool = false
    @State private var selectedSceneIds: Set<String> = []
    @State private var confirmBulkDelete: Bool = false

    private var roomsById: [String: HueRoom] {
        Dictionary(uniqueKeysWithValues: store.rooms.map { ($0.id, $0) })
    }

    private var filteredScenes: [HueScene] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.scenes.filter { scene in
            if bridgeFilter != "all" && scene.bridgeId != bridgeFilter {
                return false
            }
            if roomFilter != "all" && scene.roomId != roomFilter {
                return false
            }
            switch typeFilter {
            case .all: break
            case .staticOnly: if scene.isDynamic { return false }
            case .dynamicOnly: if !scene.isDynamic { return false }
            }
            if !query.isEmpty {
                let roomName = scene.roomId.flatMap { roomsById[$0]?.name } ?? ""
                if !scene.name.lowercased().contains(query) && !roomName.lowercased().contains(query) {
                    return false
                }
            }
            return true
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var groupedByRoom: [(room: HueRoom?, title: String, scenes: [HueScene])] {
        let grouped = Dictionary(grouping: filteredScenes) { $0.roomId ?? "__unassigned__" }
        var sections: [(room: HueRoom?, title: String, scenes: [HueScene])] = []

        for room in store.rooms {
            if let list = grouped[room.id], !list.isEmpty {
                sections.append((room: room, title: room.name, scenes: list))
            }
        }
        if let unassigned = grouped["__unassigned__"], !unassigned.isEmpty {
            sections.append((room: nil, title: "Other Scenes", scenes: unassigned))
        }
        return sections
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !store.hasPairedBridge {
                    BridgeSetupInlineView(store: store)
                } else {
                    // Header
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Scenes")
                                .font(.system(size: 22, weight: .bold))
                            Text("Create, edit, duplicate, and manage Philips Hue Bridge scenes across all rooms.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()

                        if isSelecting {
                            Button("Cancel") {
                                isSelecting = false
                                selectedSceneIds.removeAll()
                            }
                            .buttonStyle(.bordered)

                            Button("Delete Selected (\(selectedSceneIds.count))") {
                                confirmBulkDelete = true
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(LumenTheme.danger)
                            .disabled(selectedSceneIds.isEmpty)
                        } else {
                            if !filteredScenes.isEmpty {
                                Button("Select") {
                                    isSelecting = true
                                    selectedSceneIds.removeAll()
                                }
                                .buttonStyle(.bordered)
                            }

                            Button("Refresh") {
                                Task { await store.refreshRealBridges() }
                            }
                            .buttonStyle(.bordered)

                            Button("+ New Scene") {
                                let defaultRoom = roomFilter != "all" ? roomFilter : store.selectedRoomId
                                editorMode = .create(roomId: defaultRoom)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(LumenTheme.accent)
                            .disabled(store.rooms.isEmpty)
                        }
                    }

                    // Filter bar
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                                .font(.system(size: 12))
                            TextField("Search scenes or rooms…", text: $searchText)
                                .textFieldStyle(.plain)
                            if !searchText.isEmpty {
                                Button {
                                    searchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                        .font(.system(size: 12))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                        .frame(maxWidth: 260)

                        Picker("Room", selection: $roomFilter) {
                            Text("All Rooms").tag("all")
                            ForEach(store.rooms) { room in
                                Text(room.name).tag(room.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)

                        Picker("Type", selection: $typeFilter) {
                            ForEach(SceneTypeFilter.allCases) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)

                        if store.bridges.count > 1 {
                            Picker("Bridge", selection: $bridgeFilter) {
                                Text("All Bridges").tag("all")
                                ForEach(store.bridges) { b in
                                    Text(b.name).tag(b.id)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 150)
                        }

                        Spacer()

                        Text("\(filteredScenes.count) \(filteredScenes.count == 1 ? "scene" : "scenes")")
                            .font(.system(size: 12, design: .monospaced).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if filteredScenes.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(store.scenes.isEmpty ? "No scenes saved on your bridge yet." : "No scenes match your current filters.")
                                .font(.system(size: 15, weight: .semibold))
                            Text(store.scenes.isEmpty
                                 ? "Create a scene from any room's current lights or customize each bulb individually."
                                 : "Try clearing the search query or switching room and type filters.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                            if store.scenes.isEmpty && !store.rooms.isEmpty {
                                Button("+ New Scene") {
                                    editorMode = .create(roomId: store.selectedRoomId)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(LumenTheme.accent)
                            }
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        ForEach(groupedByRoom, id: \.title) { section in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(section.title.uppercased())
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.secondary)
                                    Text("(\(section.scenes.count))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if let room = section.room, !isSelecting {
                                        Button("+ Add to \(room.name)") {
                                            editorMode = .create(roomId: room.id)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }

                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                                    ForEach(section.scenes) { scene in
                                        let isActive = section.room?.activeSceneId == scene.id
                                        let isSelected = selectedSceneIds.contains(scene.id)
                                        SceneManagementCard(
                                            scene: scene,
                                            room: section.room,
                                            allRooms: store.rooms,
                                            isActive: isActive,
                                            isSelecting: isSelecting,
                                            isSelected: isSelected,
                                            onApply: {
                                                if isSelecting {
                                                    toggleSelection(scene.id)
                                                } else if let roomId = scene.roomId {
                                                    store.applyScene(scene.id, toRoom: roomId)
                                                }
                                            },
                                            onEdit: {
                                                editorMode = .edit(scene: scene)
                                            },
                                            onDuplicate: { targetRoomId in
                                                store.duplicateScene(scene.id, targetRoomId: targetRoomId)
                                            },
                                            onDelete: {
                                                pendingDeleteScene = scene
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .sheet(item: $editorMode) { mode in
            SceneEditorSheet(store: store, mode: mode) {
                editorMode = nil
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
        .alert("Delete \(selectedSceneIds.count) Scenes?", isPresented: $confirmBulkDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete \(selectedSceneIds.count) Scenes", role: .destructive) {
                store.deleteScenes(selectedSceneIds)
                selectedSceneIds.removeAll()
                isSelecting = false
            }
        } message: {
            Text("The selected scenes will be permanently removed from your Hue Bridge.")
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedSceneIds.contains(id) {
            selectedSceneIds.remove(id)
        } else {
            selectedSceneIds.insert(id)
        }
    }
}

private struct SceneManagementCard: View {
    let scene: HueScene
    let room: HueRoom?
    let allRooms: [HueRoom]
    let isActive: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let onApply: () -> Void
    let onEdit: () -> Void
    let onDuplicate: (String?) -> Void
    let onDelete: () -> Void

    private var summaryText: String {
        var parts: [String] = []
        if let bri = scene.brightness { parts.append("\(bri)%") }
        if let k = scene.kelvin { parts.append("\(k)K") }
        if !scene.actions.isEmpty {
            let onCount = scene.actions.filter(\.isOn).count
            parts.append("\(onCount)/\(scene.actions.count) lights")
        }
        if scene.isDynamic, let spd = scene.dynamicSpeed {
            parts.append("Speed \(Int(round(spd * 100)))%")
        }
        return parts.isEmpty ? "Bridge scene" : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(isSelected ? LumenTheme.accent : .secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    if !scene.paletteHex.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(Array(scene.paletteHex.prefix(6).enumerated()), id: \.offset) { _, hex in
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 11, height: 11)
                            }
                        }
                    }

                    HStack(spacing: 5) {
                        Text(scene.name)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        if scene.isDynamic {
                            Text("✦")
                                .font(.system(size: 12))
                                .foregroundStyle(LumenTheme.accent)
                        }
                        if isActive {
                            PillBadge(text: "Active", tint: LumenTheme.accent)
                        }
                    }

                    Text(summaryText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()
            }

            if !isSelecting {
                HStack(spacing: 6) {
                    Button {
                        onApply()
                    } label: {
                        Label("Apply", systemImage: "play.fill")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(scene.roomId == nil)

                    Button {
                        onEdit()
                    } label: {
                        Label("Edit", systemImage: "pencil")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        onDuplicate(scene.roomId)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Duplicate scene")

                    Spacer()

                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Delete scene from bridge")
                }
            }
        }
        .padding(12)
        .background(
            (isSelected || isActive) ? LumenTheme.accent.opacity(0.14) : Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke((isSelected || isActive) ? LumenTheme.accent : Color.primary.opacity(0.1), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onApply()
        }
        .contextMenu {
            if scene.roomId != nil {
                Button("Apply Scene", action: onApply)
            }
            Button("Edit Scene…", action: onEdit)
            Button("Duplicate in Same Room") {
                onDuplicate(scene.roomId)
            }
            if allRooms.count > 1 {
                Menu("Copy to Room") {
                    ForEach(allRooms.filter { $0.id != scene.roomId }) { dest in
                        Button(dest.name) {
                            onDuplicate(dest.id)
                        }
                    }
                }
            }
            Divider()
            Button("Delete Scene…", role: .destructive, action: onDelete)
        }
    }
}
