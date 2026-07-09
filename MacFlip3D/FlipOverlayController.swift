import AppKit
import QuartzCore

final class FlipOverlayController: NSObject {
    private let onSelect: (Int) -> Void
    private let onConfirm: (Int) -> Void
    private let onCancel: () -> Void
    private var panel: FlipPanel?
    private var flipView: FlipView?

    var isVisible: Bool { panel?.isVisible == true }

    init(onSelect: @escaping (Int) -> Void,
         onConfirm: @escaping (Int) -> Void,
         onCancel: @escaping () -> Void) {
        self.onSelect = onSelect
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    func show(windows: [WindowDescriptor], selectedIndex: Int, reduceMotion: Bool) {
        panel?.orderOut(nil)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }

        let panel = FlipPanel(contentRect: screen.frame,
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: false)
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false

        let view = FlipView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onSelect = onSelect
        view.onConfirm = onConfirm
        view.onCancel = onCancel
        panel.contentView = view
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.panel = panel
        flipView = view
        view.present(windows: windows, selectedIndex: selectedIndex, reduceMotion: reduceMotion, screenSize: screen.frame.size)
    }

    func updateSelection(_ index: Int, reduceMotion: Bool) {
        flipView?.updateSelection(index, animated: !reduceMotion)
    }

    func showMessage(_ text: String) {
        panel?.orderOut(nil)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        let panel = FlipPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let view = FlipView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onCancel = onCancel
        panel.contentView = view
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        flipView = view
        view.showMessage(text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self, weak panel] in
            guard let self, self.panel === panel else { return }
            self.onCancel()
        }
    }

    func showLoading() {
        panel?.orderOut(nil)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        let panel = FlipPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let view = FlipView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onCancel = onCancel
        panel.contentView = view
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.panel = panel
        flipView = view
        view.showMessage("正在载入窗口…")
    }

    func dismiss(confirming index: Int?, reduceMotion: Bool, completion: @escaping () -> Void) {
        guard let panel else { completion(); return }
        flipView?.dismiss(confirming: index, animated: !reduceMotion) { [weak self, weak panel] in
            panel?.orderOut(nil)
            self?.panel = nil
            self?.flipView = nil
            completion()
        }
    }
}

final class FlipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class FlipView: NSView {
    var onSelect: ((Int) -> Void)?
    var onConfirm: ((Int) -> Void)?
    var onCancel: (() -> Void)?

    private let visualEffect = NSVisualEffectView()
    private let sceneLayer = CALayer()
    private let titleLabel = NSTextField(labelWithString: "")
    private let appLabel = NSTextField(labelWithString: "")
    private var cardLayers: [CALayer] = []
    private var windows: [WindowDescriptor] = []
    private var selectedIndex = 0
    private var screenSize: CGSize = .zero
    private var imageLayers: [CALayer] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor

        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 28
        visualEffect.layer?.borderWidth = 1
        visualEffect.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        addSubview(visualEffect)

        sceneLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        visualEffect.layer?.addSublayer(sceneLayer)

        titleLabel.font = .systemFont(ofSize: 19, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(titleLabel)

        appLabel.font = .systemFont(ofSize: 13, weight: .medium)
        appLabel.textColor = .secondaryLabelColor
        appLabel.alignment = .center
        addSubview(appLabel)

        setAccessibilityRole(.group)
        setAccessibilityLabel("窗口切换器")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let width = min(bounds.width - 100, 1120)
        let height = min(bounds.height - 100, 720)
        visualEffect.frame = NSRect(x: (bounds.width - width) / 2,
                                    y: (bounds.height - height) / 2,
                                    width: width, height: height)
        sceneLayer.frame = visualEffect.bounds
        titleLabel.frame = NSRect(x: visualEffect.frame.minX + 60,
                                  y: visualEffect.frame.minY + 35,
                                  width: width - 120, height: 26)
        appLabel.frame = NSRect(x: visualEffect.frame.minX + 60,
                                y: visualEffect.frame.minY + 16,
                                width: width - 120, height: 18)
        layoutCards(animated: false)
    }

