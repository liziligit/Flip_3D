import AppKit
import Combine
import ServiceManagement

struct ShortcutConfiguration: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt64

    static let `default` = ShortcutConfiguration(
        keyCode: 48,
        modifiers: CGEventFlags.maskAlternate.rawValue
    )

    var eventFlags: CGEventFlags { CGEventFlags(rawValue: modifiers) }

    var displayName: String {
        var parts: [String] = []
        let flags = eventFlags
        if flags.contains(.maskControl) { parts.append("Control") }
        if flags.contains(.maskAlternate) { parts.append("Option") }
        if flags.contains(.maskShift) { parts.append("Shift") }
        if flags.contains(.maskCommand) { parts.append("Command") }
        parts.append(KeyCodeNames.name(for: keyCode))
        return parts.joined(separator: " + ")
    }
}

enum KeyCodeNames {
    static func name(for keyCode: UInt16) -> String {
        let names: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
            8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
            23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            31: "O", 32: "U", 34: "I", 35: "P", 36: "Return", 37: "L",
            38: "J", 40: "K", 45: "N", 46: "M", 48: "Tab", 49: "Space",
            51: "Delete", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        return names[keyCode] ?? "键 \(keyCode)"
    }
}

final class Preferences: ObservableObject {
    static let shared = Preferences()

    private enum Keys {
        static let enabled = "enabled"
        static let reduceMotion = "reduceMotion"
        static let shortcut = "shortcut"
    }

    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }
    @Published var reduceMotion: Bool {
        didSet { defaults.set(reduceMotion, forKey: Keys.reduceMotion) }
    }
    @Published var shortcut: ShortcutConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(shortcut) { defaults.set(data, forKey: Keys.shortcut) }
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                objectWillChange.send()
            } catch {
                NSSound.beep()
            }
        }
    }

    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: [Keys.enabled: true, Keys.reduceMotion: false])
        isEnabled = defaults.bool(forKey: Keys.enabled)
        reduceMotion = defaults.bool(forKey: Keys.reduceMotion)
        if let data = defaults.data(forKey: Keys.shortcut),
           let value = try? JSONDecoder().decode(ShortcutConfiguration.self, from: data) {
            shortcut = value
        } else {
            shortcut = .default
        }
    }

    func restoreDefaultShortcut() {
        shortcut = .default
    }
}
