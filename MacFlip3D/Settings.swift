import AppKit
import SwiftUI

final class SettingsWindowController: NSWindowController {
    private let permissionManager: PermissionManager

    init(preferences: Preferences,
         permissionManager: PermissionManager,
         onShortcutChanged: @escaping () -> Void,
         onPermissionsChanged: @escaping () -> Void) {
        self.permissionManager = permissionManager
        let root = SettingsView(
            preferences: preferences,
            permissions: permissionManager,
            onShortcutChanged: onShortcutChanged,
            onPermissionsChanged: onPermissionsChanged
        )
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Mac Flip 3D 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 590, height: 460))
        window.minSize = NSSize(width: 540, height: 420)
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(selectPermissions: Bool) {
        permissionManager.refresh()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var permissions: PermissionManager
    let onShortcutChanged: () -> Void
    let onPermissionsChanged: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mac Flip 3D").font(.title2.bold())
                    Text("用立体窗口堆叠，在桌面间保持思路不断线。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(24)

            Divider()

            Form {
                Section("切换器") {
                    Toggle("启用全局窗口切换", isOn: $preferences.isEnabled)
                    LabeledContent("快捷键") {
                        ShortcutRecorder(configuration: $preferences.shortcut) {
                            onShortcutChanged()
                        }
                        .frame(width: 150, height: 30)
                    }
                    HStack {
                        Spacer()
                        Button("恢复默认快捷键") {
                            preferences.restoreDefaultShortcut()
                            onShortcutChanged()
                        }
                    }
                    Toggle("减少动态效果", isOn: $preferences.reduceMotion)
                    Toggle("登录时自动启动", isOn: Binding(
                        get: { preferences.launchAtLogin },
                        set: { preferences.launchAtLogin = $0 }
                    ))
                }

                Section("所需权限") {
                    PermissionRow(
                        title: "屏幕录制",
                        detail: "用于生成窗口缩略图，不会保存或上传画面。",
                        granted: permissions.hasScreenRecording,
                        request: {
                            permissions.requestScreenRecording()
                            onPermissionsChanged()
                        },
                        openSettings: permissions.openScreenRecordingSettings
                    )
                    PermissionRow(
                        title: "辅助功能",
                        detail: "用于监听全局快捷键并将选中的窗口带到前台。",
                        granted: permissions.hasAccessibility,
                        request: {
                            permissions.requestAccessibility()
                            onPermissionsChanged()
                        },
                        openSettings: permissions.openAccessibilitySettings
                    )
                    HStack {
                        Text("授权后可能需要重新启动应用。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("重新检测") {
                            permissions.refresh()
                            onPermissionsChanged()
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 540, minHeight: 420)
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let request: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(granted ? "已授权" : "请求授权", action: request)
                .disabled(granted)
            Button("系统设置…", action: openSettings)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    @Binding var configuration: ShortcutConfiguration
    let onChange: () -> Void

    func makeNSView(context: Context) -> ShortcutRecorderButton {
        let button = ShortcutRecorderButton()
        button.configuration = configuration
        button.onRecord = { value in
            configuration = value
            onChange()
        }
        return button
    }

    func updateNSView(_ nsView: ShortcutRecorderButton, context: Context) {
        nsView.configuration = configuration
    }
}

private final class ShortcutRecorderButton: NSButton {
    var configuration: ShortcutConfiguration = .default { didSet { updateTitle() } }
    var onRecord: ((ShortcutConfiguration) -> Void)?
    private var monitor: Any?
    private var recording = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .rounded
        target = self
        action = #selector(beginRecording)
        setAccessibilityLabel("录制全局快捷键")
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { stopRecording() }

    @objc private func beginRecording() {
        guard !recording else { return }
        recording = true
        title = "请按快捷键…"
        window?.makeFirstResponder(self)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.record(event)
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.isEmpty, event.keyCode != 53 else {
            stopRecording()
            updateTitle()
            return
        }
        let supported = flags.intersection([.command, .option, .control, .shift])
        let cgFlags = CGEventFlags(rawValue: UInt64(supported.rawValue))
        onRecord?(ShortcutConfiguration(keyCode: event.keyCode, modifiers: cgFlags.rawValue))
        stopRecording()
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    private func updateTitle() {
        guard !recording else { return }
        title = configuration.displayName
    }
}
