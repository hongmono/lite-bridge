import AppKit
import LiteBridgeCore
import ServiceManagement
import SwiftUI

/// What the settings window is editing. SwiftUI's @State is a macro the command-line tools
/// cannot expand, so the window keeps its fields in this object instead.
@MainActor
@Observable
final class SettingsForm {
    var address = Settings.lastAddress ?? ""
    var enrollName = Bridge.defaultName
    var error: String?
    var busy = false
    var name = ""
    var confirmForget = false
    var removing: DeviceInfo?
    /// Which key setting is waiting for a key press, if any.
    var recording: KeySetting?
    /// LITEBRIDGE_PAGE picks the first page, for snapshots of one page.
    var page: SettingsPage? =
        SettingsPage(rawValue: ProcessInfo.processInfo.environment["LITEBRIDGE_PAGE"] ?? "") ?? .hub
    @ObservationIgnored private var keyMonitor: Any?

    enum KeySetting: Equatable { case languageKey, shortcut, action(PhoneAction) }

    /// Takes the next key pressed in the settings window, modifier keys included. Esc cancels.
    func recordLanguageKey(_ done: @escaping (UInt16) -> Void) {
        record(.languageKey, [.keyDown, .flagsChanged]) { event in
            if event.type == .flagsChanged {
                // Only a press: its own bit is set in the flags (Caps Lock reports presses only).
                let mask = KeyMap.deviceMask(forKeyCode: event.keyCode)
                guard event.keyCode == KeyMap.capsLock || mask.map({ UInt64(event.modifierFlags.rawValue) & $0 != 0 }) == true else { return false }
            }
            done(event.keyCode)
            return true
        }
    }

    /// Takes the next key combination that can serve as a shortcut; plain typing keys are ignored,
    /// and so is any combination `accept` turns down.
    func recordShortcut(_ setting: KeySetting, accept: @escaping (Shortcut) -> Bool) {
        record(setting, [.keyDown]) { event in
            let flags = event.modifierFlags
            let key = KeyMap.keyLabel(forKeyCode: event.keyCode) ?? (event.charactersIgnoringModifiers ?? "").uppercased()
            let shortcut = Shortcut(
                keyCode: event.keyCode, key: key.isEmpty ? KeyMap.name(forKeyCode: event.keyCode) : key,
                command: flags.contains(.command), option: flags.contains(.option),
                control: flags.contains(.control), shift: flags.contains(.shift)
            )
            return shortcut.isUsable && accept(shortcut)
        }
    }

    /// `take` returns true once it accepted the event; Esc alone cancels.
    private func record(_ setting: KeySetting, _ types: NSEvent.EventTypeMask, take: @escaping (NSEvent) -> Bool) {
        stopRecording()
        recording = setting
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: types) { [weak self] event in
            guard let self else { return event }
            let escape = event.type == .keyDown && event.keyCode == 0x35
                && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            if escape || take(event) { stopRecording() }
            return nil
        }
    }

    func stopRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        recording = nil
    }
}

/// One page per sidebar entry, laid out like System Settings.
enum SettingsPage: String, CaseIterable, Identifiable {
    case hub, devices, sharing, control, shortcuts, permissions, update

    var id: Self { self }

    var title: String {
        switch self {
        case .hub: "허브"
        case .devices: "기기"
        case .sharing: "공유"
        case .control: "휴대폰 조작"
        case .shortcuts: "휴대폰 단축키"
        case .permissions: "권한과 시작"
        case .update: "업데이트"
        }
    }

    var symbol: String {
        switch self {
        case .hub: "server.rack"
        case .devices: "laptopcomputer.and.iphone"
        case .sharing: "doc.on.clipboard.fill"
        case .control: "cursorarrow.motionlines"
        case .shortcuts: "keyboard.fill"
        case .permissions: "lock.fill"
        case .update: "arrow.triangle.2.circlepath"
        }
    }

