package com.litebridge.android

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.app.AppOpsManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.graphics.Rect
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.Toast
import org.json.JSONObject
import kotlin.concurrent.thread

/** Hub connection, the devices on the hub, feature switches, and the permissions each feature needs. */
class MainActivity : Activity() {
    private lateinit var prefs: Prefs
    private lateinit var ui: Ui
    private lateinit var content: MaxWidthColumn
    private lateinit var address: EditText
    private lateinit var enrollName: EditText
    private lateinit var rename: EditText
    private var enrollError: String? = null
    private var enrolling = false
    private val main = Handler(Looper.getMainLooper())

    private class Requirement(
        val title: String,
        val detail: String,
        val granted: Boolean,
        val extra: Pair<String, () -> Unit>? = null,
        val fix: () -> Unit,
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = Prefs(this)
        ui = Ui(this, Palette(this))
        window.decorView.setBackgroundColor(ui.palette.background)

        address = ui.field("100.101.102.103 또는 hub.tailnet.ts.net", password = false).apply { setText(prefs.lastAddress.orEmpty()) }
        enrollName = ui.field("", password = false).apply { setText(defaultName()) }
        rename = ui.field("연결되면 바꿀 수 있습니다", password = false)

        content = MaxWidthColumn(this, ui.dp(560))
        val gutter = ui.dp(16)
        val scroll = ScrollView(this).apply {
            isFillViewport = true
            addView(content)
        }
        // The scroll view itself stops at the status bar so scrolled text never runs under the clock.
        scroll.setOnApplyWindowInsetsListener { view, insets ->
            val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or WindowInsets.Type.ime())
            view.setPadding(0, bars.top, 0, 0)
            content.basePadding = Rect(bars.left + gutter, ui.dp(24), bars.right + gutter, bars.bottom + ui.dp(24))
            insets
        }
        setContentView(scroll)
    }

    override fun onResume() {
        super.onResume()
        if (prefs.account != null && prefs.enabled && !BridgeService.running) BridgeService.start(this)
        BridgeService.wake()
        BridgeService.statusListener = { runOnUiThread { render() } }
        BridgeService.devicesListener = { runOnUiThread { render() } }
        ShizukuClipboard.stateListener = { runOnUiThread { render() } }
        Updates.listener = { runOnUiThread { render() } }
        if (System.currentTimeMillis() - Updates.lastChecked > UPDATE_RECHECK_MS) Updates.refresh(this, quietly = true)
        BridgeService.refreshShizuku()
        render()
    }

    override fun onPause() {
        BridgeService.statusListener = null
        BridgeService.devicesListener = null
        ShizukuClipboard.stateListener = null
        Updates.listener = null
        super.onPause()
    }

    /** Rebuilds the screen from current state. The text fields are kept, so typing survives a refresh. */
    private fun render() {
        val p = ui.palette
        val account = prefs.account
        listOf(address, enrollName, rename).forEach { (it.parent as? ViewGroup)?.removeView(it) }
        content.removeAllViews()
        content.addView(ui.text("LiteBridge", 30f, bold = true))
        content.addView(ui.text("기기 사이 클립보드·인증번호 공유", 14f, p.muted).apply { setPadding(0, ui.dp(2), 0, ui.dp(16)) })

        val status = BridgeService.status
        val statusRow = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.dot(p.tone(status.tone)))
            addView(ui.text(status.text, 17f, bold = true))
        }
        val hubLine = account?.let { "허브 ${it.display}" } ?: "허브 주소를 입력해 연결하세요"
        val statusViews = mutableListOf<View>(statusRow, ui.text(hubLine, 13f, p.muted))
        if (account != null) {
            val on = BridgeService.running
            statusViews += ui.button(if (on) "LiteBridge 끄기" else "LiteBridge 켜기", filled = !on) {
                if (on) BridgeService.turnOff(this) else BridgeService.turnOn(this)
                render()
            }
        }
        content.addView(ui.card(ui.column(6, *statusViews.toTypedArray())))

        if (account == null) {
            content.addView(ui.sectionTitle("허브 연결"))
            content.addView(enrollCard())
        } else {
            content.addView(ui.sectionTitle("허브"))
            content.addView(hubCard(account))
            content.addView(ui.sectionTitle("허브에 등록된 기기"))
            content.addView(devicesCard(account))
            content.addView(ui.sectionTitle("기능"))
            content.addView(featuresCard())
        }

        content.addView(ui.sectionTitle("준비 상태"))
        content.addView(ui.card(*requirements().map(::row).toTypedArray()))
        content.addView(ui.sectionTitle("사용법"))
        content.addView(ui.card(
            ui.text("휴대폰 → 다른 기기: Shizuku를 켜 두면 복사만 해도 보냅니다. 없으면 공유 메뉴의 'Mac으로 보내기'나 빠른 설정 타일 'Mac으로 클립보드'를 쓰세요.", 14f, p.muted),
            ui.text("켜고 끄기: 빠른 설정에 'LiteBridge' 타일을 추가하면 자동 회전처럼 눌러서 켜고 끕니다.", 14f, p.muted),
            ui.text("다른 기기 → 휴대폰: 다른 기기에서 복사하면 바로 휴대폰 클립보드에 들어갑니다.", 14f, p.muted),
        ))
        content.addView(ui.sectionTitle("업데이트"))
        content.addView(updateCard())
    }

    private fun updateCard(): View {
        val p = ui.palette
        val state = Updates.state
        val status = when (state) {
            Updates.State.Idle -> "확인 전"
            Updates.State.Checking -> "확인 중…"
            Updates.State.UpToDate -> "최신 버전입니다"
            is Updates.State.Available -> "새 버전 ${state.update.version}"
            is Updates.State.Installing -> "${state.update.version} 내려받는 중…"
            is Updates.State.Failed -> state.message
        }
        val views = mutableListOf<View>(
            ui.text("LiteBridge ${Updates.current(this)}", 15f, bold = true),
            ui.text(status, 14f, if (state is Updates.State.Failed) p.problem else p.muted),
        )
        Updates.installable?.summary?.let { views += ui.text(it, 13f, p.muted) }
        when {
            Updates.installable != null -> views += ui.button("업데이트 설치", filled = true) { Updates.install(this) }
            state != Updates.State.Checking && state !is Updates.State.Installing ->
                views += ui.button("업데이트 확인", filled = false) { Updates.refresh(this) }
        }
        return ui.card(*views.toTypedArray())
    }

    private fun enrollCard(): View {
        val p = ui.palette
        val views = mutableListOf<View>(
            ui.labeled("허브 주소", address),
            ui.labeled("이 휴대폰의 이름", enrollName),
            ui.text("허브를 실행 중인 기기의 Tailscale 주소를 입력하세요. 포트를 생략하면 18420입니다. 기기 토큰은 허브가 자동으로 발급합니다.", 13f, p.muted),
        )
        enrollError?.let { views += ui.text(it, 14f, p.problem) }
        views += ui.button(if (enrolling) "연결 중…" else "연결", filled = true) { if (!enrolling) enroll() }
        return ui.card(*views.toTypedArray())
    }

    private fun hubCard(account: HubAccount): View {
        val thisDevice = BridgeService.devices.firstOrNull { it.id == account.deviceId }
        if (!rename.hasFocus()) rename.setText(thisDevice?.label.orEmpty())
        rename.isEnabled = thisDevice != null
        val renameRow = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(rename, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = ui.dp(8) })
            addView(ui.button("저장", filled = false) {
                val label = rename.text.toString().trim()
                if (label.isNotEmpty() && label != thisDevice?.label) {
                    BridgeService.sendNow(JSONObject().put("type", "DEVICE_RENAME").put("label", label))
                    rename.clearFocus()
                }
            })
        }
        val fingerprint = ui.text(account.fingerprint.take(32).chunked(4).joinToString(" "), 13f, ui.palette.muted).apply { typeface = Typeface.MONOSPACE }
        val views = mutableListOf<View>(ui.labeled("이 휴대폰의 이름", renameRow), ui.labeled("인증서 지문", fingerprint))
        if (BridgeService.status.stopped) views += ui.button("다시 등록", filled = true) { forgetHub(account, notifyHub = false) }
        views += ui.button("허브 연결 해제", filled = false) {
            AlertDialog.Builder(this)
                .setTitle("허브 연결을 해제할까요?")
                .setMessage("허브에서 이 휴대폰을 삭제하고 저장된 토큰을 지웁니다. 다시 쓰려면 주소를 입력해 새로 등록합니다.")
                .setPositiveButton("연결 해제") { _, _ -> forgetHub(account, notifyHub = true) }
                .setNegativeButton("취소", null)
                .show()
        }
        return ui.card(*views.toTypedArray())
    }

    private fun devicesCard(account: HubAccount): View {
        val p = ui.palette
        val others = BridgeService.devices.filter { it.id != account.deviceId }
        if (others.isEmpty()) {
            val text = if (BridgeService.devices.isEmpty()) "허브에 연결되면 기기 목록이 보입니다." else "아직 다른 기기가 없습니다. Mac 앱에서 같은 허브 주소로 연결하세요."
            return ui.card(ui.text(text, 14f, p.muted))
        }
        return ui.card(*others.map(::deviceRow).toTypedArray())
    }

    private fun deviceRow(device: Device) = LinearLayout(this).apply {
        val p = ui.palette
        gravity = Gravity.CENTER_VERTICAL
        val kind = when (device.platform) { "mac" -> "Mac"; "windows" -> "PC"; else -> "휴대폰" }
        addView(ui.column(2, ui.text(device.label, 15f, bold = true), ui.text(kind, 13f, p.muted)),
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        addView(ui.dot(if (device.online) p.ok else p.muted))
        addView(ui.text(if (device.online) "온라인" else "오프라인", 13f, p.muted).apply { setPadding(0, 0, ui.dp(12), 0) })
        addView(ui.button("삭제", filled = false) {
            AlertDialog.Builder(this@MainActivity)
                .setTitle("${device.label}을(를) 허브에서 삭제할까요?")
                .setMessage("그 기기는 바로 연결이 끊기고, 다시 쓰려면 그 기기에서 새로 등록해야 합니다.")
                .setPositiveButton("삭제") { _, _ -> BridgeService.sendNow(JSONObject().put("type", "DEVICE_REMOVE").put("id", device.id)) }
                .setNegativeButton("취소", null)
                .show()
        }.apply {
            minHeight = ui.dp(36)
            setPadding(ui.dp(14), ui.dp(6), ui.dp(14), ui.dp(6))
        })
    }

    private fun featuresCard(): View {
        val f = prefs.features
        return ui.card(
            toggle("텍스트 클립보드 공유", f.text) { prefs.features = prefs.features.copy(text = it) },
            toggle("이미지·파일 공유", f.files) { prefs.features = prefs.features.copy(files = it) },
            toggle("인증번호 보내기", f.otp) { prefs.features = prefs.features.copy(otp = it) },
            toggle("받았을 때 알림 보기", f.notifications) { prefs.features = prefs.features.copy(notifications = it) },
        )
    }

    private fun toggle(label: String, checked: Boolean, onChange: (Boolean) -> Unit) = Switch(this).apply {
        text = label
        textSize = 15f
        setTextColor(ui.palette.text)
        isChecked = checked
        minHeight = ui.dp(40)
        setOnCheckedChangeListener { _, value -> onChange(value) }
    }

    private fun enroll() {
        val addressText = address.text.toString()
        val label = enrollName.text.toString().trim().ifEmpty { defaultName() }
        enrolling = true
        enrollError = null
        render()
        thread {
            val result = runCatching { HubTls.enroll(addressText, label) }
            runOnUiThread {
                enrolling = false
                result.onSuccess {
                    prefs.account = it
                    BridgeService.start(this, reload = true)
                }.onFailure { enrollError = it.message }
                render()
            }
        }
    }

    /** Removes this phone on the hub when asked and connected, then forgets the token here. */
    private fun forgetHub(account: HubAccount, notifyHub: Boolean) {
        if (notifyHub) BridgeService.sendNow(JSONObject().put("type", "DEVICE_REMOVE").put("id", account.deviceId))
        main.postDelayed({
            prefs.account = null
            BridgeService.stop(this)
            render()
        }, if (notifyHub) 500L else 0L)
    }

    private fun defaultName() = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL

    private fun requirements(): List<Requirement> {
        val listener = ComponentName(this, OtpListener::class.java)
        return listOf(
            Requirement("알림 표시", "연결 상태와 받은 항목을 알림으로 보여 줍니다",
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
                // Android stops showing the dialog after two refusals; then only app settings can grant it.
                if (!prefs.notificationPermissionAsked || shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)) {
                    prefs.notificationPermissionAsked = true
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
                } else {
                    startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                }
            },
            notificationAccess(listener),
            sensitiveNotifications(listener),
            shizukuRequirement(),
            Requirement("배터리 제한 없음", "백그라운드에서 연결을 유지합니다",
                getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)) {
                startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            },
        )
    }

    private fun notificationAccess(listener: ComponentName): Requirement {
        val granted = Settings.Secure.getString(contentResolver, "enabled_notification_listeners").orEmpty().contains(listener.flattenToString())
        val viaShizuku = ShizukuClipboard.state == ShizukuClipboard.State.WATCHING
        val restricted = !viaShizuku && installedFromFile()
        val detail = when {
            viaShizuku -> "문자·카카오톡 알림에서 인증번호를 찾습니다 · Shizuku로 바로 켭니다"
            restricted -> "문자·카카오톡 알림에서 인증번호를 찾습니다. '제한된 설정'이라 켜지지 않으면 앱 정보 → ⋮ → '제한된 설정 허용' 후 다시 켜세요"
            else -> "문자·카카오톡 알림에서 인증번호를 찾습니다"
        }
        val appInfo = "앱 정보 열기" to { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))) }
        return Requirement("알림 접근", detail, granted, appInfo.takeIf { restricted }) {
            when {
                grantWithShizuku(listener) -> Unit
                else -> startActivity(
                    Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                        .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, listener.flattenToString()),
                )
            }
        }
    }

    /** Android 15 hides OTP text from listeners unless a shell-only app op allows it. */
    private fun sensitiveNotifications(listener: ComponentName): Requirement {
        val granted = Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM ||
            getSystemService(AppOpsManager::class.java)
                .unsafeCheckOpNoThrow("android:receive_sensitive_notifications", Process.myUid(), packageName) == AppOpsManager.MODE_ALLOWED
        return Requirement("가려진 인증번호 읽기", "Android 15부터 가려지는 인증번호 알림 · Shizuku가 필요합니다", granted) {
            if (grantWithShizuku(listener)) return@Requirement
            AlertDialog.Builder(this)
                .setTitle("Shizuku가 필요합니다")
                .setMessage("Android 15부터 시스템이 인증번호가 든 알림 본문을 가립니다. 이 권한은 셸 권한으로만 켤 수 있어서, 아래 '복사하면 바로 보내기'의 Shizuku를 먼저 켜고 다시 누르세요.\n\nadb를 쓸 수 있다면 다음 명령으로도 됩니다.\n$GRANT_SENSITIVE")
                .setPositiveButton("확인", null)
                .show()
        }
    }

    /** True when Shizuku handled it, whether it worked or reported why not. */
    private fun grantWithShizuku(listener: ComponentName): Boolean {
        val error = BridgeService.grantNotificationAccess(listener.flattenToString()) ?: return false
        Toast.makeText(this, error.ifEmpty { "알림 접근을 켰습니다" }, Toast.LENGTH_LONG).show()
        main.postDelayed({ render() }, 500)
        return true
    }

    /**
     * Apps installed from a file rather than a store start with restricted settings, which block
     * notification access until the user allows them in App info. The app cannot read whether
     * that already happened, so this only says where the app came from.
     */
    private fun installedFromFile(): Boolean {
        val source = runCatching { packageManager.getInstallSourceInfo(packageName).packageSource }.getOrNull()
        return source == PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE || source == PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE
    }

    private fun shizukuRequirement(): Requirement {
        val state = ShizukuClipboard.state
        val detail = listOfNotNull(state.detail, ShizukuClipboard.reason).joinToString(" · ")
        return Requirement("복사하면 바로 보내기", detail, state == ShizukuClipboard.State.WATCHING) {
            when (state) {
                ShizukuClipboard.State.NOT_INSTALLED ->
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=${ShizukuClipboard.PACKAGE}")))
                ShizukuClipboard.State.NOT_RUNNING ->
                    packageManager.getLaunchIntentForPackage(ShizukuClipboard.PACKAGE)?.let(::startActivity)
                ShizukuClipboard.State.NO_PERMISSION -> ShizukuClipboard.requestPermission()
                else -> BridgeService.refreshShizuku()
            }
        }
    }

    private fun row(requirement: Requirement): LinearLayout {
        val p = ui.palette
        val labels = ui.column(2, ui.text(requirement.title, 15f, bold = true), ui.text(requirement.detail, 13f, p.muted))
        requirement.extra?.takeIf { !requirement.granted }?.let { (label, open) ->
            labels.addView(ui.button(label, filled = false, onClick = open).apply {
                minHeight = ui.dp(36)
                setPadding(ui.dp(14), ui.dp(6), ui.dp(14), ui.dp(6))
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = ui.dp(8) })
        }
        val trailing = if (requirement.granted) {
            ui.text("켜짐", 13f, p.ok, bold = true)
        } else {
            ui.button("설정", filled = true, onClick = requirement.fix).apply {
                minHeight = ui.dp(40)
                setPadding(ui.dp(16), ui.dp(8), ui.dp(16), ui.dp(8))
            }
        }
        return LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, ui.dp(8), 0, ui.dp(8))
            addView(labels, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = ui.dp(12) })
            addView(trailing)
        }
    }

    companion object {
        private const val UPDATE_RECHECK_MS = 60 * 60 * 1000L
        private const val LISTENER = "com.litebridge.android/.OtpListener"
        /** The listener only sees unredacted text after it rebinds, hence the disallow/allow pair. */
        const val GRANT_SENSITIVE = "adb shell appops set com.litebridge.android RECEIVE_SENSITIVE_NOTIFICATIONS allow && " +
            "adb shell cmd notification disallow_listener $LISTENER && adb shell cmd notification allow_listener $LISTENER"
    }
}
