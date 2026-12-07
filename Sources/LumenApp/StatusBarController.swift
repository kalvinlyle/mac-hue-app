import AppKit
import Combine
import LumenCore
import SwiftUI

/// Non-activating floating panel that renders cleanly above full-screen macOS Spaces
/// without stealing focus or switching Spaces.
private final class MenuBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        animationBehavior = .utilityWindow
    }
}

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let panel: MenuBarPanel
    private let hostingController: NSHostingController<AnyView>
    private var cancellables: Set<AnyCancellable> = []
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private weak var store: LumenStore?

    init(
        store: LumenStore,
        onOpenStudio: @escaping () -> Void,
        onOpenPairing: @escaping () -> Void
    ) {
        self.store = store
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem.autosaveName = "LumenStatusItem"

        self.panel = MenuBarPanel(contentRect: NSRect(x: 0, y: 0, width: 348, height: 460))

        var closeHandler: (() -> Void)?
        let wrappedRoot = AnyView(
            MenuBarPopoverView(
                store: store,
                openStudio: {
                    closeHandler?()
                    onOpenStudio()
                },
                openPairing: {
                    closeHandler?()
                    onOpenPairing()
                }
            )
            .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )

        self.hostingController = NSHostingController(rootView: wrappedRoot)
        super.init()

        closeHandler = { [weak self] in
            self?.closePanel()
        }

        hostingController.view.wantsLayer = true
        hostingController.view.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentViewController = hostingController

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.toolTip = "Lumen — Philips Hue Control & Quick Settings"
        }

        updateStatusButton()

        store.$rooms
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusButton()
            }
            .store(in: &cancellables)
    }

    func teardown() {
        stopDismissMonitors()
    }

    private func updateStatusButton() {
        guard let button = statusItem.button, let store else { return }
        let onCount = store.activeRoomCount
        let symbolName = onCount > 0 ? "lightbulb.fill" : "lightbulb"
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Lumen Hue Control")?
            .withSymbolConfiguration(config) {
            image.isTemplate = true
            button.image = image
        }
        button.imagePosition = onCount > 0 ? .imageLeading : .imageOnly
        button.title = onCount > 0 ? " \(onCount)" : ""
    }

    func togglePopoverFromHotKey() {
        togglePanel(nil)
    }

    @objc private func togglePanel(_ sender: AnyObject?) {
        if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func openPanel() {
        store?.refreshIfStale()

        // Compute tight SwiftUI fitting height so there is no awkward empty space
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.sizeThatFits(in: NSSize(width: 348, height: 560))
        let panelWidth: CGFloat = 348
        let hasRooms = !(store?.rooms.isEmpty ?? true)
        let targetHeight: CGFloat = hasRooms ? 480 : 280
        let panelHeight: CGFloat = max(targetHeight, min(540, fitting.height))

        let screen = statusItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)

        var originX = screenFrame.maxX - panelWidth - 12
        var originY = screenFrame.maxY - 38 - panelHeight

        if let button = statusItem.button, let btnWindow = button.window {
            let btnRectInWindow = button.convert(button.bounds, to: nil)
            let btnRectOnScreen = btnWindow.convertToScreen(btnRectInWindow)
            originX = btnRectOnScreen.midX - (panelWidth / 2)
            originY = btnRectOnScreen.minY - panelHeight - 6
        }

        // Clamp horizontally inside screen bounds
        let minX = screenFrame.minX + 8
        let maxX = screenFrame.maxX - panelWidth - 8
        originX = max(minX, min(maxX, originX))
        originY = max(screenFrame.minY + 12, originY)

        panel.setFrame(NSRect(x: originX, y: originY, width: panelWidth, height: panelHeight), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()

        startDismissMonitors()
    }

    private func closePanel() {
        panel.orderOut(nil)
        stopDismissMonitors()
    }

    private func startDismissMonitors() {
        stopDismissMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible else { return }
                let mouseLoc = NSEvent.mouseLocation
                if self.panel.frame.contains(mouseLoc) { return }
                if let button = self.statusItem.button, let btnWin = button.window {
                    let btnScreen = btnWin.convertToScreen(button.convert(button.bounds, to: nil))
                    if btnScreen.contains(mouseLoc) { return }
                }
                self.closePanel()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.closePanel()
                return nil
            }
            return event
        }
    }

    private func stopDismissMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }
}
