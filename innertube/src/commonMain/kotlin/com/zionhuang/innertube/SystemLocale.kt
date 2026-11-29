package com.zionhuang.innertube

import com.zionhuang.innertube.models.YouTubeLocale

// CrossTune : le choix de la langue et de la région envoyées à YouTube, repris d'InterTune
// (app/…/App.kt, onCreate, et les clés de LanguageCodeToName et CountryCodeToName dans
// app/…/constants/PreferenceKeys.kt). Dans InterTune, l'app faisait ce choix au démarrage ; ici il
// est fait par systemLocale(), sur la JVM comme sur iOS.
//
// Pourquoi : YouTube refuse (400, « Request contains an invalid argument ») une langue qu'il ne
// connaît pas, « en-CA » par exemple, alors qu'il accepte « en » et « fr-CA ».

/** Les langues (hl) que YouTube Music accepte. */
internal val YOUTUBE_LANGUAGES = setOf(
    "af", "az", "id", "ms", "ca", "cs", "da", "de", "et", "en-GB", "en", "es", "eu", "fil", "fr",
    "fr-CA", "gl", "hr", "zu", "is", "it", "sw", "lt", "hu", "nl", "no", "or", "uz", "pl", "pt-PT",
    "pt", "ro", "sq", "sk", "sl", "fi", "sv", "bo", "vi", "tr", "bg", "ky", "kk", "mk", "mn", "ru",
    "sr", "uk", "el", "hy", "iw", "ur", "ar", "fa", "ne", "mr", "hi", "bn", "pa", "gu", "ta", "te",
    "kn", "ml", "si", "th", "lo", "my", "ka", "am", "km", "zh-CN", "zh-TW", "zh-HK", "ja", "ko",
)

/** Les régions (gl) que YouTube Music accepte. */
internal val YOUTUBE_COUNTRIES = setOf(
    "DZ", "AR", "AU", "AT", "AZ", "BH", "BD", "BY", "BE", "BO", "BA", "BR", "BG", "KH", "CA", "CL",
    "HK", "CO", "CR", "HR", "CY", "CZ", "DK", "DO", "EC", "EG", "SV", "EE", "FI", "FR", "GE", "DE",
    "GH", "GR", "GT", "HN", "HU", "IS", "IN", "ID", "IQ", "IE", "IL", "IT", "JM", "JP", "JO", "KZ",
    "KE", "KR", "KW", "LA", "LV", "LB", "LY", "LI", "LT", "LU", "MK", "MY", "MT", "MX", "ME", "MA",
    "NP", "NL", "NZ", "NI", "NG", "NO", "OM", "PK", "PA", "PG", "PY", "PE", "PH", "PL", "PT", "PR",
    "QA", "RO", "RU", "SA", "SN", "RS", "SG", "SK", "SI", "ZA", "ES", "LK", "SE", "CH", "TW", "TZ",
    "TH", "TN", "TR", "UG", "UA", "AE", "GB", "US", "UY", "VE", "VN", "YE", "ZW",
)

/**
 * Comme InterTune : la langue seule si YouTube la connaît (« fr »), sinon la langue et la région
 * (« zh-TW »), sinon l'anglais ; la région si YouTube la connaît, sinon les États-Unis.
 *
 * @param language le code de langue du système (« fr », « en », « zh »).
 * @param languageTag la langue et la région (« fr-CA », « zh-Hant-TW »).
 * @param country le code de région du système (« CA »), ou null.
 */
internal fun youTubeLocaleOf(language: String, languageTag: String, country: String?): YouTubeLocale {
    val tag = languageTag.replace("-Hant", "") // zh-Hant-TW → zh-TW
    return YouTubeLocale(
        gl = country?.takeIf { it in YOUTUBE_COUNTRIES } ?: "US",
        hl = language.takeIf { it in YOUTUBE_LANGUAGES }
            ?: tag.takeIf { it in YOUTUBE_LANGUAGES }
            ?: "en",
    )
}
