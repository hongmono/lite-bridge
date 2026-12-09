import AppKit
import ApplicationServices
import Carbon.HIToolbox
import LiteBridgeCore

/// Takes over this Mac's keyboard and mouse while a phone is being controlled. An event tap swallows
/// every input event and turns it into an input packet; the Mac's cursor stays frozen and hidden.
/// Needs the Accessibility permission. The toggle shortcut, both mouse buttons at once, or a stalled tap hand control back.
@MainActor
final class InputCapture {
    var onPacket: (Data) -> Void = { _ in }
    /// The capture ended on its own: the escape chord, or macOS disabling a slow tap.
    var onEnd: () -> Void = {}
    /// The key that switches the phone between Korean and English (a Mac virtual key code).
    var languageKey = KeyMap.capsLock
    var toggleShortcut = Shortcut.standard
    var phoneShortcuts: [PhoneAction: Shortcut] = [:]
    /// A phone shortcut was pressed; its key never reaches the phone.
    var onAction: (PhoneAction) -> Void = { _ in }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var scroll = (x: 0.0, y: 0.0)
    private var held: Set<Int64> = []
    /// Keys whose press became a phone action; only their release is swallowed too.
    private var actionKeys: Set<UInt16> = []
    /// Mouse movement is summed and sent at most every 8 ms: a 1000 Hz mouse would otherwise send
    /// a thousand messages a second, which a mobile network delivers in bursts.
    private var pendingMove = (dx: 0, dy: 0)
    private var lastMoveSent: UInt64 = 0
    private var flushScheduled = false
    private static let moveInterval: UInt64 = 8_000_000

    /// When set, movement goes as running totals, over UDP once the hub answered the hello.
    var udpMoves: UdpMoves? {
        didSet { total = (0, 0, 0); totalOnlyOverUDP = false }
    }
    private var total: (seq: UInt32, x: Int32, y: Int32) = (0, 0, 0)
    /// The latest total went only over UDP, so the WebSocket must carry it before a click or key.
    private var totalOnlyOverUDP = false

    static var trusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    var isActive: Bool { tap != nil }

    /// Returns false when macOS refused the tap (no Accessibility permission).
    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [
            .keyDown, .keyUp, .flagsChanged, .mouseMoved,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: inputTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        scroll = (0, 0)
        held = []
        actionKeys = []
        pendingMove = (0, 0)
        CGAssociateMouseAndMouseCursorPosition(0)
        NSApp.activate()
        CGDisplayHideCursor(CGMainDisplayID())
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        CGAssociateMouseAndMouseCursorPosition(1)
        CGDisplayShowCursor(CGMainDisplayID())
    }

