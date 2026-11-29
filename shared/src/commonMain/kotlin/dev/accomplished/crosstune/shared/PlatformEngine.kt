package dev.accomplished.crosstune.shared

import io.ktor.client.engine.HttpClientEngineConfig
import io.ktor.client.engine.HttpClientEngineFactory

/**
 * Le moteur HTTP de la plateforme courante, comme dans lrclib : `expect` ici, `actual` dans
 * jvmMain (OkHttp) et iosMain (Darwin, c'est-à-dire NSURLSession d'Apple).
 */
internal expect fun platformEngine(): HttpClientEngineFactory<HttpClientEngineConfig>