    func present(windows: [WindowDescriptor], selectedIndex: Int, reduceMotion: Bool, screenSize: CGSize) {
        self.windows = windows
        self.selectedIndex = selectedIndex
        self.screenSize = screenSize
        cardLayers.forEach { $0.removeFromSuperlayer() }
        cardLayers = []
        imageLayers = []
        for (index, window) in windows.enumerated() {
            let card = CALayer()
            card.backgroundColor = NSColor.windowBackgroundColor.cgColor
            card.cornerRadius = 14
            card.masksToBounds = false
            card.shadowColor = NSColor.black.cgColor
            card.shadowOpacity = 0.48
            card.shadowRadius = 24
            card.shadowOffset = CGSize(width: 0, height: -8)
            card.borderWidth = index == selectedIndex ? 4 : 1
            card.borderColor = index == selectedIndex
                ? NSColor.controlAccentColor.cgColor
                : NSColor.white.withAlphaComponent(0.25).cgColor

            let imageLayer = CALayer()
            imageLayer.contents = window.thumbnail
            imageLayer.contentsGravity = .resizeAspect
            imageLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            imageLayer.cornerRadius = 14
            imageLayer.masksToBounds = true
            card.addSublayer(imageLayer)

            sceneLayer.addSublayer(card)
            cardLayers.append(card)
            imageLayers.append(imageLayer)
        }
        updateLabels()
        layoutSubtreeIfNeeded()
        layoutCards(animated: !reduceMotion)
        if !reduceMotion {
            visualEffect.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                visualEffect.animator().alphaValue = 1
            }
        }
    }

    func updateSelection(_ index: Int, animated: Bool) {
        guard windows.indices.contains(index) else { return }
        selectedIndex = index
        updateLabels()
        layoutCards(animated: animated)
    }

    func showMessage(_ text: String) {
        visualEffect.frame = NSRect(x: bounds.midX - 260, y: bounds.midY - 70, width: 520, height: 140)
        titleLabel.stringValue = text
        titleLabel.frame = NSRect(x: bounds.midX - 220, y: bounds.midY - 15, width: 440, height: 30)
    }

    func dismiss(confirming index: Int?, animated: Bool, completion: @escaping () -> Void) {
        guard animated else { completion(); return }
        if let index, cardLayers.indices.contains(index) {
            let card = cardLayers[index]
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.18)
            card.transform = CATransform3DMakeScale(1.12, 1.12, 1)
            card.opacity = 0
            CATransaction.commit()
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            visualEffect.animator().alphaValue = 0
        }, completionHandler: completion)
    }

    override func mouseDown(with event: NSEvent) {
        let point = layer?.convert(event.locationInWindow, from: nil) ?? .zero
        // 仅点击时前置窗口；鼠标悬停不再触发切换
        if let index = cardLayers.lastIndex(where: { ($0.presentation()?.frame.contains(point) ?? false) || $0.frame.contains(point) }) {
            onConfirm?(index)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard !windows.isEmpty, abs(event.scrollingDeltaY) > 0.5 else { return }
        let delta = event.scrollingDeltaY < 0 ? 1 : -1
        onSelect?((selectedIndex + delta + windows.count) % windows.count)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() }
    }

    private func layoutCards(animated: Bool) {
        guard !cardLayers.isEmpty, sceneLayer.bounds.width > 0 else { return }
        let maxCardWidth = min(sceneLayer.bounds.width * 0.58, 650)
        let maxCardHeight = min(sceneLayer.bounds.height * 0.62, 420)
        // 以屏幕尺寸为参考确定统一缩放比例：全屏窗口卡片填满最大卡片区，
        // 非全屏（较小）窗口按同一比例缩小，从而真实反映各窗口的尺寸差异。
        let refWidth = max(screenSize.width, 1)
        let refHeight = max(screenSize.height, 1)
        let uniformScale = min(maxCardWidth / refWidth, maxCardHeight / refHeight)
        let center = CGPoint(x: sceneLayer.bounds.midX, y: sceneLayer.bounds.midY + 25)

        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.22 : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (index, card) in cardLayers.enumerated() {
            let relative = wrappedDistance(from: selectedIndex, to: index, count: cardLayers.count)
            let depth = CGFloat(abs(relative))
            let depthScale = max(0.62, 1 - depth * 0.085)
            let x = center.x + CGFloat(relative) * min(92, sceneLayer.bounds.width * 0.095)
            let y = center.y + depth * 16
            let cardWidth = max(1, windows[index].frame.width * uniformScale)
            let cardHeight = max(1, windows[index].frame.height * uniformScale)
            card.bounds = CGRect(x: 0, y: 0, width: cardWidth, height: cardHeight)
            card.position = CGPoint(x: x, y: y)
            if imageLayers.indices.contains(index) {
                imageLayers[index].frame = card.bounds
            }
            var transform = CATransform3DIdentity
            transform.m34 = -1 / 1000
            transform = CATransform3DTranslate(transform, 0, 0, -depth * 105)
            transform = CATransform3DRotate(transform, CGFloat(relative) * -0.055, 0, 1, 0)
            transform = CATransform3DScale(transform, depthScale, depthScale, 1)
            card.transform = transform
            card.zPosition = CGFloat(cardLayers.count - abs(relative))
            card.opacity = depth > 7 ? 0 : Float(max(0.25, 1 - depth * 0.1))
            card.borderWidth = index == selectedIndex ? 4 : 1
            card.borderColor = index == selectedIndex
                ? NSColor.controlAccentColor.cgColor
                : NSColor.white.withAlphaComponent(0.22).cgColor
        }
        CATransaction.commit()
    }

    private func wrappedDistance(from selected: Int, to index: Int, count: Int) -> Int {
        var distance = index - selected
        if distance > count / 2 { distance -= count }
        if distance < -count / 2 { distance += count }
        return distance
    }

    private func updateLabels() {
        guard windows.indices.contains(selectedIndex) else { return }
        titleLabel.stringValue = windows[selectedIndex].title
        appLabel.stringValue = windows[selectedIndex].applicationName
        setAccessibilityValue("\(windows[selectedIndex].applicationName)，\(windows[selectedIndex].title)")
    }
}
