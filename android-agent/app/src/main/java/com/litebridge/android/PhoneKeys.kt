package com.litebridge.android

import android.os.SystemClock
import android.view.InputDevice
import android.view.InputEvent
import android.view.KeyCharacterMap
import android.view.KeyEvent

/**
 * Presses Android keys a keyboard does not have (Home, Back, Recents, volume). Runs in the Shizuku
 * shell process, whose user may inject input. The input manager's injectInputEvent is hidden, so it
 * is found by reflection: InputManagerGlobal from Android 14, InputManager before.
 */
object PhoneKeys {
    private val inject: ((InputEvent) -> Boolean)? by lazy {
        runCatching {
            val manager = runCatching { Class.forName("android.hardware.input.InputManagerGlobal").getMethod("getInstance").invoke(null) }
                .getOrElse { Class.forName("android.hardware.input.InputManager").getMethod("getInstance").invoke(null) }!!
            val method = manager.javaClass.getMethod("injectInputEvent", InputEvent::class.java, Int::class.javaPrimitiveType)
            val fn: (InputEvent) -> Boolean = { event -> method.invoke(manager, event, INJECT_ASYNC) as Boolean }
            fn
        }.getOrNull()
    }

    fun press(keyCode: Int) {
        val inject = inject
        val now = SystemClock.uptimeMillis()
        val injected = inject != null && listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP).all { action ->
            inject(KeyEvent(now, now, action, keyCode, 0, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD))
        }
        if (!injected) ProcessBuilder("input", "keyevent", keyCode.toString()).start().waitFor()
    }

    private const val INJECT_ASYNC = 0
}
