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
    var page: SettingsPage =
        SettingsPage(rawValue: ProcessInfo.processInfo.environment["LITEBRIDGE_PAGE"] ?? "") ?? .hub
    /// Pages behind and ahead of the current one, for the back and forward buttons.
    var back: [SettingsPage] = []
    var forward: [SettingsPage] = []
    var search = ""

    func go(to next: SettingsPage) {
        guard next != page else { return }
        stopRecording()
        back.append(page)
        forward.removeAll()
        page = next
    }

    func goBack() {
        guard let previous = back.popLast() else { return }
        stopRecording()
        forward.append(page)
        page = previous
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        stopRecording()
        back.append(page)
        page = next
    }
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
        case .permissions, .update: .gray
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

/// Colors of the settings window, light and dark, after the System Settings look.
private enum Palette {
    static let sidebar = dynamic(light: 0xF4F4F4, dark: 0x262626)
    static let content = dynamic(light: 0xFCFCFC, dark: 0x1E1E1E)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x2A2A2A)
    static let line = dynamic(light: 0xE9E9E9, dark: 0x3A3A3A)
    static let selected = dynamic(light: 0xE4E4E4, dark: 0x3C3C3C)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

struct SettingsView: View {
    @Bindable var bridge: Bridge
    let form = SettingsForm()

    private var page: SettingsPage {
        form.page.needsLink && bridge.link == nil ? .hub : form.page
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                topBar
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) { content }
                        .padding(.horizontal, 28)
                        .padding(.top, 6)
                        .padding(.bottom, 28)
                }
            }
            .background(Palette.content)
        }
        .frame(minWidth: 760, minHeight: 500)
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            bridge.refreshPermissions()
        }
        .onAppear { bridge.refreshPermissions() }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("검색", text: Bindable(form).search).textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Palette.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.line))
            .padding(.horizontal, 12)
            .padding(.top, 52)
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(SettingsPage.groups, id: \.1) { title, pages in
                        let pages = shown(pages)
                        if !pages.isEmpty {
                            if let title {
                                Text(title)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 10)
                                    .padding(.top, 14)
                                    .padding(.bottom, 4)
                            }
                            ForEach(pages) { sidebarRow($0) }
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .frame(width: 232)
        .background(Palette.sidebar)
    }

    private func shown(_ pages: [SettingsPage]) -> [SettingsPage] {
        let query = form.search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? pages : pages.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private func sidebarRow(_ item: SettingsPage) -> some View {
        let enabled = !item.needsLink || bridge.link != nil
        return Button { form.go(to: item) } label: {
            HStack(spacing: 9) {
                Image(systemName: item.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(item.color.gradient, in: RoundedRectangle(cornerRadius: 7))
                Text(item.title).font(.system(size: 14))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: 34)
            .background(item == page ? Palette.selected : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(enabled ? "" : "먼저 허브에 연결하세요")
    }

    // MARK: Page

    private var topBar: some View {
        ZStack {
            Text(page.title).font(.system(size: 14, weight: .medium))
            HStack {
                HStack(spacing: 0) {
                    historyButton("chevron.left", help: "뒤로", enabled: !form.back.isEmpty) { form.goBack() }
                    Rectangle().fill(Palette.line).frame(width: 1, height: 16)
                    historyButton("chevron.right", help: "앞으로", enabled: !form.forward.isEmpty) { form.goForward() }
                }
                .background(Palette.card, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.line))
                Spacer()
            }
            .padding(.leading, 16)
        }
        .frame(height: 52)
    }

    private func historyButton(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .secondary : .quaternary)
        .disabled(!enabled)
        .help(help)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .hub:
            if let link = bridge.link {
                HubPage(bridge: bridge, link: link, form: form)
            } else {
                EnrollPage(bridge: bridge, form: form)
            }
        case .devices:
            DevicesPage(bridge: bridge, form: form)
        case .sharing:
            Card {
                Row("텍스트 클립보드", hint: "복사한 글을 다른 기기와 주고받습니다") { Switch(isOn: $bridge.features.text) }
                Line()
                Row("이미지·파일", hint: "복사한 이미지와 파일을 주고받습니다") { Switch(isOn: $bridge.features.files) }
                Line()
                Row("휴대폰 인증번호", hint: "휴대폰에 온 인증번호를 복사하고 60초 뒤 지웁니다") { Switch(isOn: $bridge.features.otp) }
                Line()
                Row("받았을 때 알림", hint: "다른 기기에서 받으면 알림으로 알려 줍니다") { Switch(isOn: $bridge.features.notifications) }
            }
        case .control:
            ControlPage(bridge: bridge, form: form)
        case .shortcuts:
            ShortcutsPage(bridge: bridge, form: form)
        case .permissions:
            PermissionsPage(bridge: bridge)
        case .update:
            UpdatePage(updater: bridge.updater)
        }
    }
}

