import Foundation

/// Binary input packets the hub relays from a controller to the device it controls (docs/protocol.md).
/// Big-endian, fixed length. The phone turns them into reports of a virtual USB mouse and keyboard.
public enum InputPacket {
    public static func mouseMove(dx: Int, dy: Int) -> Data {
        packet(0x01) { $0.int16(dx); $0.int16(dy) }
    }

    /// Movement as running totals since control began, for the UDP path: a lost datagram heals with
    /// the next one, and the phone drops any with a sequence number it has already passed.
    public static func mouseTotal(seq: UInt32, x: Int32, y: Int32) -> Data {
        var data = Data([0x11])
        for value in [seq, UInt32(bitPattern: x), UInt32(bitPattern: y)] {
            withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    /// `button`: 1 left, 2 right, 3 middle.
    public static func mouseButton(_ button: UInt8, down: Bool) -> Data {
        packet(0x02) { $0.append(button); $0.append(down ? 1 : 0) }
    }

    /// Positive `vertical` scrolls up, positive `horizontal` scrolls right, in wheel steps.
    public static func scroll(horizontal: Int, vertical: Int) -> Data {
        packet(0x03) { $0.int16(horizontal); $0.int16(vertical) }
    }

    /// `usage` is a USB HID keyboard usage (0 for a change of modifiers only); `modifiers` is the HID modifier byte.
    public static func key(usage: UInt16, modifiers: UInt8, down: Bool) -> Data {
        packet(0x04) { $0.int16(Int(usage)); $0.append(modifiers); $0.append(down ? 1 : 0) }
    }

    private static func packet(_ type: UInt8, _ body: (inout Data) -> Void) -> Data {
        var data = Data([type])
        body(&data)
        return data
    }
}

private extension Data {
    mutating func int16(_ value: Int) {
        let clamped = UInt16(bitPattern: Int16(clamping: value))
        append(UInt8(clamped >> 8))
        append(UInt8(clamped & 0xFF))
    }
}

/// Mac keyboard to phone keyboard. Command becomes Ctrl so Mac shortcuts (⌘C, ⌘V, ⌘A, ⌘Z) do the
/// same thing on Android; Control becomes Meta for Android's system shortcuts.
public enum KeyMap {
    /// HID modifier bits: left Ctrl 0x01, left Shift 0x02, left Alt 0x04, left Meta 0x08.
    public static func modifiers(command: Bool, shift: Bool, option: Bool, control: Bool) -> UInt8 {
        (command ? 0x01 : 0) | (shift ? 0x02 : 0) | (option ? 0x04 : 0) | (control ? 0x08 : 0)
    }

    public static let leftShift: UInt8 = 0x02
    public static let space: UInt16 = 0x2C


    public static let capsLock: UInt16 = 0x39

    /// The device-specific bit a modifier key sets in an event's flags while it is down
    /// (left and right keys differ here), or nil for keys that are not modifiers.
    public static func deviceMask(forKeyCode code: UInt16) -> UInt64? { deviceMasks[code] }

    private static let deviceMasks: [UInt16: UInt64] = [
        0x3B: 0x01, 0x38: 0x02, 0x3C: 0x04, 0x37: 0x08, 0x36: 0x10, 0x3A: 0x20, 0x3D: 0x40, 0x3E: 0x2000,
    ]

    /// How the settings window names a key the user picked.
    public static func name(forKeyCode code: UInt16) -> String {
        if let name = names[code] { return name }
        if let index = functionKeys.firstIndex(of: code) { return "F\(index + 1)" }
        return "키 코드 \(code)"
    }

    private static let names: [UInt16: String] = [
        0x39: "Caps Lock", 0x68: "한/영", 0x31: "Space",
        0x37: "왼쪽 Command", 0x36: "오른쪽 Command", 0x3A: "왼쪽 Option", 0x3D: "오른쪽 Option",
        0x3B: "왼쪽 Control", 0x3E: "오른쪽 Control", 0x38: "왼쪽 Shift", 0x3C: "오른쪽 Shift",
    ]

    public static func isFunctionKey(_ code: UInt16) -> Bool { functionKeys.contains(code) }

    private static let functionKeys: [UInt16] = [
        0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A,
    ]

    /// Mac virtual key code to USB HID usage. Modifier keys are left out: they travel in the modifier byte.
    public static func usage(forKeyCode code: UInt16) -> UInt16? { table[code] }

    private static let table: [UInt16: UInt16] = [
        0x00: 0x04, 0x0B: 0x05, 0x08: 0x06, 0x02: 0x07, 0x0E: 0x08, 0x03: 0x09, 0x05: 0x0A, 0x04: 0x0B,
        0x22: 0x0C, 0x26: 0x0D, 0x28: 0x0E, 0x25: 0x0F, 0x2E: 0x10, 0x2D: 0x11, 0x1F: 0x12, 0x23: 0x13,
        0x0C: 0x14, 0x0F: 0x15, 0x01: 0x16, 0x11: 0x17, 0x20: 0x18, 0x09: 0x19, 0x0D: 0x1A, 0x07: 0x1B,
        0x10: 0x1C, 0x06: 0x1D,
        0x12: 0x1E, 0x13: 0x1F, 0x14: 0x20, 0x15: 0x21, 0x17: 0x22, 0x16: 0x23, 0x1A: 0x24, 0x1C: 0x25,
        0x19: 0x26, 0x1D: 0x27,
        0x24: 0x28, 0x35: 0x29, 0x33: 0x2A, 0x30: 0x2B, 0x31: 0x2C, 0x1B: 0x2D, 0x18: 0x2E, 0x21: 0x2F,
        0x1E: 0x30, 0x2A: 0x31, 0x29: 0x33, 0x27: 0x34, 0x32: 0x35, 0x2B: 0x36, 0x2F: 0x37, 0x2C: 0x38,
        0x0A: 0x64,
        0x7A: 0x3A, 0x78: 0x3B, 0x63: 0x3C, 0x76: 0x3D, 0x60: 0x3E, 0x61: 0x3F, 0x62: 0x40, 0x64: 0x41,
        0x65: 0x42, 0x6D: 0x43, 0x67: 0x44, 0x6F: 0x45,
        0x69: 0x68, 0x6B: 0x69, 0x71: 0x6A, 0x6A: 0x6B, 0x40: 0x6C, 0x4F: 0x6D, 0x50: 0x6E, 0x5A: 0x6F,
        0x72: 0x49, 0x73: 0x4A, 0x74: 0x4B, 0x75: 0x4C, 0x77: 0x4D, 0x79: 0x4E,
        0x7C: 0x4F, 0x7B: 0x50, 0x7D: 0x51, 0x7E: 0x52,
        0x47: 0x53, 0x4B: 0x54, 0x43: 0x55, 0x4E: 0x56, 0x45: 0x57, 0x4C: 0x58,
        0x53: 0x59, 0x54: 0x5A, 0x55: 0x5B, 0x56: 0x5C, 0x57: 0x5D, 0x58: 0x5E, 0x59: 0x5F, 0x5B: 0x60,
        0x5C: 0x61, 0x52: 0x62, 0x41: 0x63, 0x51: 0x67,
        0x4A: 0x7F, 0x48: 0x80, 0x49: 0x81,
    ]
}

/// A key with modifiers that starts and ends phone control, e.g. ⌃⌥⌘L.
public struct Shortcut: Codable, Equatable, Sendable {
    public var keyCode: UInt16
    /// The key as the keyboard labels it, e.g. "L" or "F19".
    public var key: String
    public var command = false
    public var option = false
    public var control = false
    public var shift = false

    public init(keyCode: UInt16, key: String, command: Bool = false, option: Bool = false, control: Bool = false, shift: Bool = false) {
        self.keyCode = keyCode
        self.key = key
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
    }

    public static let standard = Shortcut(keyCode: 0x25, key: "L", command: true, option: true, control: true)

    public var display: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + key
    }

    /// A shortcut must not swallow ordinary typing: it needs a modifier other than Shift, or a function key.
    public var isUsable: Bool { command || option || control || KeyMap.isFunctionKey(keyCode) }
}
