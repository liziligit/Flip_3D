import AppKit
import OSLog

final class FlipSessionController {
    private let logger = Logger(subsystem: "com.local.MacFlip3D", category: "Session")
    private let provider: WindowProviding
    private let activator: WindowActivating
    private let overlay: FlipOverlayController
    private let preferences: Preferences
    private(set) var windows: [WindowDescriptor] = []
    private(set) var selectedIndex = 0
    private var loadTask: Task<Void, Never>?
    private var confirmAfterLoading = false

    var isActive: Bool { overlay.isVisible || loadTask != nil }

    init(provider: WindowProviding,
         activator: WindowActivating,
         overlay: FlipOverlayController,
         preferences: Preferences) {
        self.provider = provider
        self.activator = activator
        self.overlay = overlay
        self.preferences = preferences
    }

    func begin(direction: CycleDirection) {
        guard !isActive else { cycle(direction: direction); return }
        confirmAfterLoading = false
        overlay.showLoading()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                windows = try await provider.visibleWindows()
                guard !Task.isCancelled else { return }
                selectedIndex = windows.count > 1 ? (direction == .forward ? 1 : windows.count - 1) : 0
                overlay.show(windows: windows, selectedIndex: selectedIndex, reduceMotion: preferences.reduceMotion)
                loadTask = nil
                if confirmAfterLoading {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        self?.confirmSelection()
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                logger.error("窗口会话失败：\(error.localizedDescription, privacy: .public)")
                overlay.showMessage(error.localizedDescription)
                loadTask = nil
            }
        }
    }

    func cycle(direction: CycleDirection) {
        guard !windows.isEmpty, overlay.isVisible else { return }
        selectedIndex = direction == .forward
            ? (selectedIndex + 1) % windows.count
            : (selectedIndex - 1 + windows.count) % windows.count
        overlay.updateSelection(selectedIndex, reduceMotion: preferences.reduceMotion)
    }

    func select(index: Int) {
        guard windows.indices.contains(index) else { return }
        selectedIndex = index
        overlay.updateSelection(index, reduceMotion: preferences.reduceMotion)
    }

    func confirm(index: Int) {
        select(index: index)
        confirmSelection()
    }

    func confirmSelection() {
        if loadTask != nil && windows.isEmpty {
            confirmAfterLoading = true
            return
        }
        guard overlay.isVisible else {
            if loadTask != nil { confirmAfterLoading = true }
            return
        }
        guard windows.indices.contains(selectedIndex) else { cancel(); return }
        let target = windows[selectedIndex]
        overlay.dismiss(confirming: selectedIndex, reduceMotion: preferences.reduceMotion) { [weak self] in
            self?.activator.activate(target)
            self?.reset()
        }
    }

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
        overlay.dismiss(confirming: nil, reduceMotion: preferences.reduceMotion) { [weak self] in
            self?.reset()
        }
    }

    private func reset() {
        windows = []
        selectedIndex = 0
        confirmAfterLoading = false
    }
}
