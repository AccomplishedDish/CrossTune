// CrossTune : la partie JVM d'InnerTube.kt. Le moteur OkHttp et ses réglages sont repris tels
// quels d'InterTune (InnerTube.createClient), avec leurs commentaires.
package com.zionhuang.innertube

import com.zionhuang.innertube.models.YouTubeLocale
import io.ktor.client.HttpClient
import io.ktor.client.HttpClientConfig
import io.ktor.client.engine.ProxyConfig
import io.ktor.client.engine.okhttp.OkHttp
import java.util.Locale

internal actual fun systemLocale(): YouTubeLocale {
    val locale = Locale.getDefault()
    return youTubeLocaleOf(locale.language, locale.toLanguageTag(), locale.country)
}

/**
 * The pool every client but the fresh ones keeps its connections in, one for all of them so
 * that they can be let go of at once: see [InnerTube.forgetIdleConnections]. A connection is kept
 * for one family only, since the family's lookup is part of what it is kept under.
 */
private val sharedPool = okhttp3.ConnectionPool(5, 5, java.util.concurrent.TimeUnit.SECONDS)

internal actual fun forgetPlatformIdleConnections() {
    runCatching { sharedPool.evictAll() }
}

internal actual fun platformHttpClient(
    proxy: ProxyConfig?,
    policy: AddressPolicy?,
    fresh: Boolean,
    common: HttpClientConfig<*>.() -> Unit,
): HttpClient = HttpClient(OkHttp) {
    common()

    // A connection left idle is not used again after a few seconds. One the network dropped
    // without a word took the next request and never answered, so a song waited the whole
    // timeout and then failed with "unexpected error" (his phone, 20 Oct 2026); a new
    // connection answered at once.
    engine {
        config {
            // A fresh client keeps nothing: each request on a connection of its own.
            if (fresh) connectionPool(okhttp3.ConnectionPool(0, 1, java.util.concurrent.TimeUnit.SECONDS))
            else connectionPool(sharedPool)
            // An HTTP/2 connection that stopped answering is found by OkHttp itself, and failed,
            // rather than handed every request multiplexed onto it.
            if (!fresh) pingInterval(10, java.util.concurrent.TimeUnit.SECONDS)
        }
    }

    if (proxy != null) {
        engine {
            this.proxy = proxy
        }
    } else if (policy != null) {
        engine {
            config(keepToFamily(policy))
        }
    }
}

actual typealias PlatformFile = java.io.File

actual typealias Synchronized = kotlin.jvm.Synchronized
