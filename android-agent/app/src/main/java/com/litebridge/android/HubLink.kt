package com.litebridge.android

import android.os.Handler
import android.os.Looper
import android.util.Log
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject

/**
 * One WebSocket to the hub. Reconnects with 1, 2, 4, 8, 15 s backoff. Frames sent while
 * disconnected wait in a small outbox and are dropped after [OUTBOX_TTL_MS], so a stale OTP
 * never reaches the Mac minutes later. All state is touched on the main thread only.
 * Stops for good when retrying cannot help: the device was removed, the hub runs another
 * protocol version, or the hub's certificate is not the one pinned at enrollment.
 */
class HubLink(
    private val account: HubAccount,
    private val client: OkHttpClient,
    private val onState: (State) -> Unit,
    private val onFrame: (JSONObject) -> Unit,
    /** Binary input packets. Called on OkHttp's reader thread, not the main thread, to keep input latency low. */
    private val onBinary: (ByteArray) -> Unit = {},
) {
    sealed interface State {
        data object Connecting : State
        data class Connected(val peers: List<String>) : State
        data class Waiting(val reason: String) : State
        data class Stopped(val reason: String) : State
    }

    private val main = Handler(Looper.getMainLooper())
    private var socket: WebSocket? = null
    private var connected = false
    private var stopped = false
    private var backoffMs = 1_000L
    private val outbox = ArrayDeque<Pair<Long, String>>()
    private val retry = Runnable { connect() }

    fun start() = connect()

    fun stop() {
        stopped = true
        main.removeCallbacks(retry)
        socket?.cancel()
        socket = null
    }

    /** Drops the current socket and dials again now, e.g. after the active network changed. */
    fun reconnectNow() {
        if (stopped) return
        backoffMs = 1_000
        connect()
    }

    fun send(frame: JSONObject) {
        val text = frame.toString()
        if (connected && socket?.send(text) == true) return
        outbox.addLast(System.currentTimeMillis() to text)
        while (outbox.size > 16) outbox.removeFirst()
    }

    /** Binary frames are input and probe replies; they are never queued, a late one is worse than none. */
    fun sendBinary(packet: ByteArray) {
        if (connected) socket?.send(packet.toByteString())
    }

    private fun connect() {
        if (stopped) return
        main.removeCallbacks(retry)
        socket?.cancel()
        connected = false
        onState(State.Connecting)
        val request = Request.Builder().url(account.webSocketUrl).header("Authorization", "Bearer ${account.token}").build()
        lateinit var self: WebSocket
        self = client.newWebSocket(request, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) = main.post {
                if (socket !== self) return@post
                val frame = runCatching { JSONObject(text) }.getOrNull() ?: return@post
                if (frame.optString("type") == "HELLO") {
                    val protocol = frame.optInt("protocol", 1)
                    if (protocol != HubTls.PROTOCOL) return@post halt("허브(프로토콜 $protocol)와 앱 버전이 맞지 않습니다. 업데이트가 필요합니다")
                    onHello(frame)
                }
                onFrame(frame)
            }.let {}

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                if (socket === self) onBinary(bytes.toByteArray())
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = main.post {
                if (socket !== self) return@post
                when {
                    response?.code == 401 -> halt(REMOVED)
                    generateSequence(t) { it.cause }.any { it is HubTls.WrongCertificate } -> halt("허브 인증서가 등록할 때와 다릅니다")
                    else -> scheduleRetry(t.message ?: t.javaClass.simpleName)
                }
            }.let {}

            /** OkHttp waits for us to answer the hub's close frame; without this the link hangs half-closed. */
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) = main.post {
                webSocket.close(1000, null)
                if (socket !== self) return@post
                when (code) {
                    4401 -> halt(REMOVED)
                    4000 -> scheduleRetry("다른 연결로 대체되었습니다")
                    else -> scheduleRetry("연결 종료 ($code)")
                }
            }.let {}
        })
        socket = self
    }

    private fun onHello(frame: JSONObject) {
        connected = true
        backoffMs = 1_000
        val peers = frame.optJSONArray("peers")
        val labels = (0 until (peers?.length() ?: 0)).map { peers!!.getJSONObject(it).optString("label") }
        onState(State.Connected(labels))
        val now = System.currentTimeMillis()
        while (outbox.isNotEmpty()) {
            val (queuedAt, text) = outbox.removeFirst()
            if (now - queuedAt <= OUTBOX_TTL_MS) socket?.send(text)
        }
    }

    private fun halt(reason: String) {
        Log.i(TAG, "hub link stopped: $reason")
        stopped = true
        connected = false
        main.removeCallbacks(retry)
        socket?.cancel()
        socket = null
        onState(State.Stopped(reason))
    }

    private fun scheduleRetry(reason: String) {
        if (stopped) return
        Log.i(TAG, "hub link down: $reason; retry in ${backoffMs}ms")
        connected = false
        socket = null
        onState(State.Waiting(reason))
        main.postDelayed(retry, backoffMs)
        backoffMs = (backoffMs * 2).coerceAtMost(15_000)
    }

    companion object {
        private const val TAG = "LiteBridge"
        const val OUTBOX_TTL_MS = 60_000L
        const val REMOVED = "이 기기는 허브에서 삭제되었습니다"
    }
}