    private func move(dx: Int, dy: Int) {
        pendingMove.dx += dx
        pendingMove.dy += dy
        let now = DispatchTime.now().uptimeNanoseconds
        if now &- lastMoveSent >= Self.moveInterval { return flushMove() }
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: DispatchTime(uptimeNanoseconds: lastMoveSent + Self.moveInterval)) { [weak self] in
            MainActor.assumeIsolated {
                self?.flushScheduled = false
                self?.flushMove()
            }
        }
    }

    private func flushMove() {
        guard pendingMove != (0, 0), tap != nil else { return }
        let move = pendingMove
        pendingMove = (0, 0)
        lastMoveSent = DispatchTime.now().uptimeNanoseconds
        guard let udpMoves else { return onPacket(InputPacket.mouseMove(dx: move.dx, dy: move.dy)) }
        total = (total.seq &+ 1, total.x &+ Int32(clamping: move.dx), total.y &+ Int32(clamping: move.dy))
        let packet = InputPacket.mouseTotal(seq: total.seq, x: total.x, y: total.y)
        if udpMoves.ready {
            udpMoves.send(packet)
            totalOnlyOverUDP = true
        } else {
            onPacket(packet)
        }
    }

    /// Clicks and keys go over the WebSocket; sending the latest total there first keeps them in order
    /// behind the movement. The phone ignores whichever copy of the total arrives second.
    private func syncTotal() {
        guard totalOnlyOverUDP else { return }
        totalOnlyOverUDP = false
        onPacket(InputPacket.mouseTotal(seq: total.seq, x: total.x, y: total.y))
    }

    /// Returns true to swallow the event.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // Anything else goes out after the movement before it, so a click lands where the pointer is.
        if type != .mouseMoved, type != .leftMouseDragged, type != .rightMouseDragged, type != .otherMouseDragged {
            flushMove()
            syncTotal()
        }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            onEnd()
            return false
        case .keyDown, .keyUp:
            key(event, down: type == .keyDown)
        case .flagsChanged:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if code == languageKey {
                // Caps Lock reports only presses; other modifiers report presses and releases.
                let pressed = KeyMap.deviceMask(forKeyCode: code).map { event.flags.rawValue & $0 != 0 } ?? true
                if pressed { switchLanguage(event.flags) }
            } else {
                onPacket(InputPacket.key(usage: 0, modifiers: modifiers(event.flags, withMeta: false), down: false))
            }
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let dx = Int(event.getIntegerValueField(.mouseEventDeltaX))
            let dy = Int(event.getIntegerValueField(.mouseEventDeltaY))
            if dx != 0 || dy != 0 { move(dx: dx, dy: dy) }
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp:
            let button: Int64 = type == .leftMouseDown || type == .leftMouseUp ? 1 : 2
            let down = type == .leftMouseDown || type == .rightMouseDown
            if down { held.insert(button) } else { held.remove(button) }
            // Left and right together hand control back, as in KDE Connect.
            if held == [1, 2] { onEnd(); return true }
            onPacket(InputPacket.mouseButton(UInt8(button), down: down))
        case .otherMouseDown, .otherMouseUp:
            if event.getIntegerValueField(.mouseEventButtonNumber) == 2 {
                onPacket(InputPacket.mouseButton(3, down: type == .otherMouseDown))
            }
        case .scrollWheel:
            wheel(event)
        default:
            return false
        }
        return true
    }

    private func key(_ event: CGEvent, down: Bool) {
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let pressed = { (shortcut: Shortcut) in
            shortcut.matches(
                keyCode: code, command: flags.contains(.maskCommand), option: flags.contains(.maskAlternate),
                control: flags.contains(.maskControl), shift: flags.contains(.maskShift)
            )
        }
        if down, pressed(toggleShortcut) { return onEnd() }
        let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if !down, actionKeys.remove(code) != nil { return }
        if down, let action = phoneShortcuts.first(where: { pressed($0.value) })?.key {
            actionKeys.insert(code)
            if !repeated || action.repeats { onAction(action) }
            return
        }
        // The phone repeats a held key itself.
        if repeated { return }
        let controlSpace = code == UInt16(kVK_Space) && flags.contains(.maskControl)
            && !flags.contains(.maskCommand) && !flags.contains(.maskAlternate)
        if code == languageKey || code == UInt16(kVK_JIS_Kana) || controlSpace {
            if down { switchLanguage(flags) }
            return
        }
        guard let usage = KeyMap.usage(forKeyCode: code) else { return }
        onPacket(InputPacket.key(usage: usage, modifiers: modifiers(flags, withMeta: true), down: down))
    }

    /// Caps Lock, 한/영 and Control+Space all switch the phone keyboard's language, which Samsung Keyboard binds to Shift+Space.
    private func switchLanguage(_ flags: CGEventFlags) {
        onPacket(InputPacket.key(usage: KeyMap.space, modifiers: KeyMap.leftShift, down: true))
        onPacket(InputPacket.key(usage: KeyMap.space, modifiers: KeyMap.leftShift, down: false))
        onPacket(InputPacket.key(usage: 0, modifiers: modifiers(flags, withMeta: false), down: false))
    }

    /// Control (the phone's Meta) goes along only with a key: Android opens its app drawer when Meta
    /// is pressed and released on its own, as Control alone or Control+Space would otherwise do.
    private func modifiers(_ flags: CGEventFlags, withMeta: Bool) -> UInt8 {
        KeyMap.modifiers(
            command: flags.contains(.maskCommand), shift: flags.contains(.maskShift),
            option: flags.contains(.maskAlternate), control: withMeta && flags.contains(.maskControl)
        )
    }

    /// Accumulates trackpad fractions so slow scrolls still add up to whole wheel steps.
    private func wheel(_ event: CGEvent) {
        scroll.y += event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        scroll.x -= event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        let steps = (x: Int(scroll.x), y: Int(scroll.y))
        guard steps.x != 0 || steps.y != 0 else { return }
        scroll.x -= Double(steps.x)
        scroll.y -= Double(steps.y)
        onPacket(InputPacket.scroll(horizontal: steps.x, vertical: steps.y))
    }
}

private func inputTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let capture = Unmanaged<InputCapture>.fromOpaque(userInfo).takeUnretainedValue()
    // The tap's run loop source is on the main run loop, so this runs on the main thread.
    nonisolated(unsafe) let tapped = event
    let swallow = MainActor.assumeIsolated { capture.handle(type, tapped) }
    return swallow ? nil : Unmanaged.passUnretained(event)
}

/// The toggle shortcut from anywhere, without the Accessibility permission. While the tap runs it sees the shortcut first.
@MainActor
final class ControlHotKey {
    private static var action: () -> Void = {}
    private var ref: EventHotKeyRef?

    init(_ action: @escaping () -> Void) {
        Self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { ControlHotKey.action() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func register(_ shortcut: Shortcut) {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        let modifiers = (shortcut.command ? cmdKey : 0) | (shortcut.option ? optionKey : 0)
            | (shortcut.control ? controlKey : 0) | (shortcut.shift ? shiftKey : 0)
        let id = EventHotKeyID(signature: OSType(0x4C42_524B), id: 1) // "LBRK"
        RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref)
    }
}
