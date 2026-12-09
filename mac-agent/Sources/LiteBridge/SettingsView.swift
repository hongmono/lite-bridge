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
}

struct SettingsView: View {
    @Bindable var bridge: Bridge
    let form = SettingsForm()

    var body: some View {
        Form {
            if let link = bridge.link {
                HubSection(bridge: bridge, link: link, form: form)
                DevicesSection(bridge: bridge, form: form)
                Section("기능") {
                    Toggle("텍스트 클립보드 공유", isOn: $bridge.features.text)
                    Toggle("이미지·파일 공유", isOn: $bridge.features.files)
                    Toggle("휴대폰 인증번호 받기", isOn: $bridge.features.otp)
                    Toggle("받았을 때 알림 보기", isOn: $bridge.features.notifications)
                }
            } else {
                EnrollSection(bridge: bridge, form: form)
            }
            PermissionsSection(bridge: bridge)
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            bridge.refreshPermissions()
        }
        .onAppear { bridge.refreshPermissions() }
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
                    Image(systemName: device.platform == "mac" ? "laptopcomputer" : "smartphone")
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
        Section {
            Text("LiteBridge \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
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
