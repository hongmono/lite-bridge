package com.litebridge.android

import android.os.SystemClock
import java.nio.ByteBuffer

/**
 * How evenly mouse movement reaches this phone while it is controlled. The controller sends movement
 * every 8 ms; a longer gap while the mouse keeps moving is the network holding packets back.
 * Reported to the controller after each probe echo, so it can be measured without a cable.
 */
class Arrivals {
    private var last = 0L
    private var count = 0
    private var over30 = 0
    private var over60 = 0
    private var over100 = 0
    private var longest = 0L

    @Synchronized
    fun reset() {
        last = 0; count = 0; over30 = 0; over60 = 0; over100 = 0; longest = 0
    }

    @Synchronized
    fun moved() {
        val now = SystemClock.elapsedRealtime()
        val gap = now - last
        last = now
        count++
        // Longer gaps are the user resting the mouse, not the network.
        if (gap > PAUSE_MS || count == 1) return
        if (gap > 30) over30++
        if (gap > 60) over60++
        if (gap > 100) over100++
        if (gap > longest) longest = gap
    }

    /** Kind 0x7E, moves UInt32, gaps over 30/60/100 ms UInt16 each, longest gap UInt16 (ms). */
    @Synchronized
    fun report(): ByteArray = ByteBuffer.allocate(13).put(0x7E.toByte()).putInt(count)
        .putShort(over30.toShort()).putShort(over60.toShort()).putShort(over100.toShort()).putShort(longest.toInt().toShort())
        .array()

    private companion object {
        const val PAUSE_MS = 500
    }
}
