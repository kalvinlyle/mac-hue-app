import AppKit
import LumenCore
import SwiftUI

struct AutomationsView: View {
    @ObservedObject var store: LumenStore
    @State private var showRuleBuilder: Bool = false

    // Mac Rule Builder state — populated strictly from user's real rooms & scenes
    @State private var rbName: String = ""
    @State private var rbTrigger: MacTriggerType = .cameraOnAir
    @State private var rbRoomId: String = ""
    @State private var rbActionType: AutomationActionType = .setBrightnessKelvin
    @State private var rbSceneId: String = ""
    @State private var rbBrightness: Double = 80
    @State private var rbKelvin: Double = 4000
    @State private var rbRestorePrior: Bool = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !store.hasPairedBridge {
                    BridgeSetupInlineView(store: store)
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Automations")
                                .font(.system(size: 22, weight: .bold))
                            Text("Live Hue Bridge automations alongside your Mac-triggered rules.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()

                        Button(showRuleBuilder ? "Hide Rule Builder" : "+ New Mac Rule") {
                            if rbRoomId.isEmpty { rbRoomId = store.rooms.first?.id ?? "" }
                            if rbSceneId.isEmpty { rbSceneId = store.scenes.first?.id ?? "" }
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showRuleBuilder.toggle()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LumenTheme.accent)
                        .disabled(store.rooms.isEmpty)
                    }

                    // Visual Mac Automation Rule Builder
                    if showRuleBuilder, !store.rooms.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("New Mac-Aware Automation Rule")
                                    .font(.system(size: 15, weight: .bold))
                                PillBadge(text: "macOS Native", tint: LumenTheme.accent)
                                Spacer()
                            }

                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                                GridRow {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("RULE NAME").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                                        TextField("Rule Name", text: $rbName)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("WHEN (MAC TRIGGER)").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                                        Picker("Trigger", selection: $rbTrigger) {
                                            ForEach(MacTriggerType.allCases, id: \.self) { t in
                                                Text(t.rawValue).tag(t)
                                            }
                                        }
                                        .labelsHidden()
                                    }
                                }
                                GridRow {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("TARGET ROOM").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                                        Picker("Room", selection: $rbRoomId) {
                                            ForEach(store.rooms) { r in
                                                Text(r.name).tag(r.id)
                                            }
                                        }
                                        .labelsHidden()
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("ACTION").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                                        Picker("Action", selection: $rbActionType) {
                                            ForEach(AutomationActionType.allCases, id: \.self) { a in
                                                Text(a.rawValue).tag(a)
                                            }
                                        }
                                        .labelsHidden()
                                    }
                                }
                            }

                            if rbActionType == .activateScene {
                                let targetRoomObj = store.rooms.first(where: { $0.id == rbRoomId }) ?? store.rooms.first
                                let validScenes = targetRoomObj.map { store.scenes(forRoom: $0) } ?? []
                                if !validScenes.isEmpty {
                                    HStack {
                                        Text("Scene:").font(.system(size: 12)).foregroundStyle(.secondary)
                                        Picker("Scene", selection: $rbSceneId) {
                                            ForEach(validScenes) { sc in
                                                Text(sc.name).tag(sc.id)
                                            }
                                        }
                                        .labelsHidden()
                                    }
                                } else {
                                    Text("This room has no scenes on your bridge yet.")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            } else if rbActionType == .setBrightnessKelvin {
                                HStack(spacing: 16) {
                                    HStack {
                                        Text("Brightness \(Int(rbBrightness))%").font(.system(size: 11.5, design: .monospaced))
                                        Slider(value: $rbBrightness, in: 5...100)
                                    }
                                    HStack {
                                        Text("\(Int(rbKelvin))K").font(.system(size: 11.5, design: .monospaced))
                                        Slider(value: $rbKelvin, in: 2000...6500, step: 100)
                                    }
                                }
                            }

                            if rbTrigger == .cameraOnAir {
                                Toggle("Snapshot room state & automatically restore when camera turns off", isOn: $rbRestorePrior)
                                    .font(.system(size: 12))
                            }

                            HStack {
                                Spacer()
                                Button("Cancel") { showRuleBuilder = false }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                Button("Save Rule") {
                                    let room = store.rooms.first(where: { $0.id == rbRoomId }) ?? store.rooms[0]
                                    let roomScenes = store.scenes(forRoom: room)
                                    let scene = roomScenes.first(where: { $0.id == rbSceneId }) ?? roomScenes.first
                                    let finalName = rbName.trimmingCharacters(in: .whitespaces).isEmpty
                                        ? "\(rbTrigger.rawValue) → \(room.name)"
                                        : rbName.trimmingCharacters(in: .whitespaces)
                                    let rule = AutomationRule(
                                        layer: .mac,
                                        name: finalName,
                                        isEnabled: true,
                                        trigger: rbTrigger.rawValue,
                                        macTrigger: rbTrigger,
                                        targetRoomId: room.id,
                                        targetRoomName: room.name,
                                        actionType: rbActionType,
                                        sceneId: rbActionType == .activateScene ? scene?.id : nil,
                                        sceneName: rbActionType == .activateScene ? scene?.name : nil,
                                        brightness: rbActionType == .setBrightnessKelvin ? Int(rbBrightness) : nil,
                                        kelvin: rbActionType == .setBrightnessKelvin ? Int(rbKelvin) : nil,
                                        restorePriorState: rbTrigger == .cameraOnAir && rbRestorePrior
                                    )
                                    store.addMacAutomation(rule)
                                    rbName = ""
                                    showRuleBuilder = false
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(LumenTheme.accent)
                                .controlSize(.small)
                            }
                        }
                        .padding(16)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(LumenTheme.accent.opacity(0.6), lineWidth: 1))
                    }

                    // Adaptive Circadian Card (applies directly to selected real room)
                    CircadianCardView(store: store)

                    // Dual-layer split
                    HStack(alignment: .top, spacing: 16) {
                        // Column 1: Real Bridge-Side Automations (behavior_instance from CLIP v2)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Bridge Automations")
                                        .font(.system(size: 15, weight: .bold))
                                    Text("Fetched live from your Hue Bridge (runs even while Mac sleeps).")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                PillBadge(text: "\(store.bridgeBehaviors.count)", tint: LumenTheme.info)
                            }

                            if store.bridgeBehaviors.isEmpty {
                                Text("No bridge behavior instances reported by your bridge.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .padding(10)
                            } else {
                                ForEach(store.bridgeBehaviors) { b in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(b.name)
                                                .font(.system(size: 13, weight: .semibold))
                                            Text("\(b.bridgeName) · Status: \(b.status)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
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
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))

                        // Column 2: User's Mac-Aware Rules
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Mac-Aware Automations")
                                        .font(.system(size: 15, weight: .bold))
                                    Text("Local macOS camera & sleep/wake rules you configure.")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                PillBadge(text: "\(store.macAutomations.count)", tint: LumenTheme.accent)
                            }

                            if store.macAutomations.isEmpty {
                                Text("No Mac automations configured yet. Click + New Mac Rule above to link your webcam or Mac sleep/wake to a real room.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .padding(10)
                            } else {
                                ForEach(store.macAutomations) { rule in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(rule.name)
                                                .font(.system(size: 13, weight: .semibold))
                                            Spacer()
                                            Button("Remove") {
                                                store.deleteMacAutomation(rule.id)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                            Toggle("", isOn: Binding(
                                                get: { rule.isEnabled },
                                                set: { _ in store.toggleMacAutomation(rule.id) }
                                            ))
                                            .toggleStyle(.switch)
                                            .controlSize(.mini)
                                            .labelsHidden()
                                        }
                                        HStack(spacing: 6) {
                                            PillBadge(text: rule.trigger)
                                            Text("→").foregroundStyle(.secondary)
                                            Text("\(rule.targetRoomName): \(rule.actionSummary)")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        if rule.restorePriorState {
                                            Text("Auto-restores previous room state when camera stops.")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(10)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    }
                }
            }
            .padding(24)
        }
    }
}

