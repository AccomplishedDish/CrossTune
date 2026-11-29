package com.zionhuang.innertube

import com.zionhuang.innertube.models.YouTubeLocale
import kotlin.test.Test
import kotlin.test.assertEquals

// CrossTune : la langue envoyée à YouTube. « en-CA » donnait une erreur 400 sur le simulateur.
class SystemLocaleTest {
    @Test
    fun theLanguageAloneComesFirst() {
        assertEquals(YouTubeLocale(gl = "CA", hl = "en"), youTubeLocaleOf("en", "en-CA", "CA"))
        assertEquals(YouTubeLocale(gl = "CA", hl = "fr"), youTubeLocaleOf("fr", "fr-CA", "CA"))
    }

    @Test
    fun aTagIsUsedWhenTheLanguageAloneIsUnknown() {
        assertEquals(YouTubeLocale(gl = "TW", hl = "zh-TW"), youTubeLocaleOf("zh", "zh-Hant-TW", "TW"))
    }

    @Test
    fun unknownValuesFallBackToEnglishAndTheUnitedStates() {
        assertEquals(YouTubeLocale(gl = "US", hl = "en"), youTubeLocaleOf("xx", "xx-AQ", "AQ"))
        assertEquals(YouTubeLocale(gl = "US", hl = "en"), youTubeLocaleOf("xx", "xx", null))
    }
}
