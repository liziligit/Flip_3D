import AppKit
import ApplicationServices
import CoreGraphics

enum CycleDirection {
    case forward
    case backward
}

enum ShortcutAction {
    case cycle(CycleDirection)
    case move(CycleDirection)
    case confirm
    case cancel
}

protocol ShortcutMonitoring: AnyObject {
    func start()
    func stop()
    func restart()
}

final class GlobalShortcutMonitor: ShortcutMonitoring {
    private let preferences: Preferences
    private let handler: (ShortcutAction) -> Void
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var shortcutInProgress = false

    init(preferences: Preferences, handler: @escaping (ShortcutAction) -> Void) {
        self.preferences = preferences
        self.handler = handler
    }

    func start() {
        guard eventTap == nil else { return }
        guard AXIsProcessTrusted() else { return }
        let mask = (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<GlobalShortcutMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            return monitor.process(type: type, event: event)
                ? nil
                : Unmanaged.passUnretained(event)
        }
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: pointer
        )
        guard let eventTap else { return }
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    func stop() {
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        if let eventTap { CFMachPortInvalidate(eventTap) }
        runLoopSource = nil
        eventTap = nil
        shortcutInProgress = false
    }

    func restart() {
        stop()
        start()
    }

    private func process(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return false
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let configured = preferences.shortcut
        let modifierMask: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        let requiredFlags = configured.eventFlags.intersection(modifierMask)
        let currentFlags = event.flags.intersection(modifierMask)

        if type == .flagsChanged, shortcutInProgress,
           !currentFlags.contains(requiredFlags) {
            shortcutInProgress = false
            handler(.confirm)
            return true
        }

        guard type == .keyDown || type == .keyUp else { return false }

        if shortcutInProgress {
            if keyCode == 53, type == .keyDown {
                shortcutInProgress = false
                handler(.cancel)
                return true
            }
            if [123, 126].contains(keyCode), type == .keyDown {
                handler(.move(.backward))
                return true
            }
            if [124, 125].contains(keyCode), type == .keyDown {
                handler(.move(.forward))
                return true
            }
        }

        guard keyCode == configured.keyCode else { return false }
        if type == .keyUp { return shortcutInProgress }
        guard currentFlags.contains(requiredFlags) else { return false }

        shortcutInProgress = true
        let reverse = currentFlags.contains(.maskShift) && !requiredFlags.contains(.maskShift)
        let direction: CycleDirection = reverse ? .backward : .forward
        handler(.cycle(direction))
        return true
    }
}
