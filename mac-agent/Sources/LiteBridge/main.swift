import AppKit
import LiteBridgeCore
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "클립보드 공유 일시정지", action: #selector(togglePause), keyEquivalent: "")
    private let bridge = Bridge()
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        buildMenu()
        bridge.onStateChange = { [weak self] in self?.render($0) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [bridge] _ in
            MainActor.assumeIsolated { bridge.reconnect() }
        }
        render(bridge.state)
        bridge.start()
        if bridge.link == nil { openSettings() }
    }

    /// Opening the app again (Finder, Launchpad, Spotlight) shows settings, since it has no window otherwise.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    /// A menu-bar app counts as frontmost, and macOS hides banners from the frontmost app unless asked.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    private func buildMenu() {
        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        pauseItem.target = self
        menu.addItem(pauseItem)
        let settings = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let reconnect = NSMenuItem(title: "다시 연결", action: #selector(reconnect), keyEquivalent: "r")
        reconnect.target = self
        menu.addItem(reconnect)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "LiteBridge 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func render(_ state: HubClient.State) {
        let (symbol, text): (String, String) = switch state {
        case .notConfigured: ("link.badge.plus", "허브 연결이 필요합니다")
        case .connecting: ("link", "허브에 연결 중…")
        case .connected(let peers) where peers.isEmpty: ("link", "허브 연결됨 · 다른 기기 대기 중")
        case .connected(let peers): ("link.circle.fill", "연결됨: " + peers.map(\.label).joined(separator: ", "))
        case .waiting(let reason): ("exclamationmark.triangle", "재연결 대기: \(reason)")
        case .stopped(let stop): ("xmark.octagon", stop.message)
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LiteBridge")
        statusLine.title = text
    }

    @objc private func togglePause() {
        bridge.paused.toggle()
        pauseItem.state = bridge.paused ? .on : .off
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(bridge: bridge)))
            window.title = "LiteBridge 설정"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
        if let path = ProcessInfo.processInfo.environment["LITEBRIDGE_SNAPSHOT"] { snapshotSettings(to: path) }
    }

    /// Writes the settings window as a PNG, for checking the layout without screen-recording permission.
    private func snapshotSettings(to path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let view = self?.settingsWindow?.contentView?.superview,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    @objc private func reconnect() {
        bridge.reconnect()
    }
}

// `LiteBridge --enroll <hub address> [name]` registers this Mac from a script, the same way the settings window does.
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--enroll" {
    let arguments = CommandLine.arguments
    Task { @MainActor in
        do {
            guard let address = HubAddress(arguments[2]) else { throw EnrollInputError.address }
            let link = try await enroll(at: address, label: arguments.count > 3 ? arguments[3] : Bridge.defaultName)
            Settings.link = link
            print("enrolled as \(link.deviceID), certificate \(link.fingerprint)")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    RunLoop.main.run()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
