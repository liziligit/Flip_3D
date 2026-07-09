import AppKit
import ApplicationServices
import OSLog
import ScreenCaptureKit

struct WindowDescriptor {
    let id: CGWindowID
    let processID: pid_t
    let applicationName: String
    let title: String
    let frame: CGRect
    let thumbnail: CGImage
}

protocol WindowProviding {
    func visibleWindows() async throws -> [WindowDescriptor]
}

protocol WindowActivating {
    func activate(_ window: WindowDescriptor)
}

enum WindowProviderError: LocalizedError {
    case permissionMissing
    case noWindows

    var errorDescription: String? {
        switch self {
        case .permissionMissing: return "需要屏幕录制权限才能显示窗口预览。"
        case .noWindows: return "当前桌面没有可切换的窗口。"
        }
    }
}

final class ScreenCaptureWindowProvider: WindowProviding {
    private let logger = Logger(subsystem: "com.local.MacFlip3D", category: "Capture")

    func visibleWindows() async throws -> [WindowDescriptor] {
        guard CGPreflightScreenCaptureAccess() else { throw WindowProviderError.permissionMissing }

        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let candidates = content.windows.filter { window in
            guard let app = window.owningApplication else { return false }
            let frame = window.frame
            return app.processID != ownPID &&
                window.windowLayer == 0 &&
                frame.width >= 160 && frame.height >= 100
        }
        logger.info("检测到候选窗口：\(candidates.count)")

        var result: [WindowDescriptor] = []
        for window in candidates.prefix(30) {
            guard let app = window.owningApplication else { continue }
            let configuration = SCStreamConfiguration()
            let maxWidth: CGFloat = 900
            let scale = min(1, maxWidth / max(window.frame.width, 1))
            configuration.width = max(1, Int(window.frame.width * scale * 2))
            configuration.height = max(1, Int(window.frame.height * scale * 2))
            configuration.showsCursor = false
            configuration.captureResolution = .best
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let image = (try? await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )) ?? fallbackThumbnail()
            let title = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? app.applicationName
            result.append(WindowDescriptor(
                id: window.windowID,
                processID: app.processID,
                applicationName: app.applicationName,
                title: title,
                frame: window.frame,
                thumbnail: image
            ))
        }

        guard !result.isEmpty else { throw WindowProviderError.noWindows }
        logger.info("成功生成缩略图：\(result.count)")
        return result
    }

    private func fallbackThumbnail() -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8,
                                bytesPerRow: 0, space: colorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.windowBackgroundColor.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
        return context.makeImage()!
    }
}

final class AccessibilityWindowActivator: WindowActivating {
    func activate(_ window: WindowDescriptor) {
        let appElement = AXUIElementCreateApplication(window.processID)
        guard let windows: [AXUIElement] = attribute(kAXWindowsAttribute, from: appElement) else {
            NSRunningApplication(processIdentifier: window.processID)?.activate(options: [.activateAllWindows])
            return
        }

        let target = windows.min { lhs, rhs in
            score(lhs, descriptor: window) < score(rhs, descriptor: window)
        }
        NSRunningApplication(processIdentifier: window.processID)?.activate(options: [.activateAllWindows])
        if let target {
            AXUIElementPerformAction(target, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, target)
        }
    }

    private func score(_ element: AXUIElement, descriptor: WindowDescriptor) -> CGFloat {
        let title: String = attribute(kAXTitleAttribute, from: element) ?? ""
        var value: CGFloat = title == descriptor.title ? 0 : 10_000
        if let position = pointAttribute(kAXPositionAttribute, from: element),
           let size = sizeAttribute(kAXSizeAttribute, from: element) {
            value += abs(position.x - descriptor.frame.origin.x)
            value += abs(position.y - descriptor.frame.origin.y)
            value += abs(size.width - descriptor.frame.width)
            value += abs(size.height - descriptor.frame.height)
        }
        return value
    }

    private func attribute<T>(_ name: String, from element: AXUIElement) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private func pointAttribute(_ name: String, from element: AXUIElement) -> CGPoint? {
        guard let value: AXValue = attribute(name, from: element), AXValueGetType(value) == .cgPoint else { return nil }
        var output = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &output) ? output : nil
    }

    private func sizeAttribute(_ name: String, from element: AXUIElement) -> CGSize? {
        guard let value: AXValue = attribute(name, from: element), AXValueGetType(value) == .cgSize else { return nil }
        var output = CGSize.zero
        return AXValueGetValue(value, .cgSize, &output) ? output : nil
    }
}