    var color: Color {
        switch self {
        case .hub: .blue
        case .devices: .teal
        case .sharing: .green
        case .control: .orange
        case .shortcuts: .purple
        case .permissions: .gray
        case .update: .gray
        }
    }

    /// Pages that only make sense once this Mac is on a hub.
    var needsLink: Bool { [.devices, .sharing, .control, .shortcuts].contains(self) }

    static let groups: [(String?, [SettingsPage])] = [
        (nil, [.hub, .devices]),
        ("기능", [.sharing, .control, .shortcuts]),
        ("앱", [.permissions, .update]),
    ]
}

struct SettingsView: View {
    @Bindable var bridge: Bridge
    let form = SettingsForm()

    private var page: SettingsPage {
        let page = form.page ?? .hub
        return page.needsLink && bridge.link == nil ? .hub : page
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Bindable(form).page) {
                ForEach(SettingsPage.groups, id: \.1) { title, pages in
                    Section {
                        ForEach(pages) { sidebarRow($0) }
                    } header: {
                        if let title { Text(title) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(210)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form { content }
                .formStyle(.grouped)
                .navigationTitle(page.title)
        }
        .frame(minWidth: 720, minHeight: 480)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            bridge.refreshPermissions()
        }
        .onAppear { bridge.refreshPermissions() }
    }

    private func sidebarRow(_ page: SettingsPage) -> some View {
        let enabled = !page.needsLink || bridge.link != nil
        return Label {
            Text(page.title)
        } icon: {
            Image(systemName: page.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(page.color.gradient, in: RoundedRectangle(cornerRadius: 6))
        }
        .opacity(enabled ? 1 : 0.4)
        .selectionDisabled(!enabled)
        .help(enabled ? "" : "먼저 허브에 연결하세요")
        .tag(page)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .hub:
            if let link = bridge.link {
                HubSection(bridge: bridge, link: link, form: form)
            } else {
                EnrollSection(bridge: bridge, form: form)
            }
        case .devices:
            DevicesSection(bridge: bridge, form: form)
        case .sharing:
            Section("공유") {
                Toggle(isOn: $bridge.features.text) {
                    Text("텍스트 클립보드")
                    Text("복사한 글을 다른 기기와 주고받습니다")
                }
                Toggle(isOn: $bridge.features.files) {
                    Text("이미지·파일")
                    Text("복사한 이미지와 파일을 주고받습니다")
                }
                Toggle(isOn: $bridge.features.otp) {
                    Text("휴대폰 인증번호")
                    Text("휴대폰에 온 인증번호를 복사하고 60초 뒤 지웁니다")
                }
                Toggle(isOn: $bridge.features.notifications) {
                    Text("받았을 때 알림")
                    Text("다른 기기에서 받으면 알림으로 알려 줍니다")
                }
            }
        case .control:
            ControlSection(bridge: bridge, form: form)
        case .shortcuts:
            PhoneShortcutsSection(bridge: bridge, form: form)
        case .permissions:
            PermissionsSection(bridge: bridge)
        case .update:
            UpdateSection(updater: bridge.updater)
        }
    }
}

private struct EnrollSection: View {
    let bridge: Bridge
    @Bindable var form: SettingsForm