private struct CircadianCardView: View {
    @ObservedObject var store: LumenStore

    private var target: CircadianTarget {
        CircadianEngine.target(forHour: store.circadianPreviewHour)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Adaptive Circadian Curve")
                            .font(.system(size: 16, weight: .bold))
                        PillBadge(
                            text: store.circadianRespectManualOverrides ? "Respects Manual Overrides" : "Always Enforces",
                            tint: LumenTheme.success
                        )
                    }
                    Text("Scrub any time of day to calculate Kelvin & brightness and apply it to your selected room.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Respect Overrides", isOn: $store.circadianRespectManualOverrides)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height - 20
                let samples = stride(from: 0.0, through: 23.5, by: 0.5).map { hr -> CGPoint in
                    let t = CircadianEngine.target(forHour: hr)
                    let x = CGFloat(hr / 23.5) * (w - 20) + 10
                    let norm = CGFloat(t.brightness - 18) / 77.0
                    let y = h - norm * (h - 20) - 8
                    return CGPoint(x: x, y: y)
                }

                ZStack(alignment: .bottomLeading) {
                    Path { path in
                        guard let first = samples.first, let last = samples.last else { return }
                        path.move(to: CGPoint(x: first.x, y: h))
                        for pt in samples { path.addLine(to: pt) }
                        path.addLine(to: CGPoint(x: last.x, y: h))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [LumenTheme.accent.opacity(0.28), LumenTheme.accent.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Path { path in
                        guard let first = samples.first else { return }
                        path.move(to: first)
                        for pt in samples.dropFirst() { path.addLine(to: pt) }
                    }
                    .stroke(
                        LinearGradient(
                            colors: [Color(hex: "#e07a32"), Color(hex: "#f7b955"), Color(hex: "#dcebff"), Color(hex: "#f5a542"), Color(hex: "#d4682a")],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                    )

                    let curX = CGFloat(store.circadianPreviewHour / 23.5) * (w - 20) + 10
                    let curNorm = CGFloat(target.brightness - 18) / 77.0
                    let curY = h - curNorm * (h - 20) - 8

                    Path { p in
                        p.move(to: CGPoint(x: curX, y: 6))
                        p.addLine(to: CGPoint(x: curX, y: h))
                    }
                    .stroke(LumenTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))

                    Circle()
                        .fill(Color(hex: target.hexColor))
                        .overlay(Circle().stroke(LumenTheme.accent, lineWidth: 2))
                        .frame(width: 12, height: 12)
                        .position(x: curX, y: curY)

                    HStack {
                        Text("00:00")
                        Spacer()
                        Text("06:30")
                        Spacer()
                        Text("12:00")
                        Spacer()
                        Text("18:45")
                        Spacer()
                        Text("23:59")
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 3)
                }
            }
            .frame(height: 122)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 12) {
                Text("Time:")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Slider(value: $store.circadianPreviewHour, in: 0...23.5, step: 0.5)
                    .tint(LumenTheme.accent)
                Text("\(target.formattedTime) → \(target.kelvin)K · \(target.brightness)%")
                    .font(.system(size: 12, design: .monospaced).monospacedDigit())
                    .frame(width: 185, alignment: .trailing)
                if let room = store.selectedRoom {
                    Button("Apply to \(room.name)") {
                        store.applyCircadianNow(toRoomId: room.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
    }
}