// MARK: Building blocks

/// A rounded white group of rows, with an optional heading above and note below.
private struct Card<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.system(size: 14, weight: .medium)).padding(.leading, 14)
            }
            VStack(spacing: 0) { content() }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.line))
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// The divider between two rows of a card.
private struct Line: View {
    var body: some View {
        Rectangle().fill(Palette.line).frame(height: 1).padding(.horizontal, 14)
    }
}

/// A title, an optional hint under it, and the control on the right.
private struct Row<Control: View>: View {
    let title: String
    var hint: String?
    var icon: String?
    @ViewBuilder let control: () -> Control

    init(_ title: String, hint: String? = nil, icon: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.hint = hint
        self.icon = icon
        self.control = control
    }

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Palette.content, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.line))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14))
                if let hint {
                    Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
    }
}

private struct Switch: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
    }
}

// MARK: Pages

private struct EnrollPage: View {
    let bridge: Bridge
    @Bindable var form: SettingsForm

    var body: some View {
        Card("허브 연결", footer: "허브를 실행 중인 기기의 Tailscale 주소를 입력하세요. 포트를 생략하면 18420입니다. 기기 토큰은 허브가 자동으로 발급합니다.") {
            Row("허브 주소") {
                TextField("", text: $form.address, prompt: Text("100.x.y.z 또는 hub.tailnet.ts.net"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
            Line()
            Row("이 Mac의 이름") {
                TextField("", text: $form.enrollName).textFieldStyle(.roundedBorder).frame(width: 260)
            }
            if let error = form.error {
                Line()
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            Line()
            HStack {
                Spacer()
                if form.busy { ProgressView().controlSize(.small) }
                Button("연결") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.busy || form.address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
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

private struct HubPage: View {
    let bridge: Bridge
    let link: HubLink
    @Bindable var form: SettingsForm

    var body: some View {
        Card {
            Row("주소", icon: "network") {
                Text(link.address.display).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Line()
            Row("상태", icon: "dot.radiowaves.left.and.right") {
                HStack(spacing: 6) {
                    Circle().fill(status.color).frame(width: 8, height: 8)
                    Text(status.text).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                .help(status.text)
            }
            if case .stopped(let stop) = bridge.state, stop == .removed || stop == .wrongCertificate {
                Line()
                Row("다시 등록해야 합니다", icon: "exclamationmark.triangle") {
                    Button("다시 등록") { bridge.forgetHub() }
                }
            }
            Line()
            Row("이 Mac의 이름", icon: "laptopcomputer") {
                TextField("", text: $form.name, prompt: Text("연결되면 바꿀 수 있습니다"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .disabled(bridge.thisDevice == nil)
                    .onSubmit { bridge.rename(to: form.name) }
                    .onAppear { form.name = bridge.thisDevice?.label ?? "" }
                    .onChange(of: bridge.thisDevice?.label) { _, label in form.name = label ?? form.name }
            }
            Line()
            Row("인증서 지문", icon: "checkmark.shield") {
                Text(link.fingerprint.prefix(32).chunked(by: 4))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .help(link.fingerprint)
            }
        }
        Card {
            Row("허브 연결 해제", hint: "허브에서 이 Mac을 지우고 저장된 토큰을 삭제합니다") {
                Button("연결 해제…", role: .destructive) { form.confirmForget = true }
            }
        }
        .confirmationDialog("허브 연결을 해제할까요?", isPresented: $form.confirmForget) {
            Button("연결 해제", role: .destructive) { bridge.forgetHub() }
        } message: {
            Text("허브에서 이 Mac을 삭제하고 저장된 토큰을 지웁니다. 다시 쓰려면 주소를 입력해 새로 등록합니다.")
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

private struct DevicesPage: View {
    let bridge: Bridge
    @Bindable var form: SettingsForm

    var body: some View {
        Card("허브에 등록된 기기") {
            if bridge.otherDevices.isEmpty {
                Text(bridge.devices.isEmpty ? "허브에 연결되면 기기 목록이 보입니다." : "아직 다른 기기가 없습니다. 휴대폰 앱에서 같은 허브 주소로 연결하세요.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            ForEach(Array(bridge.otherDevices.enumerated()), id: \.element.id) { index, device in
                if index > 0 { Line() }
                Row(device.label, icon: device.platform == "android" ? "smartphone" : device.platform == "windows" ? "pc" : "laptopcomputer") {
                    HStack(spacing: 8) {
                        Circle().fill(device.online ? Color.green : Color.gray.opacity(0.5)).frame(width: 8, height: 8)
                        Text(device.online ? "온라인" : "오프라인").foregroundStyle(.secondary)
                        Button { form.removing = device } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("허브에서 삭제")
                    }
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

private struct ControlPage: View {
    let bridge: Bridge
    let form: SettingsForm

    var body: some View {
        Card(footer: "마우스 왼쪽·오른쪽 버튼을 함께 눌러도 Mac으로 돌아옵니다.") {
            Row("조작할 휴대폰", hint: "고른 휴대폰이 꺼져 있으면 연결된 다른 휴대폰을 조작합니다") {
                Picker("", selection: Binding(get: { bridge.preferredTargetID }, set: { bridge.preferredTargetID = $0 })) {
                    Text("자동 (먼저 연결된 휴대폰)").tag(String?.none)
                    ForEach(bridge.phones) { phone in
                        Text(phone.online ? phone.label : "\(phone.label) (오프라인)").tag(Optional(phone.id))
                    }
                    // Until the hub lists devices, the saved choice still needs a row to show.
                    if let id = bridge.preferredTargetID, !bridge.phones.contains(where: { $0.id == id }) {
                        Text("저장된 휴대폰").tag(Optional(id))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Line()
            KeyRow(form: form, setting: .shortcut, title: "조작 전환 단축키", hint: "휴대폰 조작을 시작하고 Mac으로 돌아옵니다",
                   value: bridge.toggleShortcut.display, prompt: "조합을 누르세요… (Esc 취소)") {
                form.recordShortcut(.shortcut) { bridge.bindToggle(to: $0); return true }
            }
            Line()
            KeyRow(form: form, setting: .languageKey, title: "한영 전환 키", hint: "휴대폰을 조작할 때 이 키로 한글과 영문을 바꿉니다",
                   value: KeyMap.name(forKeyCode: bridge.languageKey), prompt: "키를 누르세요… (Esc 취소)") {
                form.recordLanguageKey { bridge.languageKey = $0 }
            }
            Line()
            Row("마우스 이동을 UDP로 보내기 (실험)", hint: "모바일 망에서 늦은 패킷이 뒤 패킷을 붙잡지 않게 합니다. 다음 조작부터 적용됩니다") {
                Switch(isOn: Binding(get: { bridge.udpInput }, set: { bridge.udpInput = $0 }))
            }
        }
    }
}

/// Shortcuts for what a phone keyboard lacks: Home, Back, Recents and the like.
private struct ShortcutsPage: View {
    let bridge: Bridge
    let form: SettingsForm

    var body: some View {
        Card(footer: "휴대폰을 조작하는 동안에만 쓰입니다. 조작 전환 단축키와 같은 조합은 받지 않고, 다른 동작에 이미 쓴 조합을 고르면 그 동작에서는 빠집니다.") {
            ForEach(Array(PhoneAction.allCases.enumerated()), id: \.element) { index, action in
                if index > 0 { Line() }
                let shortcut = bridge.phoneShortcuts[action]
                KeyRow(form: form, setting: .action(action), title: action.title, value: shortcut?.display ?? "없음", prompt: "조합을 누르세요… (Esc 취소)") {
                    form.recordShortcut(.action(action)) { shortcut in
                        guard !shortcut.sameKeys(as: bridge.toggleShortcut) else { return false }
                        bridge.bind(action, to: shortcut)
                        return true
                    }
                } clear: {
                    shortcut.map { _ in { bridge.bind(action, to: nil) } }
                }
            }
        }
        Card {
            Row("모든 단축키를 기본값으로") {
                Button("기본값으로") {
                    form.stopRecording()
                    for action in PhoneAction.allCases { bridge.bind(action, to: PhoneAction.defaults[action]) }
                }
            }
        }
    }
}

/// A setting that takes a key press: shows the current value, or the prompt while recording.
private struct KeyRow: View {
    let form: SettingsForm
    let setting: SettingsForm.KeySetting
    let title: String
    var hint: String?
    let value: String
    let prompt: String
    let record: () -> Void
    var clear: () -> (() -> Void)? = { nil }

    var body: some View {
        Row(title, hint: hint) {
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
        }
    }
}

private struct UpdatePage: View {
    @Bindable var updater: Updater

    var body: some View {
        Card(footer: Updater.canUpdate
            ? "GitHub Releases에서 12시간마다 새 버전을 찾습니다. 설치할 때는 같은 개발자가 서명한 앱인지 확인합니다."
            : "개발 빌드는 자동으로 업데이트하지 않습니다.") {
            Row("현재 버전") {
                Text(Updater.currentVersion?.description ?? "개발 빌드").foregroundStyle(.secondary)
            }
            if Updater.canUpdate {
                Line()
                Row("자동으로 업데이트 확인") { Switch(isOn: $updater.automatic) }
                Line()
                Row(status, hint: detail) {
                    switch updater.state {
                    case .idle, .upToDate, .failed:
                        Button("지금 확인") { updater.check() }
                    case .checking, .installing:
                        ProgressView().controlSize(.small)
                    case .available:
                        Button("설치하고 다시 열기") { updater.install() }.buttonStyle(.borderedProminent)
                    }
                }
            }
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

private struct PermissionsPage: View {
    let bridge: Bridge

    var body: some View {
        Card {
            Row("알림", hint: "받은 클립보드와 인증번호를 알려 줄 때 필요합니다", icon: "bell") {
                switch bridge.notificationStatus {
                case .authorized, .provisional, .ephemeral:
                    Text("허용됨").foregroundStyle(.secondary)
                case .notDetermined:
                    Button("알림 허용") { bridge.requestNotifications() }
                default:
                    Button("알림 설정 열기") { openNotificationSettings() }
                }
            }
            Line()
            Row("손쉬운 사용", hint: "Mac 키보드·마우스로 휴대폰을 조작할 때 필요합니다", icon: "accessibility") {
                if bridge.accessibilityTrusted {
                    Text("허용됨").foregroundStyle(.secondary)
                } else {
                    Button("손쉬운 사용 허용") { InputCapture.requestTrust() }
                }
            }
            Line()
            Row("로그인할 때 자동 실행", icon: "power") {
                Switch(isOn: Binding(
                    get: { bridge.loginItemStatus == .enabled || bridge.loginItemStatus == .requiresApproval },
                    set: { bridge.setLaunchAtLogin($0) }
                ))
            }
            if bridge.loginItemStatus == .requiresApproval {
                Line()
                Row("시스템 설정에서 LiteBridge를 허용해야 합니다") {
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
