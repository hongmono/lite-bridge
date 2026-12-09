package com.litebridge.android;

import com.litebridge.android.IClipCallback;

/** Runs in a Shizuku user service as the shell user, which may read the clipboard in the background. */
interface IClipWatcher {
    /** Shizuku calls this transaction code to end the service. */
    void destroy() = 16777114;

    void watch(IClipCallback callback) = 1;

    /**
     * Turns on notification access for the listener and lets it read OTP notifications that
     * Android 15+ hides. Returns an empty string on success, otherwise what failed.
     */
    String grantNotificationAccess(String packageName, String listener) = 2;

    /** One binary input packet from the controlling device (docs/protocol.md). */
    oneway void input(in byte[] packet) = 3;

    /** Releases every key and button and removes the virtual input device. */
    oneway void endInput() = 4;
}
