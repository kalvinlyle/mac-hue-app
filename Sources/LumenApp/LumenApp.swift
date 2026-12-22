import AppKit
import LumenCore
import SwiftUI

enum StudioTab: String, CaseIterable, Identifiable {
    case rooms = "Rooms & Lights"
    case scenes = "Scenes"
    case devices = "Devices"
    case automations = "Automations"
    case activity = "Activity & Health"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .rooms: return "lightbulb.fill"
        case .scenes: return "sparkles"
        case .devices: return "sensor.tag.radiowaves.forward.fill"
        case .automations: return "clock.arrow.2.circlepath"
        case .activity: return "waveform.path.ecg"
        }
    }
}

@MainActor
final class LumenAppDelegate: NSObject, NSApplicationDelegate {
    let store = LumenStore()
    var monitor: MacSystemMonitor?
    var statusBar: StatusBarController?
    var onOpenStudio: (() -> Void)?
    var onOpenPairing: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        if monitor == nil {
            let m = MacSystemMonitor(store: store) { [weak self] in
                self?.statusBar?.togglePopoverFromHotKey()
            }
            m.start()
            monitor = m
        }

        // Default preferred menu bar position near the right side (visible beside Wi-Fi/Battery on notched MacBooks)
        let prefKey = "NSStatusItem Preferred Position LumenStatusItem"
        if UserDefaults.standard.object(forKey: prefKey) == nil {
            UserDefaults.standard.set(160.0, forKey: prefKey)
        }

        if statusBar == nil {
            statusBar = StatusBarController(
                store: store,
                onOpenStudio: { [weak self] in
                    self?.bringStudioToFront()
                },
                onOpenPairing: { [weak self] in
                    self?.bringStudioToFront()
                    self?.onOpenPairing?()
                }
            )
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            _ = store.handleURL(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar when the Studio window is closed
        false
    }

    private func bringStudioToFront() {
        NSApp.activate(ignoringOtherApps: true)
        if let win = NSApp.windows.first(where: { $0.title.contains("Lumen") }) {
            win.makeKeyAndOrderFront(nil)
        } else {
            onOpenStudio?()
        }
    }
}

@main
struct LumenApp: App {
    @NSApplicationDelegateAdaptor(LumenAppDelegate.self) private var appDelegate
    @State private var selectedTab: StudioTab = .rooms
    @State private var showPairingSheet: Bool = false
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Lumen Studio", id: "studio") {
            StudioRootView(
                store: appDelegate.store,
                selectedTab: $selectedTab,
                showPairingSheet: $showPairingSheet
            )
            .frame(minWidth: 960, minHeight: 680)
            .onAppear {
                appDelegate.onOpenStudio = {
                    openWindow(id: "studio")
                }
                appDelegate.onOpenPairing = {
                    showPairingSheet = true
                }
            }
        }
        .defaultSize(width: 1160, height: 780)
    }
}

struct StudioRootView: View {
    @ObservedObject var store: LumenStore
    @Binding var selectedTab: StudioTab
    @Binding var showPairingSheet: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationSplitView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(LinearGradient(colors: [Color(hex: "#f7c768"), Color(hex: "#c7760a")], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 30, height: 30)
                            .overlay(Text("L").font(.system(size: 16, weight: .heavy)).foregroundStyle(Color(hex: "#1a1306")))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Lumen")
                                .font(.system(size: 15, weight: .bold))
                            Text("CLIP v2 · Local Only")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)

                    List(StudioTab.allCases, selection: $selectedTab) { tab in
                        HStack {
                            Label(tab.rawValue, systemImage: tab.icon)
                            Spacer()
                            Text(badgeCount(for: tab))
                                .font(.system(size: 11, design: .monospaced).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .tag(tab)
                    }
                    .listStyle(.sidebar)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("BRIDGES")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("+ Pair") {
                                showPairingSheet = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        if store.bridges.isEmpty {
                            Text("Not paired yet")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(store.bridges) { b in
                                HStack(spacing: 6) {
                                    StatusDot(color: b.status == .connected ? LumenTheme.success : LumenTheme.danger)
                                    Text(b.name)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(b.model == .bridgePro ? "Pro" : "v2")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
                .navigationSplitViewColumnWidth(min: 205, ideal: 220, max: 250)
            } detail: {
                Group {
                    switch selectedTab {
                    case .rooms:
                        RoomsView(store: store) { showPairingSheet = true }
                    case .scenes:
                        ScenesView(store: store) { showPairingSheet = true }
                    case .devices:
                        DevicesView(store: store)
                    case .automations:
                        AutomationsView(store: store)
                    case .activity:
                        ActivityHealthView(store: store)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showPairingSheet = true
                        } label: {
                            Label(store.hasPairedBridge ? "Add Bridge" : "Pair Bridge", systemImage: "wifi")
                        }
                    }
                }
            }

            if let toast = store.statusToast {
                Text(toast)
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                    .shadow(radius: 10)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.statusToast)
        .sheet(isPresented: $showPairingSheet) {
            BridgePairingSheet(store: store) {
                showPairingSheet = false
            }
        }
    }

    private func badgeCount(for tab: StudioTab) -> String {
        switch tab {
        case .rooms: return "\(store.rooms.count)"
        case .scenes: return "\(store.scenes.count)"
        case .devices: return "\(store.devices.count)"
        case .automations: return "\(store.bridgeBehaviors.count + store.macAutomations.count)"
        case .activity: return "\(store.events.count)"
        }
    }
}
