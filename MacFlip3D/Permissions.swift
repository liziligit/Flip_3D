import AppKit
import ApplicationServices
import CoreGraphics

final class PermissionManager: ObservableObject {
    @Published private(set) var hasScreenRecording = CGPreflightScreenCaptureAccess()
    @Published private(set) var hasAccessibility = AXIsProcessTrusted()

    var hasRequiredPermissions: Bool { hasScreenRecording && hasAccessibility }

    func refresh() {
        hasScreenRecording = CGPreflightScreenCaptureAccess()
        hasAccessibility = AXIsProcessTrusted()
    }

    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        refresh()
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func openScreenRecordingSettings() {
        openSettings("Privacy_ScreenCapture")
    }

    func openAccessibilitySettings() {
        openSettings("Privacy_Accessibility")
    }

    private func openSettings(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }
}
