package com.litebridge.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdatesTest {
    private val latest = """
        {"tag_name":"v0.4.0","body":"notes","assets":[
          {"name":"LiteBridge-0.4.0.dmg","browser_download_url":"https://github.com/hongmono/lite-bridge/releases/download/v0.4.0/LiteBridge-0.4.0.dmg","size":20},
          {"name":"LiteBridge-0.4.0.apk","browser_download_url":"https://github.com/hongmono/lite-bridge/releases/download/v0.4.0/LiteBridge-0.4.0.apk","size":10}]}
    """.trimIndent()

    @Test fun versionsCompareByNumber() {
        assertTrue(Updates.isNewer("0.10.0", "0.9.9"))
        assertTrue(Updates.isNewer("v0.4.0", "0.3.1"))
        assertFalse(Updates.isNewer("0.3", "0.3.0"))
        assertFalse(Updates.isNewer("dev", "0.3.1"))
    }

    @Test fun newerReleasePicksTheApk() {
        val update = Updates.newer(latest, "0.3.1")!!
        assertEquals("0.4.0", update.version)
        assertEquals(10L, update.size)
        assertTrue(update.url.endsWith("LiteBridge-0.4.0.apk"))
    }

    @Test fun sameVersionIsNoUpdate() = assertNull(Updates.newer(latest, "0.4.0"))

    @Test fun downloadsOnlyFromGitHub() =
        assertNull(Updates.newer(latest.replace("https://github.com/hongmono/lite-bridge/releases/download", "https://evil.example"), "0.3.1"))

    @Test fun summaryIsPlainFirstLine() = assertEquals(
        "새 기능. 설치는 README에 있습니다.",
        Updates.Update("1", "\n**새 기능.** 설치는 [README](https://x/y)에 있습니다.\n둘째", "", 0).summary,
    )
}
