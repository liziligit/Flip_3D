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

        // 并发抓取各窗口缩略图，取代原先的串行循环，显著缩短载入时间。
        let targets = Array(candidates.prefix(30))
        let results: [WindowDescriptor] = await withTaskGroup(of: (Int, WindowDescriptor?).self) { [weak self] group in
            for (index, window) in targets.enumerated() {
                guard let app = window.owningApplication else { continue }
                group.addTask { [weak self] in
                    guard let self else { return (index, nil) }
                    let configuration = SCStreamConfiguration()
                    let maxWidth: CGFloat = 900
                    let scale = min(1, maxWidth / max(window.frame.width, 1))
                    configuration.width = max(1, Int(window.frame.width * scale * 2))
                    configuration.height = max(1, Int(window.frame.height * scale * 2))
                    configuration.showsCursor = false
                    configuration.captureResolution = .best
                    let filter = SCContentFilter(desktopIndependentWindow: window)
                    let captured = (try? await SCScreenshotManager.captureImage(
                        contentFilter: filter,
                        configuration: configuration
                    )) ?? self.fallbackThumbnail()
                    // 裁掉缩略图四周的透明边，确保窗口内容铺满整张 CGImage，
                    // 避免小窗口预览时内容偏在卡片左上角。
                    let image = self.trimmingTransparentInsets(captured)
                    let title = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? app.applicationName
                    return (index, WindowDescriptor(
                        id: window.windowID,
                        processID: app.processID,
                        applicationName: app.applicationName,
                        title: title,
                        frame: window.frame,
                        thumbnail: image
                    ))
                }
            }
            var map: [Int: WindowDescriptor] = [:]
            for await (index, descriptor) in group {
                if let descriptor { map[index] = descriptor }
            }
            return targets.indices.compactMap { map[$0] }
        }

        guard !results.isEmpty else { throw WindowProviderError.noWindows }
        logger.info("成功生成缩略图：\(results.count)")
        return results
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

    /// 裁剪 CGImage 四周的透明像素，返回仅含实际内容区域的子图。
    /// 用于消除小窗口缩略图边缘的透明留白，使内容铺满整张图。
    /// 为降低开销，先降采样到 256px 扫描边界，再映射回原图裁剪。
    private func trimmingTransparentInsets(_ image: CGImage) -> CGImage {
        let ow = image.width
        let oh = image.height
        guard ow > 1, oh > 1 else { return image }

        let maxDim: CGFloat = 256
        let s = min(1, maxDim / max(CGFloat(ow), CGFloat(oh)))
        let sw = max(1, Int(CGFloat(ow) * s))
        let sh = max(1, Int(CGFloat(oh) * s))
        let bytesPerPixel = 4
        var pixels = [UInt8](repeating: 0, count: sw * sh * bytesPerPixel)
        guard let context = CGContext(data: &pixels,
                                      width: sw,
                                      height: sh,
                                      bitsPerComponent: 8,
                                      bytesPerRow: sw * bytesPerPixel,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: sw, height: sh))

        let threshold: UInt8 = 8
        var minX = sw
        var minY = sh
        var maxX = 0
        var maxY = 0
        var found = false
        for y in 0..<sh {
            let rowBase = y * sw
            for x in 0..<sw {
                if pixels[(rowBase + x) * bytesPerPixel + 3] > threshold {
                    if !found { found = true }
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard found, maxX > minX, maxY > minY else { return image }

        let invS = 1 / s
        let cropX = max(0, Int(CGFloat(minX) * invS))
        let cropY = max(0, Int(CGFloat(minY) * invS))
        let cropW = min(ow - cropX, Int(CGFloat(maxX - minX + 1) * invS) + 1)
        let cropH = min(oh - cropY, Int(CGFloat(maxY - minY + 1) * invS) + 1)
        let cropRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
        return image.cropping(to: cropRect) ?? image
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
