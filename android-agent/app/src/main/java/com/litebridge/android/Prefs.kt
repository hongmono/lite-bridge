package com.litebridge.android

import android.content.Context
import java.net.URI

/** Everything needed to reach this device's hub. Written once at enrollment. */
data class HubAccount(val base: String, val fingerprint: String, val deviceId: String, val token: String) {
    val webSocketUrl: String get() = "wss" + base.removePrefix("https") + "/v1/ws"
    val display: String get() = base.removePrefix("https://")

    fun url(path: String) = "$base/$path"
}

/** What the user can switch off. Each switch covers both directions. */
data class Features(val text: Boolean = true, val files: Boolean = true, val otp: Boolean = true, val notifications: Boolean = true)

/** App-private storage (backups are disabled), so the token never leaves the phone. */
class Prefs(context: Context) {
    private val prefs = context.getSharedPreferences("litebridge", Context.MODE_PRIVATE)

    var account: HubAccount?
        get() {
            val base = prefs.getString("hubBase", null) ?: return null
            return HubAccount(
                base,
                prefs.getString("fingerprint", null) ?: return null,
                prefs.getString("deviceId", null) ?: return null,
                prefs.getString("token", null) ?: return null,
            )
        }
        set(value) {
            prefs.edit().apply {
                if (value == null) {
                    remove("hubBase"); remove("fingerprint"); remove("deviceId"); remove("token")
                } else {
                    putString("hubBase", value.base)
                    putString("fingerprint", value.fingerprint)
                    putString("deviceId", value.deviceId)
                    putString("token", value.token)
                    putString("hubAddress", value.display)
                }
            }.apply()
        }

    /** The last address typed, kept to fill in the form after leaving a hub. v0.1 stored it under the same key. */
    val lastAddress: String? get() = prefs.getString("hubAddress", null)

    var features: Features
        get() = Features(
            text = prefs.getBoolean("feature.text", true),
            files = prefs.getBoolean("feature.files", true),
            otp = prefs.getBoolean("feature.otp", true),
            notifications = prefs.getBoolean("feature.notifications", true),
        )
        set(value) = prefs.edit()
            .putBoolean("feature.text", value.text)
            .putBoolean("feature.files", value.files)
            .putBoolean("feature.otp", value.otp)
            .putBoolean("feature.notifications", value.notifications)
            .apply()

    /** False after the user turned LiteBridge off (tile or app); nothing starts it again on its own. */
    var enabled: Boolean
        get() = prefs.getBoolean("enabled", true)
        set(value) = prefs.edit().putBoolean("enabled", value).apply()

    /** Android only shows the notification permission dialog twice; after that the app settings page is the way. */
    var notificationPermissionAsked: Boolean
        get() = prefs.getBoolean("notificationPermissionAsked", false)
        set(value) = prefs.edit().putBoolean("notificationPermissionAsked", value).apply()

    /** Set once Shizuku watched the clipboard, so a reboot that stops Shizuku is worth a notification. */
    var shizukuUsed: Boolean
        get() = prefs.getBoolean("shizukuUsed", false)
        set(value) = prefs.edit().putBoolean("shizukuUsed", value).apply()

    companion object {
        const val DEFAULT_PORT = 18420

        /** Turns `100.x.y.z`, `host:port` or any http/ws URL into the hub's HTTPS base URL. */
        fun hubBase(address: String): String? {
            var text = address.trim()
            if (text.isEmpty()) return null
            if ("://" !in text) text = "https://$text"
            val uri = runCatching { URI(text) }.getOrNull() ?: return null
            if (uri.scheme !in setOf("http", "https", "ws", "wss")) return null
            val host = uri.host ?: return null
            val port = if (uri.port != -1) uri.port else DEFAULT_PORT
            return "https://$host:$port"
        }
    }
}
