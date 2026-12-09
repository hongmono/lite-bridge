package com.litebridge.android

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.IOException
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

/**
 * The hub has a self-signed certificate. Clients trust exactly that certificate, named by the
 * SHA-256 of its DER bytes and recorded at enrollment (trust on first use).
 */
object HubTls {
    const val PROTOCOL = 2

    class WrongCertificate : CertificateException("허브 인증서가 등록할 때와 다릅니다")

    /** Accepts only [pinned]; with no pin it accepts any certificate and records it in [seen]. */
    private class PinningTrustManager(private val pinned: String?) : X509TrustManager {
        @Volatile var seen: String? = null

        override fun checkServerTrusted(chain: Array<out X509Certificate>, authType: String) {
            val fingerprint = fingerprint(chain.firstOrNull() ?: throw CertificateException("인증서가 없습니다"))
            seen = fingerprint
            if (pinned != null && pinned != fingerprint) throw WrongCertificate()
        }

        override fun checkClientTrusted(chain: Array<out X509Certificate>, authType: String) = throw CertificateException()
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    fun fingerprint(certificate: X509Certificate): String =
        MessageDigest.getInstance("SHA-256").digest(certificate.encoded).joinToString("") { "%02x".format(it) }

    private fun builder(trust: X509TrustManager): OkHttpClient.Builder {
        val context = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
        // The certificate names "LiteBridge hub", not the address; the pin is what identifies the hub.
        return OkHttpClient.Builder()
            .sslSocketFactory(context.socketFactory, trust)
            .hostnameVerifier { _, _ -> true }
            .connectTimeout(10, TimeUnit.SECONDS)
    }

    /** One client per account, shared by the WebSocket and file transfers. */
    fun client(account: HubAccount): OkHttpClient = builder(PinningTrustManager(account.fingerprint))
        .pingInterval(60, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .build()

    class EnrollException(message: String) : IOException(message)

    /** Asks the hub for a device token. Blocking; call off the main thread. */
    fun enroll(address: String, label: String): HubAccount {
        val base = Prefs.hubBase(address) ?: throw EnrollException("허브 주소를 해석하지 못했습니다. 예: 100.101.102.103 또는 hub.tailnet.ts.net")
        val trust = PinningTrustManager(null)
        val client = builder(trust).build()
        val body = JSONObject().put("label", label).put("platform", "android").toString().toRequestBody("application/json".toMediaType())
        val request = Request.Builder().url("$base/v1/enroll").post(body).build()
        val response = try {
            client.newCall(request).execute()
        } catch (e: IOException) {
            throw EnrollException("허브에 연결하지 못했습니다. Tailscale이 켜져 있고 주소가 맞는지 확인하세요.\n${e.message}")
        }
        val reply = response.use {
            when (it.code) {
                200 -> JSONObject(it.body!!.string())
                403 -> throw EnrollException("허브가 새 기기 등록을 막아 두었습니다 (LITEBRIDGE_ENROLLMENT=closed).")
                404 -> throw EnrollException("허브가 예전 버전입니다. 허브를 업데이트하세요.")
                else -> throw EnrollException("허브가 등록을 거절했습니다 (HTTP ${it.code}).")
            }
        }
        val protocol = reply.optInt("protocol")
        if (protocol != PROTOCOL) throw EnrollException("허브 버전(프로토콜 $protocol)이 앱($PROTOCOL)과 다릅니다. 둘 다 최신으로 업데이트하세요.")
        return HubAccount(base, trust.seen ?: throw EnrollException("TLS 인증서를 받지 못했습니다"), reply.getString("deviceId"), reply.getString("token"))
    }
}
