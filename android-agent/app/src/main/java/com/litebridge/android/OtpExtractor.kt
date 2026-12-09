package com.litebridge.android

/**
 * Finds a 4-8 digit verification code next to a verification keyword. The pattern is the one
 * the Tasker OTP profile used: the keyword and the code may be at most 40 non-digit characters
 * apart, in either order. Dates, phone numbers, amounts and times are masked first so they can
 * neither be taken as the code nor block the real code behind them.
 */
object OtpExtractor {
    private const val KEYWORD =
        "(?:(?:인증|확인|보안|일회용|승인)\\s*(?:번호|코드)|OTP|(?:verification|security|one[- ]time)\\s*(?:code|password)|passcode)"
    private const val CODE = "(?<![0-9])[0-9]{4,8}(?![0-9])"
    private val pattern = Regex(
        "$KEYWORD\\D{0,40}$CODE|$CODE\\D{0,40}(?:$KEYWORD|인증)",
        RegexOption.IGNORE_CASE,
    )
    private val code = Regex(CODE)
    private val noise = listOf(
        Regex("(?<![0-9])\\d{4}[-./]\\d{1,2}[-./]\\d{1,2}(?![0-9])"),
        Regex("(?<![0-9])0\\d{1,2}[-. ]\\d{3,4}[-. ]\\d{4}(?![0-9])"),
        Regex("\\d{1,3}(?:,\\d{3})+(?:\\s*원)?|\\d+\\s*원"),
        Regex("(?<![0-9])\\d{1,2}:\\d{2}(?![0-9])"),
        Regex("(?<![0-9])\\d{1,2}/\\d{1,2}(?![0-9])"),
    )

    fun extract(text: String): String? {
        var masked = text
        for (regex in noise) masked = regex.replace(masked) { "#".repeat(it.value.length) }
        val match = pattern.find(masked) ?: return null
        return code.find(match.value)?.value
    }
}
