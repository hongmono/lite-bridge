package com.litebridge.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class OtpExtractorTest {
    private fun extract(text: String) = OtpExtractor.extract(text)

    @Test fun keywordBeforeCode() {
        assertEquals("482910", extract("[Web발신]\n[네이버] 인증번호 [482910]를 입력해주세요."))
        assertEquals("1234", extract("카카오톡 인증번호는 1234 입니다."))
        assertEquals("773311", extract("Your verification code is 773311"))
        assertEquals("55667788", extract("OTP: 55667788"))
        assertEquals("0912", extract("본인확인 승인번호 0912"))
    }

    @Test fun codeBeforeKeyword() {
        assertEquals("123456", extract("G-123456 is your Google verification code."))
        assertEquals("8812", extract("8812 is your one-time password"))
    }

    @Test fun ignoresMessagesWithoutAKeyword() {
        assertNull(extract("[국민카드] 12/09 14:30 50,000원 승인"))
        assertNull(extract("배송 예정 운송장 482910"))
    }

    @Test fun ignoresCodesOutsideFourToEightDigits() {
        assertNull(extract("인증번호 123"))
        assertNull(extract("인증번호 123456789"))
    }

    @Test fun skipsDatesPhoneNumbersAndAmountsNearTheKeyword() {
        assertEquals("834512", extract("인증번호 발송 2026-12-09 14:30, 번호 834512"))
        assertEquals("4021", extract("인증번호 문의 010-1234-5678 / 코드 4021"))
        assertEquals("9921", extract("결제 인증 10,000원 결제 확인코드 9921"))
    }

    @Test fun keywordFarFromCodeDoesNotMatch() {
        assertNull(extract("인증번호 안내입니다. 아래의 내용을 꼭 확인하시고 고객센터로 연락해 주시기 바랍니다 감사합니다 482910"))
    }
}
