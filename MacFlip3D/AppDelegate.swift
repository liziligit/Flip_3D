import AppKit
import ApplicationServices
import CoreGraphics
import OSLog
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "com.local.MacFlip3D", category: "App")
    private let preferences = Preferences.shared
    private let permissionManager = PermissionManager()
    private let windowProvider = ScreenCaptureWindowProvider()
    private let windowActivator = AccessibilityWindowActivator()
    private var overlayController: FlipOverlayController!
    private var sessionController: FlipSessionController!
    private lazy var shortcutMonitor = GlobalShortcutMonitor(preferences: preferences) { [weak self] action in
        self?.handleShortcut(action)
    }
    private lazy var settingsController = SettingsWindowController(
        preferences: preferences,
        permissionManager: permissionManager,
        onShortcutChanged: { [weak self] in self?.shortcutMonitor.restart() },
        onPermissionsChanged: { [weak self] in self?.handlePermissionsChanged() }
    )
    private var statusItem: NSStatusItem!
    private var enabledItem: NSMenuItem!
    private var waitingForPermissions = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        overlayController = FlipOverlayController(
            onSelect: { [weak self] index in self?.sessionController.select(index: index) },
            onConfirm: { [weak self] index in self?.sessionController.confirm(index: index) },
            onCancel: { [weak self] in self?.sessionController.cancel() }
        )
        sessionController = FlipSessionController(
            provider: windowProvider,
            activator: windowActivator,
            overlay: overlayController,
            preferences: preferences
        )
        configureStatusItem()
        shortcutMonitor.start()
        logger.info("启动权限状态：屏幕录制=\(self.permissionManager.hasScreenRecording), 辅助功能=\(self.permissionManager.hasAccessibility)")

        startInitialExperience()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        permissionManager.refresh()
        if permissionManager.hasRequiredPermissions {
            sessionController.begin(direction: .forward)
        } else {
            waitingForPermissions = true
            settingsController.show(selectPermissions: true)
        }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        handlePermissionsChanged()
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcutMonitor.stop()
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "rectangle.stack.fill", accessibilityDescription: "Mac Flip 3D")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Mac Flip 3D"
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "立即显示", action: #selector(showNow), keyEquivalent: "")
        enabledItem = menu.addItem(withTitle: "启用", action: #selector(toggleEnabled), keyEquivalent: "")
        enabledItem.state = preferences.isEnabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "打开设置…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Mac Flip 3D", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        statusItem.menu = menu
    }

    @objc private func showNow() {
        permissionManager.refresh()
        if permissionManager.hasRequiredPermissions {
            sessionController.begin(direction: .forward)
        } else {
            waitingForPermissions = true
            settingsController.show(selectPermissions: true)
        }
    }

    @objc private func toggleEnabled() {
        preferences.isEnabled.toggle()
        enabledItem.state = preferences.isEnabled ? .on : .off
    }

    @objc private func openSettings() {
        settingsController.show(selectPermissions: false)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func handleShortcut(_ action: ShortcutAction) {
        guard preferences.isEnabled else { return }
        switch action {
        case .cycle(let direction):
            if sessionController.isActive {
                sessionController.cycle(direction: direction)
            } else {
                sessionController.begin(direction: direction)
            }
        case .confirm:
            sessionController.confirmSelection()
        case .cancel:
            sessionController.cancel()
        case .move(let direction):
            sessionController.cycle(direction: direction)
        }
    }

    private func restartShortcutMonitorIfAuthorized() {
        guard permissionManager.hasAccessibility else { return }
        shortcutMonitor.restart()
    }

    private func handlePermissionsChanged() {
        permissionManager.refresh()
        restartShortcutMonitorIfAuthorized()
        if waitingForPermissions && permissionManager.hasRequiredPermissions {
            waitingForPermissions = false
            settingsController.close()
            sessionController.begin(direction: .forward)
        }
    }

    private func startInitialExperience() {
        permissionManager.refresh()
        if permissionManager.hasRequiredPermissions {
            sessionController.begin(direction: .forward)
        } else {
            waitingForPermissions = true
            settingsController.show(selectPermissions: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self else { return }
                if !self.permissionManager.hasAccessibility {
                    self.permissionManager.requestAccessibility()
                }
                if !self.permissionManager.hasScreenRecording {
                    self.permissionManager.requestScreenRecording()
                }
            }
        }
    }
}
