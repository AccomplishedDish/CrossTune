package dev.accomplished.crosstune.shared

import io.ktor.client.engine.HttpClientEngineConfig
import io.ktor.client.engine.HttpClientEngineFactory
import io.ktor.client.engine.okhttp.OkHttp

/** Sur la JVM : la version de Java, par exemple « JVM 21.0.13 ». */
internal actual fun platformName(): String = "JVM ${System.getProperty("java.version")}"

/** Sur la JVM : OkHttp. */
internal actual fun platformEngine(): HttpClientEngineFactory<HttpClientEngineConfig> = OkHttp

/** Sur la JVM : OkHttp n'a pas de stockage de cookies tant qu'on ne lui en donne pas. */
internal actual fun cookielessHttpClient(
    block: io.ktor.client.HttpClientConfig<*>.() -> Unit,
): io.ktor.client.HttpClient = io.ktor.client.HttpClient(OkHttp) { block() }
