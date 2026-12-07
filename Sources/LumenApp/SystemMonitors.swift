import AppKit
import Carbon
import CoreMediaIO
import Foundation
import LumenCore
import ServiceManagement

@MainActor
public final class MacSystemMonitor {
    private weak var store: LumenStore?
    private var onTogglePopover: (() -> Void)?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var lockObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var cameraPollTask: Task<Void, Never>?
    private var lastHardwareCameraActive: Bool = false
    private var hotKeyRefs: [EventHotKeyRef] = []

    public init(store: LumenStore, onTogglePopover: (() -> Void)? = nil) {
        self.store = store
        self.onTogglePopover = onTogglePopover
    }

    public func start() {
        setupWorkspaceObservers()
        setupCameraMonitor()
        setupGlobalHotKeys()
    }

    public func stop() {
        if let o = sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = lockObserver { DistributedNotificationCenter.default().removeObserver(o) }
        if let o = unlockObserver { DistributedNotificationCenter.default().removeObserver(o) }
        cameraPollTask?.cancel()
        for ref in hotKeyRefs { UnregisterEventHotKey(ref) }
        hotKeyRefs.removeAll()
    }

    private func setupWorkspaceObservers() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.store?.handleMacSleepState(true)
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let store = self?.store else { return }
                store.handleMacSleepState(false)
                if store.hasPairedBridge {
                    await store.refreshRealBridges()
                }
            }
        }

        lockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.store?.handleMacSleepState(true)
            }
        }

        unlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.store?.handleMacSleepState(false)
            }
        }
    }

    private func setupCameraMonitor() {
        cameraPollTask?.cancel()
        cameraPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { break }
                let active = Self.isAnyCameraRunning()
                await MainActor.run {
                    guard let self, let store = self.store else { return }
                    if active != self.lastHardwareCameraActive {
                        self.lastHardwareCameraActive = active
                        store.handleCameraStateChanged(active)
                    }
                }
            }
        }
    }

    private nonisolated static func isAnyCameraRunning() -> Bool {
        var propertyAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &propertyAddress, 0, nil, &dataSize) == noErr,
              dataSize > 0
        else { return false }

        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        var usedSize: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &propertyAddress, 0, nil, dataSize, &usedSize, &devices) == noErr else {
            return false
        }

        var runningAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )

        for dev in devices {
            var isRunning: UInt32 = 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            var used: UInt32 = 0
            if CMIOObjectGetPropertyData(dev, &runningAddr, 0, nil, size, &used, &isRunning) == noErr, isRunning != 0 {
                return true
            }
        }
        return false
    }

    // MARK: - Global Hotkey (⌃⌥0 All Lights Off)

    private func setupGlobalHotKeys() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                let monitor = Unmanaged<MacSystemMonitor>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    monitor.handleHotKey(id: id)
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            nil
        )

        let mods = UInt32(controlKey | optionKey)
        registerHotKey(id: 1, keyCode: UInt32(kVK_ANSI_0), modifiers: mods) // ⌃⌥0 All Off
        registerHotKey(id: 2, keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(cmdKey | shiftKey)) // ⌘⇧L Toggle Popover
    }

    private func registerHotKey(id: UInt32, keyCode: UInt32, modifiers: UInt32) {
        let sig: OSType = 0x4C554D4E // 'LUMN'
        let hotKeyID = EventHotKeyID(signature: sig, id: id)
        var ref: EventHotKeyRef?
        if RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
            hotKeyRefs.append(ref)
        }
    }

    private func handleHotKey(id: UInt32) {
        if id == 2 {
            onTogglePopover?()
            return
        }
        guard let store, store.hasPairedBridge else { return }
        if id == 1 {
            store.allLightsOff(source: .mac)
        }
    }

    public static func isLaunchAtLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    public static func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Requires app inside /Applications
        }
    }
}
