import AppKit
import Carbon

// MARK: - Modifier Family

enum ModifierFamily: String, CaseIterable, Codable, Identifiable, Hashable {
    case control
    case option
    case shift
    case command

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        }
    }

    var displayName: String {
        switch self {
        case .control: return "Control"
        case .option: return "Option"
        case .shift: return "Shift"
        case .command: return "Command"
        }
    }

    var sortOrder: Int {
        switch self {
        case .control: return 0
        case .option: return 1
        case .shift: return 2
        case .command: return 3
        }
    }

    var cgFlag: CGEventFlags {
        switch self {
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .shift: return .maskShift
        case .command: return .maskCommand
        }
    }

    var leftKeyCode: UInt16 {
        switch self {
        case .control: return 59
        case .option: return 58
        case .shift: return 56
        case .command: return 55
        }
    }

    var rightKeyCode: UInt16 {
        switch self {
        case .control: return 62
        case .option: return 61
        case .shift: return 60
        case .command: return 54
        }
    }

    var leftDeviceMask: UInt64 {
        switch self {
        case .control: return 0x00000001
        case .option: return 0x00000020
        case .shift: return 0x00000002
        case .command: return 0x00000008
        }
    }

    var rightDeviceMask: UInt64 {
        switch self {
        case .control: return 0x00002000
        case .option: return 0x00000040
        case .shift: return 0x00000004
        case .command: return 0x00000010
        }
    }

    static func family(for keyCode: UInt16) -> (ModifierFamily, Bool)? {
        switch keyCode {
        case 59: return (.control, false)
        case 62: return (.control, true)
        case 58: return (.option, false)
        case 61: return (.option, true)
        case 56: return (.shift, false)
        case 60: return (.shift, true)
        case 55: return (.command, false)
        case 54: return (.command, true)
        default: return nil
        }
    }
}

extension Collection where Element == ModifierFamily {
    var sortedFamilies: [ModifierFamily] {
        Array(Set(self)).sorted { $0.sortOrder < $1.sortOrder }
    }

    var symbolString: String {
        sortedFamilies.map(\.symbol).joined(separator: " + ")
    }
}

// MARK: - Key Code <-> Character Mapping (ANSI + Numpad + Unicode fallback)

enum KeyCodeMap {
    static let defaultSequence = "1234567890QWERTYUIOP"

    private static let codeToChar: [UInt16: String] = [
        // Top row numbers
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5",
        22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
        // Numpad numbers (great for numeric sequence mode!)
        83: "1", 84: "2", 85: "3", 86: "4", 87: "5",
        88: "6", 89: "7", 91: "8", 92: "9", 82: "0",
        // Letters
        12: "Q", 13: "W", 14: "E", 15: "R", 17: "T",
        16: "Y", 32: "U", 34: "I", 31: "O", 35: "P",
        0: "A", 1: "S", 2: "D", 3: "F", 5: "G",
        4: "H", 38: "J", 40: "K", 37: "L",
        6: "Z", 7: "X", 8: "C", 9: "V", 11: "B",
        45: "N", 46: "M",
        27: "-", 24: "=", 33: "[", 30: "]", 42: "\\",
        41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 50: "`"
    ]

    static let escapeKeyCode: UInt16 = 53
    static let returnKeyCode: UInt16 = 36
    static let numpadEnterKeyCode: UInt16 = 76
    static let spaceKeyCode: UInt16 = 49
    static let deleteKeyCode: UInt16 = 51
    static let leftArrowKeyCode: UInt16 = 123
    static let rightArrowKeyCode: UInt16 = 124
    static let downArrowKeyCode: UInt16 = 125
    static let upArrowKeyCode: UInt16 = 126
    static let tabKeyCode: UInt16 = 48

    static func character(for keyCode: UInt16, event: CGEvent? = nil) -> String? {
        if let mapped = codeToChar[keyCode] {
            return mapped
        }
        if let event = event {
            var length: Int = 0
            var chars = [UniChar](repeating: 0, count: 4)
            event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &chars)
            if length > 0 {
                let s = String(utf16CodeUnits: chars, count: length).uppercased()
                if s.count == 1, s.rangeOfCharacter(from: .alphanumerics) != nil {
                    return s
                }
            }
        }
        return nil
    }

    static func displayName(for keyCode: UInt16) -> String {
        switch keyCode {
        case spaceKeyCode: return "Space"
        case tabKeyCode: return "Tab"
        case returnKeyCode, numpadEnterKeyCode: return "Return"
        case escapeKeyCode: return "Esc"
        default:
            return codeToChar[keyCode] ?? "Key(\(keyCode))"
        }
    }

    static func sanitizeSequence(_ input: String) -> String {
        var seen = Set<Character>()
        var result = ""
        for ch in input.uppercased() {
            guard !ch.isWhitespace, !seen.contains(ch) else { continue }
            seen.insert(ch)
            result.append(ch)
        }
        return result.isEmpty ? defaultSequence : result
    }
}