    var body: some View {
        Section {
            TextField("허브 주소", text: $form.address, prompt: Text("100.x.y.z 또는 hub.tailnet.ts.net"))
            TextField("이 Mac의 이름", text: $form.enrollName)
            if let error = form.error {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                if form.busy { ProgressView().controlSize(.small) }
                Button("연결") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.busy || form.address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("허브 연결")
        } footer: {
            Text("허브를 실행 중인 기기의 Tailscale 주소를 입력하세요. 포트를 생략하면 18420입니다. 기기 토큰은 허브가 자동으로 발급합니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func connect() {
        form.busy = true
        form.error = nil
        Task {
            do {
                try await bridge.enroll(address: form.address, name: form.enrollName)
            } catch {
                form.error = error.localizedDescription
            }
            form.busy = false
        }
    }
}

private struct HubSection: View {
    let bridge: Bridge
    let link: HubLink
    @Bindable var form: SettingsForm

    var body: some View {
        Section("허브") {
            LabeledContent("주소", value: link.address.display)
            LabeledContent("상태") {
                HStack(spacing: 6) {
                    Circle().fill(status.color).frame(width: 8, height: 8)
                    Text(status.text).multilineTextAlignment(.trailing)
                }
            }
            if case .stopped(let stop) = bridge.state, stop == .removed || stop == .wrongCertificate {
                Button("다시 등록") { bridge.forgetHub() }
            }
            TextField("이 Mac의 이름", text: $form.name, prompt: Text("연결되면 바꿀 수 있습니다"))
                .disabled(bridge.thisDevice == nil)
                .onSubmit { bridge.rename(to: form.name) }
                .onAppear { form.name = bridge.thisDevice?.label ?? "" }
                .onChange(of: bridge.thisDevice?.label) { _, label in form.name = label ?? form.name }
            LabeledContent("인증서 지문") {
                Text(link.fingerprint.prefix(32).chunked(by: 4))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .help(link.fingerprint)
            }
            Button("허브 연결 해제…", role: .destructive) { form.confirmForget = true }
                .confirmationDialog("허브 연결을 해제할까요?", isPresented: $form.confirmForget) {
                    Button("연결 해제", role: .destructive) { bridge.forgetHub() }
                } message: {
                    Text("허브에서 이 Mac을 삭제하고 저장된 토큰을 지웁니다. 다시 쓰려면 주소를 입력해 새로 등록합니다.")
                }
        }
    }

    private var status: (text: String, color: Color) {
        switch bridge.state {
        case .notConfigured: ("설정 필요", .gray)
        case .connecting: ("연결 중…", .yellow)
        case .connected: ("연결됨", .green)
        case .waiting(let reason): ("재연결 대기: \(reason)", .orange)
        case .stopped(let stop): (stop.message, .red)
        }
    }
}

private struct DevicesSection: View {
    let bridge: Bridge
    @Bindable var form: SettingsForm

    var body: some View {
        Section("허브에 등록된 기기") {
            if bridge.otherDevices.isEmpty {
                Text(bridge.devices.isEmpty ? "허브에 연결되면 기기 목록이 보입니다." : "아직 다른 기기가 없습니다. 휴대폰 앱에서 같은 허브 주소로 연결하세요.")
                    .foregroundStyle(.secondary)
            }
            ForEach(bridge.otherDevices) { device in
                HStack {
                    Image(systemName: device.platform == "android" ? "smartphone" : device.platform == "windows" ? "pc" : "laptopcomputer")
                        .frame(width: 20)
                    Text(device.label)
                    Spacer()
                    Circle().fill(device.online ? Color.green : Color.gray.opacity(0.5)).frame(width: 8, height: 8)
                    Text(device.online ? "온라인" : "오프라인").foregroundStyle(.secondary)
                    Button {
                        form.removing = device
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("허브에서 삭제")
                }
            }
        }
        .confirmationDialog("\(form.removing?.label ?? "")을(를) 허브에서 삭제할까요?", isPresented: Binding(get: { form.removing != nil }, set: { if !$0 { form.removing = nil } })) {
            Button("삭제", role: .destructive) {
                if let removing = form.removing { bridge.remove(removing) }
            }
        } message: {
            Text("그 기기는 바로 연결이 끊기고, 다시 쓰려면 그 기기에서 새로 등록해야 합니다.")
        }
    }
}

private struct ControlSection: View {
    let bridge: Bridge
    let form: SettingsForm

    var body: some View {
        Section {
            Picker(selection: Binding(get: { bridge.preferredTargetID }, set: { bridge.preferredTargetID = $0 })) {
                Text("자동 (먼저 연결된 휴대폰)").tag(String?.none)
                ForEach(bridge.phones) { phone in
                    Text(phone.online ? phone.label : "\(phone.label) (오프라인)").tag(Optional(phone.id))
                }
                // Until the hub lists devices, the saved choice still needs a row to show.
                if let id = bridge.preferredTargetID, !bridge.phones.contains(where: { $0.id == id }) {
                    Text("저장된 휴대폰").tag(Optional(id))
                }
            } label: {
                Text("조작할 휴대폰")
                Text("고른 휴대폰이 꺼져 있으면 연결된 다른 휴대폰을 조작합니다")
            }
            KeyRow(form: form, setting: .shortcut, value: bridge.toggleShortcut.display, prompt: "조합을 누르세요… (Esc 취소)") {
                form.recordShortcut(.shortcut) { bridge.bindToggle(to: $0); return true }
            } label: {
                Text("조작 전환 단축키")
                Text("휴대폰 조작을 시작하고 Mac으로 돌아옵니다")
            }
            KeyRow(form: form, setting: .languageKey, value: KeyMap.name(forKeyCode: bridge.languageKey), prompt: "키를 누르세요… (Esc 취소)") {
                form.recordLanguageKey { bridge.languageKey = $0 }
            } label: {
                Text("한영 전환 키")
                Text("휴대폰을 조작할 때 이 키로 한글과 영문을 바꿉니다")
            }
            Toggle(isOn: Binding(get: { bridge.udpInput }, set: { bridge.udpInput = $0 })) {
                Text("마우스 이동을 UDP로 보내기 (실험)")
                Text("모바일 망에서 늦은 패킷이 뒤 패킷을 붙잡지 않게 합니다. 다음 조작부터 적용됩니다")
            }
        } header: {
            Text("휴대폰 조작")
        } footer: {
            Text("마우스 왼쪽·오른쪽 버튼을 함께 눌러도 Mac으로 돌아옵니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

}

/// Shortcuts for what a phone keyboard lacks: Home, Back, Recents and the like.
private struct PhoneShortcutsSection: View {
    let bridge: Bridge
    let form: SettingsForm

    var body: some View {
        Section {
            ForEach(PhoneAction.allCases, id: \.self) { action in
                let shortcut = bridge.phoneShortcuts[action]
                KeyRow(form: form, setting: .action(action), value: shortcut?.display ?? "없음", prompt: "조합을 누르세요… (Esc 취소)") {
                    form.recordShortcut(.action(action)) { shortcut in
                        guard !shortcut.sameKeys(as: bridge.toggleShortcut) else { return false }
                        bridge.bind(action, to: shortcut)
                        return true
                    }
                } clear: {
                    shortcut.map { _ in { bridge.bind(action, to: nil) } }
                } label: {
                    Text(action.title)
                }
            }
            HStack {
                Spacer()
                Button("기본값으로") {
                    form.stopRecording()
                    for action in PhoneAction.allCases { bridge.bind(action, to: PhoneAction.defaults[action]) }
                }
            }
        } header: {
            Text("휴대폰 단축키")
        } footer: {
            Text("휴대폰을 조작하는 동안에만 쓰입니다. 조작 전환 단축키와 같은 조합은 받지 않고, 다른 동작에 이미 쓴 조합을 고르면 그 동작에서는 빠집니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A setting that takes a key press: shows the current value, or the prompt while recording.
private struct KeyRow<Label: View>: View {
    let form: SettingsForm
    let setting: SettingsForm.KeySetting
    let value: String
    let prompt: String
    let record: () -> Void
    var clear: () -> (() -> Void)? = { nil }
    @ViewBuilder let label: () -> Label

    var body: some View {
        LabeledContent {
            HStack {
                Text(form.recording == setting ? prompt : value).foregroundStyle(.secondary)
                Button(form.recording == setting ? "취소" : "변경") {
                    if form.recording == setting { form.stopRecording() } else { record() }
                }
                if let clear = clear(), form.recording != setting {
                    Button { clear() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("단축키 지우기")
                } else if case .action = setting {
                    // Keeps the 변경 buttons in one column whether or not a row has a shortcut to clear.
                    Image(systemName: "xmark.circle.fill").hidden()
                }
            }
        } label: {
            label()
        }
    }
}

private struct UpdateSection: View {
    @Bindable var updater: Updater

    var body: some View {
        Section {
            LabeledContent("현재 버전", value: Updater.currentVersion?.description ?? "개발 빌드")
            if Updater.canUpdate {
                Toggle("자동으로 업데이트 확인", isOn: $updater.automatic)
                LabeledContent {
                    switch updater.state {
                    case .idle, .upToDate, .failed:
                        Button("지금 확인") { updater.check() }
                    case .checking:
                        ProgressView().controlSize(.small)
                    case .available:
                        Button("설치하고 다시 열기") { updater.install() }.buttonStyle(.borderedProminent)
                    case .installing:
                        ProgressView().controlSize(.small)
                    }
                } label: {
                    Text(status)
                    if let detail { Text(detail) }
                }
            }
        } header: {
            Text("업데이트")
        } footer: {
            Text(Updater.canUpdate
                ? "GitHub Releases에서 12시간마다 새 버전을 찾습니다. 설치할 때는 같은 개발자가 서명한 앱인지 확인합니다."
                : "개발 빌드는 자동으로 업데이트하지 않습니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var status: String {
        switch updater.state {
        case .idle: "확인 전"
        case .checking: "확인 중…"
        case .upToDate: "최신 버전입니다"
        case .available(let update): "새 버전 \(update.version)"
        case .installing(let update): "\(update.version) 내려받는 중…"
        case .failed(let message): message
        }
    }

    private var detail: String? {
        if case .available(let update) = updater.state {
            return update.summary
        }
        return updater.lastChecked.map { "마지막 확인: \($0.formatted(date: .abbreviated, time: .shortened))" }
    }
}

private struct PermissionsSection: View {
    let bridge: Bridge

    var body: some View {
        Section("권한과 시작") {
            LabeledContent("알림") {
                switch bridge.notificationStatus {
                case .authorized, .provisional, .ephemeral:
                    Text("허용됨").foregroundStyle(.secondary)
                case .notDetermined:
                    Button("알림 허용") { bridge.requestNotifications() }
                default:
                    Button("알림 설정 열기") { openNotificationSettings() }
                }
            }
            LabeledContent {
                if bridge.accessibilityTrusted {
                    Text("허용됨").foregroundStyle(.secondary)
                } else {
                    Button("손쉬운 사용 허용") { InputCapture.requestTrust() }
                }
            } label: {
                Text("손쉬운 사용")
                Text("Mac 키보드·마우스로 휴대폰을 조작할 때 필요합니다")
            }
            Toggle("로그인할 때 자동 실행", isOn: Binding(
                get: { bridge.loginItemStatus == .enabled || bridge.loginItemStatus == .requiresApproval },
                set: { bridge.setLaunchAtLogin($0) }
            ))
            if bridge.loginItemStatus == .requiresApproval {
                HStack {
                    Text("시스템 설정에서 LiteBridge를 허용해야 합니다.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("로그인 항목 열기") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
        }
    }

    private func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!
        NSWorkspace.shared.open(url)
    }
}

private extension StringProtocol {
    func chunked(by size: Int) -> String {
        stride(from: 0, to: count, by: size).map { offset -> String in
            let start = index(startIndex, offsetBy: offset)
            return String(self[start..<(index(start, offsetBy: size, limitedBy: endIndex) ?? endIndex)])
        }.joined(separator: " ")
    }
}
