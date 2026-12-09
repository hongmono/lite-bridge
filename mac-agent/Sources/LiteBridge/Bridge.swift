import AppKit
import LiteBridgeCore
import Observation
import ServiceManagement
import UserNotifications

/// The app's state and the actions the menu and the settings window call.
@MainActor
@Observable
final class Bridge {
    private(set) var link: HubLink?
    private(set) var state: HubClient.State = .notConfigured
    /// Every device on the hub, this Mac included, from the latest HELLO.
    private(set) var devices: [DeviceInfo] = []
    private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined
    private(set) var loginItemStatus: SMAppService.Status = SMAppService.mainApp.status
    var features = Settings.features {
        didSet {
            Settings.features = features
            clipboard.features = features
        }
    }
    var paused = false {
        didSet { clipboard.paused = paused }
    }

    @ObservationIgnored var onStateChange: (HubClient.State) -> Void = { _ in }
    @ObservationIgnored private let hub = HubClient()
    @ObservationIgnored private var clipboard: ClipboardSync!

    init() {
        clipboard = ClipboardSync(hub: hub) { [weak self] title, body in self?.notify(title, body) }
        clipboard.features = features
        hub.onState = { [weak self] state in
            guard let self else { return }
            self.state = state
            // Online dots go stale the moment the socket drops; the next HELLO brings a fresh list.
            if case .connected = state {} else { devices = [] }
            onStateChange(state)
        }
        hub.onFrame = { [weak self] in self?.handle($0) }
    }

    func start() {
        link = Settings.link
        hub.configure(link)
        clipboard.start()
        registerLoginItemOnFirstLaunch()
        requestNotifications()
    }

    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            Task { @MainActor in self.refreshPermissions() }
        }
    }

    var thisDevice: DeviceInfo? { devices.first { $0.id == link?.deviceID } }
    var otherDevices: [DeviceInfo] { devices.filter { $0.id != link?.deviceID } }

    func enroll(address text: String, name: String) async throws {
        guard let address = HubAddress(text) else { throw EnrollInputError.address }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = try await LiteBridge.enroll(at: address, label: label.isEmpty ? Self.defaultName : label)
        Settings.link = link
        self.link = link
        hub.configure(link)
    }

    /// Leaves the hub: removes this device there when connected, then forgets the token here.
    func forgetHub() {
        guard let id = link?.deviceID else { return }
        Settings.link = nil
        link = nil
        hub.send(encodeRemove(deviceID: id)) { [hub] in hub.configure(nil) }
    }

    func rename(to label: String) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label != thisDevice?.label else { return }
        hub.send(encodeRename(label: label))
    }

    func remove(_ device: DeviceInfo) {
        hub.send(encodeRemove(deviceID: device.id))
    }

    func reconnect() {
        hub.reconnectNow()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("LiteBridge: login item %@ failed: %@", on ? "register" : "unregister", error.localizedDescription)
        }
        loginItemStatus = SMAppService.mainApp.status
    }

    func refreshPermissions() {
        loginItemStatus = SMAppService.mainApp.status
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            NSLog("LiteBridge: notification authorization %d", status.rawValue)
            Task { @MainActor in self.notificationStatus = status }
        }
    }

    static var defaultName: String { Host.current().localizedName ?? "Mac" }

    /// Launch at login is on by default; after the first launch the user's choice stands.
    private func registerLoginItemOnFirstLaunch() {
        let key = "loginItemConfigured"
        guard !UserDefaults.standard.bool(forKey: key), Bundle.main.bundleIdentifier?.hasSuffix(".dev") == false else { return }
        UserDefaults.standard.set(true, forKey: key)
        if SMAppService.mainApp.status != .enabled { setLaunchAtLogin(true) }
    }

    private func handle(_ frame: InboundFrame) {
        switch frame {
        case .hello(_, _, _, let devices):
            self.devices = devices
        case .deviceJoined(let device):
            notify("새 기기가 허브에 연결됨", "\(device.label)이(가) 허브에 등록되었습니다. 모르는 기기면 설정에서 삭제하세요.")
        case .clipText(let clip):
            clipboard.apply(clip, senderLabel: label(of: clip.from))
        case .otp(let otp):
            clipboard.apply(otp, senderLabel: label(of: otp.from))
        case .fileOffer(let offer):
            clipboard.apply(offer, senderLabel: label(of: offer.from))
        }
    }

    private func label(of deviceID: String?) -> String {
        devices.first { $0.id == deviceID }?.label ?? deviceID ?? "다른 기기"
    }

    private func notify(_ title: String, _ body: String) {
        FileHandle.standardError.write(Data("\(title): \(body)\n".utf8))
        guard features.notifications else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { error in
            if let error { NSLog("LiteBridge: notification failed: %@", error.localizedDescription) }
        }
    }
}

enum EnrollInputError: LocalizedError {
    case address
    var errorDescription: String? { "허브 주소를 해석하지 못했습니다. 예: 100.101.102.103 또는 hub.tailnet.ts.net" }
}
