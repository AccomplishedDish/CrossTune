package dev.accomplished.crosstune.shared

import io.ktor.client.engine.HttpClientEngineConfig
import io.ktor.client.engine.HttpClientEngineFactory

/**
 * Le moteur HTTP de la plateforme courante, comme dans lrclib : `expect` ici, `actual` dans
 * jvmMain (OkHttp) et iosMain (Darwin, c'est-à-dire NSURLSession d'Apple).
 */
internal expect fun platformEngine(): HttpClientEngineFactory<HttpClientEngineConfig>

/**
 * Un client HTTP qui n'envoie ni ne garde aucun cookie : celui du client web et de BotGuard (étape
 * 10). Ses requêtes à youtube.com ne laissent rien derrière elles sur l'appareil.
 */
internal expect fun cookielessHttpClient(
    block: io.ktor.client.HttpClientConfig<*>.() -> Unit = {},
): io.ktor.client.HttpClient
