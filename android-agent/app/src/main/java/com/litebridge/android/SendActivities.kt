package com.litebridge.android

import android.app.Activity
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.util.Log
import android.service.quicksettings.TileService
import android.widget.Toast

/** Share-sheet target "Mac으로 보내기": text goes as a clip, files and images upload through the hub. */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uris = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java))
            Intent.ACTION_SEND_MULTIPLE -> intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
            else -> emptyList()
        }
        if (uris.isEmpty()) {
            sendToMac(this, intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString())
            return finish()
        }
        // The read grant ends with this activity, so copy before finishing.
        Thread {
            val result = runCatching { ClipFiles.prepare(this, uris) }
                .onFailure { Log.w("LiteBridge", "could not read the shared files", it) }
            runOnUiThread {
                val message = result.fold(
                    onSuccess = { prepared ->
                        if (prepared == null) "보낼 파일을 읽지 못했습니다"
                        else "${prepared.file.name} 보내는 중".also { BridgeService.sendFile(this, prepared) }
                    },
                    onFailure = { it.message ?: "파일을 읽지 못했습니다" },
                )
                Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
                finish()
            }
        }.start()
    }
}

/**
 * Android only lets the focused app read the clipboard, so the Quick Settings tile opens this
 * invisible activity, reads the clipboard once the window has focus, and closes.
 */
class SendClipboardActivity : Activity() {
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || isFinishing) return
        val clip = getSystemService(ClipboardManager::class.java).primaryClip
        val text = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(this)?.toString()
        sendToMac(this, text)
        finish()
    }
}

class SendClipboardTile : TileService() {
    override fun onClick() {
        val intent = Intent(this, SendClipboardActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivityAndCollapse(android.app.PendingIntent.getActivity(this, 0, intent, android.app.PendingIntent.FLAG_IMMUTABLE))
    }
}

private fun sendToMac(activity: Activity, text: String?) {
    val message = when {
        text.isNullOrEmpty() -> "보낼 텍스트가 없습니다"
        text.toByteArray().size > BridgeService.MAX_TEXT_BYTES -> "텍스트가 256KB를 넘습니다"
        else -> {
            BridgeService.send(activity, BridgeService.clipText(text))
            "Mac으로 보냈습니다"
        }
    }
    Toast.makeText(activity, message, Toast.LENGTH_SHORT).show()
}
