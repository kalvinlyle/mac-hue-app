import AppKit
import LumenCore
import SwiftUI

struct BridgeSetupInlineView: View {
    @ObservedObject var store: LumenStore
    @State private var manualIP: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connect Your Philips Hue Bridge")
                    .font(.system(size: 22, weight: .bold))
                Text("Lumen connects directly to your local Hue Bridge over HTTPS CLIP API v2 — no cloud account required.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            // Live Network Discovery Card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("BRIDGES ON YOUR LOCAL NETWORK")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(store.isDiscovering ? "Scanning…" : "Rescan Network") {
                        Task { await store.scanForBridges() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isDiscovering)
                }

                if store.isDiscovering {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Scanning mDNS Bonjour (_hue._tcp.) and Hue Cloud discovery…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                } else if store.discoveredBridges.isEmpty {
                    Text("No bridges discovered automatically yet. Make sure your Mac is on the same Wi-Fi/LAN as your Hue Bridge, allow Local Network access if macOS prompts, or enter your bridge IP below.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    ForEach(store.discoveredBridges) { found in
                        HStack(spacing: 12) {
                            StatusDot(color: LumenTheme.success, glowing: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(found.name)
                                    .font(.system(size: 14, weight: .semibold))
                                Text("\(found.ipAddress) · \(BridgeModel.from(modelId: found.modelId).rawValue) (\(found.modelId)) · via \(found.source)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Pair This Bridge") {
                                store.startPairing(ipAddress: found.ipAddress, preferredName: found.name)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(LumenTheme.accent)
                            .disabled(store.isPairing)
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    }
                }
            }
            .padding(16)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))

            // Active Link-Button Pairing Banner
            if store.isPairing {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.pairingMessage ?? "Press the link button on your Hue Bridge…")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Walk over and press the physical center button on your Hue Bridge. Pairing completes automatically.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cancel") {
                        store.cancelPairing()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(14)
                .background(LumenTheme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(LumenTheme.accent.opacity(0.5), lineWidth: 1))
            } else if let msg = store.pairingMessage {
                Text(msg)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LumenTheme.warning)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LumenTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            // Manual IP Fallback
            VStack(alignment: .leading, spacing: 8) {
                Text("OR PAIR BY MANUAL IP ADDRESS")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    TextField("Local Bridge IPv4 address", text: $manualIP)
                        .textFieldStyle(.roundedBorder)
                    Button("Pair IP") {
                        store.startPairing(ipAddress: manualIP)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isPairing || manualIP.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(16)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }
}

struct ActivityHealthView: View {
    @ObservedObject var store: LumenStore
    @State private var sourceFilter: EventSource? = nil
    @State private var launchAtLogin: Bool = MacSystemMonitor.isLaunchAtLoginEnabled()

    private var filteredEvents: [ActivityEvent] {
        guard let sourceFilter else { return store.events }
        return store.events.filter { $0.source == sourceFilter }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Activity & Health")
                            .font(.system(size: 22, weight: .bold))
                        Text("Live CLIP v2 SSE event stream, bridge diagnostics, accessory batteries, and JSON backups.")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    if store.hasPairedBridge {
                        Button("Backup Bridges (JSON)") {
                            if let url = store.exportBackupJSON() {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LumenTheme.accent)
                    }
                }

                // Bridge Health Cards
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                    ForEach(store.bridges) { bridge in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(bridge.name) · \(bridge.model.rawValue)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Forget") {
                                    store.forgetBridge(bridge.id)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5))
                                .foregroundStyle(LumenTheme.danger)
                            }
                            HStack(spacing: 6) {
                                StatusDot(color: bridge.status == .connected ? LumenTheme.success : LumenTheme.danger, glowing: bridge.status == .connected)
                                Text(bridge.status.rawValue)
                                    .font(.system(size: 15, weight: .bold))
                            }
                            Text("\(bridge.ipAddress) · \(bridge.latencyMs) ms · FW \(bridge.softwareVersion.isEmpty ? "—" : bridge.softwareVersion)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("macOS Startup")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Toggle("Launch Lumen at Login", isOn: $launchAtLogin)
                            .font(.system(size: 12.5))
                            .onChange(of: launchAtLogin) { _, next in
                                MacSystemMonitor.setLaunchAtLogin(next)
                            }
                        if let date = store.lastBackupDate {
                            Text("Last backup: \(Self.timeFormatter.string(from: date))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                }

                // Live SSE Event Stream
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Live Event Stream")
                            .font(.system(size: 15, weight: .bold))
                        Spacer()
                        Picker("Filter", selection: $sourceFilter) {
                            Text("All").tag(EventSource?.none)
                            Text("Mac").tag(EventSource?.some(.mac))
                            Text("Sensors").tag(EventSource?.some(.sensor))
                            Text("Bridge").tag(EventSource?.some(.bridge))
                            Text("Manual").tag(EventSource?.some(.manual))
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 280)
                    }

                    VStack(spacing: 0) {
                        if filteredEvents.isEmpty {
                            Text("No live events recorded yet. Events from your Hue Bridge SSE stream and actions appear here in real time.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ForEach(filteredEvents.prefix(20)) { ev in
                                HStack(spacing: 12) {
                                    Text(Self.timeFormatter.string(from: ev.timestamp))
                                        .font(.system(size: 11.5, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 66, alignment: .leading)

                                    PillBadge(text: ev.source.rawValue, tint: tint(for: ev.source))
                                        .frame(width: 72, alignment: .leading)

                                    Text(ev.summary)
                                        .font(.system(size: 12.5))
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    Text(ev.transport)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                if ev.id != filteredEvents.prefix(20).last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                }

                // Real Accessories & Battery Health from Bridge
                if !store.accessories.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Accessories & Sensors (\(store.accessories.count))")
                                .font(.system(size: 15, weight: .bold))
                            Spacer()
                            let lowCount = store.accessories.filter { ($0.batteryPercent ?? 100) <= 20 }.count
                            if lowCount > 0 {
                                PillBadge(text: "\(lowCount) Low Battery", tint: LumenTheme.warning)
                            }
                        }

                        VStack(spacing: 0) {
                            ForEach(store.accessories) { acc in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(acc.name)
                                            .font(.system(size: 13, weight: .semibold))
                                        Text("\(acc.bridgeName) · \(acc.detail)")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if let pct = acc.batteryPercent {
                                        ProgressView(value: Double(pct), total: 100)
                                            .tint(pct <= 20 ? LumenTheme.danger : LumenTheme.success)
                                            .frame(width: 76)
                                        Text("\(pct)%")
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced).monospacedDigit())
                                            .foregroundStyle(pct <= 20 ? LumenTheme.danger : .primary)
                                            .frame(width: 40, alignment: .trailing)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                if acc.id != store.accessories.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    }
                }
            }
            .padding(24)
        }
    }

    private func tint(for source: EventSource) -> Color {
        switch source {
        case .bridge: return LumenTheme.info
        case .sensor: return LumenTheme.warning
        case .mac: return LumenTheme.accent
        case .manual: return LumenTheme.success
        case .system: return .secondary
        }
    }
}

struct BridgePairingSheet: View {
    @ObservedObject var store: LumenStore
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                Button("Done", action: onDismiss)
            }
            BridgeSetupInlineView(store: store)
        }
        .padding(20)
        .frame(width: 580)
        .task {
            await store.scanForBridges()
        }
    }
}
