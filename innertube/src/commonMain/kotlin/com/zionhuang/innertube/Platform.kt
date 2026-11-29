// CrossTune : ce que le code commun d'innertube demande à chaque plateforme (expect / actual).
// Les réponses sont dans InnerTube.jvm.kt (OkHttp, NewPipe…) et InnerTube.ios.kt (Darwin).
package com.zionhuang.innertube

import com.zionhuang.innertube.models.YouTubeLocale
import io.ktor.client.HttpClient
import io.ktor.client.HttpClientConfig
import io.ktor.client.engine.HttpClientEngine
import io.ktor.client.engine.ProxyConfig

/** La région et la langue du système, comme InterTune les lisait avec java.util.Locale. */
internal expect fun systemLocale(): YouTubeLocale

/**
 * Un client HTTP avec le moteur de la plateforme et ses réglages propres (pool de connexions,
 * proxy, famille d'adresses), puis la configuration commune [common].
 */
internal expect fun platformHttpClient(
    proxy: ProxyConfig?,
    policy: AddressPolicy?,
    fresh: Boolean,
    common: HttpClientConfig<*>.() -> Unit,
): HttpClient

/** Le moteur des tests quand il y en a un ([InnerTube.testEngine]), sinon celui de la plateforme. */
internal fun httpClientFor(
    testEngine: HttpClientEngine?,
    proxy: ProxyConfig?,
    policy: AddressPolicy?,
    fresh: Boolean,
    common: HttpClientConfig<*>.() -> Unit,
): HttpClient =
    if (testEngine != null) HttpClient(testEngine, common)
    else platformHttpClient(proxy, policy, fresh, common)

/** Ferme les connexions gardées au repos, quand la plateforme en garde (OkHttp). */
internal expect fun forgetPlatformIdleConnections()

/**
 * Un dossier de la plateforme : java.io.File sur la JVM. Seulement pour YouTube.newPipeCacheDir,
 * que lit NewPipe (JVM seulement).
 */
expect class PlatformFile

/**
 * @Synchronized de la JVM, pour le code commun (PlayerAnswers.kt) : sur la JVM c'est
 * kotlin.jvm.Synchronized (typealias dans InnerTube.jvm.kt) ; ailleurs, l'annotation n'a pas
 * d'effet. PlayerAnswers ne sert qu'au SABR, qui n'est pas porté sur iOS (CLAUDE.md, « Hors MVP »).
 */
@OptIn(ExperimentalMultiplatform::class)
@OptionalExpectation
@Target(AnnotationTarget.FUNCTION)
expect annotation class Synchronized()
