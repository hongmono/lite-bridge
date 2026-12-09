package com.litebridge.android

import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread

/**
 * A virtual USB mouse and keyboard made through the kernel's /dev/uhid, which the shell user may
 * open. Android treats it as real hardware: it draws the mouse pointer, and typed keys go through
 * the phone's own keyboard app, so Korean composition works. Runs in the Shizuku shell process.
 *
 * Takes the hub's binary input packets (docs/protocol.md) and turns them into HID reports.
 */
class UhidInput {
    private var device: RandomAccessFile? = null
    private var buttons = 0
    private var modifiers = 0
    private val keys = LinkedHashSet<Int>()
    /** Movement as running totals with a sequence number: a lost datagram heals with the next one, a late one is dropped. */
    private var moveSeq = 0L
    private var movedX = 0
    private var movedY = 0

    @Synchronized
    fun handle(packet: ByteArray) {
        if (packet.isEmpty()) return
        val buffer = ByteBuffer.wrap(packet).order(ByteOrder.BIG_ENDIAN)
        when (buffer.get().toInt() and 0xFF) {
            MOUSE_MOVE -> if (packet.size >= 5) mouse(dx = buffer.short.toInt(), dy = buffer.short.toInt())
            MOUSE_TOTAL -> if (packet.size >= 13) {
                val seq = buffer.int.toLong() and 0xFFFFFFFFL
                val x = buffer.int
                val y = buffer.int
                if (seq > moveSeq) {
                    moveSeq = seq
                    mouse(dx = x - movedX, dy = y - movedY)
                    movedX = x
                    movedY = y
                }
            }
            MOUSE_BUTTON -> if (packet.size >= 3) {
                val bit = when (buffer.get().toInt()) { 1 -> 1; 2 -> 2; 3 -> 4; else -> return }
                buttons = if (buffer.get().toInt() == 1) buttons or bit else buttons and bit.inv()
                mouse()
            }
            MOUSE_SCROLL -> if (packet.size >= 5) {
                val horizontal = buffer.short.toInt()
                val vertical = buffer.short.toInt()
                mouse(wheel = vertical, pan = horizontal)
            }
            KEY_EVENT -> if (packet.size >= 5) {
                val usage = buffer.short.toInt() and 0xFFFF
                modifiers = buffer.get().toInt() and 0xFF
                val down = buffer.get().toInt() == 1
                // Modifier keys travel in the modifier byte; the key array holds the rest, at most six.
                if (usage in 1..0xDF) {
                    if (down) { if (keys.size < 6) keys += usage } else keys -= usage
                }
                keyboard()
            }
        }
    }

    /** Lets go of every key and button, then removes the device. */
    @Synchronized
    fun close() {
        moveSeq = 0; movedX = 0; movedY = 0
        val device = device ?: return
        if (keys.isNotEmpty() || modifiers != 0) { keys.clear(); modifiers = 0; keyboard() }
        if (buttons != 0) { buttons = 0; mouse() }
        runCatching { device.write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(UHID_DESTROY).array()) }
        runCatching { device.close() }
        this.device = null
    }

    private fun mouse(dx: Int = 0, dy: Int = 0, wheel: Int = 0, pan: Int = 0) {
        // Large moves are split so each report stays inside the 16-bit range; wheel steps are 8-bit.
        var restX = dx; var restY = dy; var restWheel = wheel; var restPan = pan
        do {
            val x = restX.coerceIn(-32767, 32767); val y = restY.coerceIn(-32767, 32767)
            val w = restWheel.coerceIn(-127, 127); val p = restPan.coerceIn(-127, 127)
            restX -= x; restY -= y; restWheel -= w; restPan -= p
            input(byteArrayOf(MOUSE_REPORT, buttons.toByte(), x.toByte(), (x shr 8).toByte(), y.toByte(), (y shr 8).toByte(), w.toByte(), p.toByte()))
        } while (restX != 0 || restY != 0 || restWheel != 0 || restPan != 0)
    }

    private fun keyboard() {
        val report = ByteArray(9)
        report[0] = KEYBOARD_REPORT
        report[1] = modifiers.toByte()
        keys.forEachIndexed { index, usage -> report[3 + index] = usage.toByte() }
        input(report)
    }

    private fun input(report: ByteArray) {
        val event = ByteBuffer.allocate(4 + 2 + report.size).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(UHID_INPUT2).putShort(report.size.toShort()).put(report)
        open().write(event.array())
    }

    private fun open(): RandomAccessFile {
        device?.let { return it }
        val file = RandomAccessFile("/dev/uhid", "rw")
        val event = ByteBuffer.allocate(280 + DESCRIPTOR.size).order(ByteOrder.LITTLE_ENDIAN)
        event.putInt(UHID_CREATE2)
        event.put("LiteBridge Mac input".toByteArray().copyOf(128))
        event.put(ByteArray(64)) // phys
        event.put(ByteArray(64)) // uniq
        event.putShort(DESCRIPTOR.size.toShort())
        event.putShort(BUS_USB)
        event.putInt(0x1209) // vendor: pid.codes open-source range
        event.putInt(0x4C42) // product
        event.putInt(1) // version
        event.putInt(0) // country
        event.put(DESCRIPTOR)
        file.write(event.array())
        // The kernel queues start/open/output events for us; drain them so its small queue never fills.
        thread(isDaemon = true, name = "uhid-drain") {
            val sink = ByteArray(4380)
            runCatching { while (true) if (file.read(sink) < 0) break }
        }
        device = file
        return file
    }

    companion object {
        const val MOUSE_MOVE = 0x01
        const val MOUSE_BUTTON = 0x02
        const val MOUSE_SCROLL = 0x03
        const val KEY_EVENT = 0x04
        const val MOUSE_TOTAL = 0x11
        const val PROBE = 0x7F

        private const val UHID_DESTROY = 1
        private const val UHID_CREATE2 = 11
        private const val UHID_INPUT2 = 12
        private const val BUS_USB: Short = 0x03
        private const val KEYBOARD_REPORT: Byte = 1
        private const val MOUSE_REPORT: Byte = 2

        /** Report 1: boot-style keyboard. Report 2: 5-button mouse, 16-bit X/Y, wheel and horizontal pan. */
        private val DESCRIPTOR = intArrayOf(
            0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x85, 0x01,
            0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
            0x95, 0x01, 0x75, 0x08, 0x81, 0x01,
            0x95, 0x06, 0x75, 0x08, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x05, 0x07, 0x19, 0x00, 0x2A, 0xFF, 0x00, 0x81, 0x00,
            0xC0,
            0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x85, 0x02, 0x09, 0x01, 0xA1, 0x00,
            0x05, 0x09, 0x19, 0x01, 0x29, 0x05, 0x15, 0x00, 0x25, 0x01, 0x95, 0x05, 0x75, 0x01, 0x81, 0x02,
            0x95, 0x01, 0x75, 0x03, 0x81, 0x01,
            0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x16, 0x01, 0x80, 0x26, 0xFF, 0x7F, 0x75, 0x10, 0x95, 0x02, 0x81, 0x06,
            0x09, 0x38, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x06,
            0x05, 0x0C, 0x0A, 0x38, 0x02, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x06,
            0xC0, 0xC0,
        ).map { it.toByte() }.toByteArray()
    }
}
