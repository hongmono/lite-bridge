package com.litebridge.android

import android.util.Base64
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.URI
import kotlin.concurrent.thread

/**
 * Receives mouse movement as UDP datagrams relayed by the hub, so a late packet on a mobile network
 * does not hold up the ones behind it the way it does on the WebSocket. The hub learns this phone's
 * address from the hello, which repeats to keep the path open. Datagram: token (16), kind, body.
 */
class UdpMoves(hubBase: String, port: Int, tokenBase64: String, private val onMove: (ByteArray) -> Unit) {
    private val token = Base64.decode(tokenBase64, Base64.DEFAULT)
    private val host = URI(hubBase).host
    private val socket = DatagramSocket()
    @Volatile private var open = true

    init {
        thread(isDaemon = true, name = "udp-moves") {
            runCatching {
                socket.connect(InetAddress.getByName(host), port)
                thread(isDaemon = true, name = "udp-hello") {
                    val hello = token + byteArrayOf(HELLO, ROLE_TARGET)
                    while (open) {
                        runCatching { socket.send(DatagramPacket(hello, hello.size)) }
                        Thread.sleep(2000)
                    }
                }
                val buffer = ByteArray(64)
                while (open) {
                    val packet = DatagramPacket(buffer, buffer.size)
                    socket.receive(packet)
                    val data = packet.data.copyOf(packet.length)
                    if (data.size == token.size + MOVE_SIZE && data.copyOf(token.size).contentEquals(token) && data[token.size] == MOVE) {
                        onMove(data.copyOfRange(token.size, data.size))
                    }
                }
            }
        }
    }

    fun close() {
        open = false
        socket.close()
    }

    companion object {
        private const val HELLO: Byte = 0x10
        private const val MOVE: Byte = 0x11
        private const val ROLE_TARGET: Byte = 2
        /** Kind byte, sequence UInt32, total x Int32, total y Int32. */
        private const val MOVE_SIZE = 13
    }
}
