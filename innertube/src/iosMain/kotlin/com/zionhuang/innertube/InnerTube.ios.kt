// CrossTune : la partie iOS d'InnerTube.kt. Le moteur Darwin passe par NSURLSession, qui gère
// lui-même ses connexions et le choix IPv4 / IPv6 : la politique d'adresses n'a pas d'effet ici.
package com.zionhuang.innertube

import com.zionhuang.innertube.models.YouTubeLocale
import io.ktor.client.HttpClient
import io.ktor.client.HttpClientConfig
import io.ktor.client.engine.ProxyConfig
import io.ktor.client.engine.darwin.Darwin
import platform.Foundation.NSLocale
import platform.Foundation.countryCode
import platform.Foundation.currentLocale
import platform.Foundation.languageCode

internal actual fun systemLocale(): YouTubeLocale {
    val locale = NSLocale.currentLocale
    val language = locale.languageCode
    val country = locale.countryCode
    // Comme Locale.toLanguageTag() sur Android : « fr-CA », ou « fr » sans région.
    val tag = if (country != null) "$language-$country" else language
    return youTubeLocaleOf(language, tag, country)
}

internal actual fun forgetPlatformIdleConnections() {}

internal actual fun platformHttpClient(
    proxy: ProxyConfig?,
    policy: AddressPolicy?,
    fresh: Boolean,
    common: HttpClientConfig<*>.() -> Unit,
): HttpClient = HttpClient(Darwin) {
    common()
    if (proxy != null) {
        engine {
            this.proxy = proxy
        }
    }
}

/** Sur iOS, NewPipe n'existe pas : ce dossier ne sert à rien, il n'est là que pour compiler. */
actual class PlatformFile(val path: String)
