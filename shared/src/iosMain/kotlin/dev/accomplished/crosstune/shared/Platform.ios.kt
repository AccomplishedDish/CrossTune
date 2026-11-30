package dev.accomplished.crosstune.shared

import io.ktor.client.engine.HttpClientEngineConfig
import io.ktor.client.engine.HttpClientEngineFactory
import io.ktor.client.engine.darwin.Darwin
import platform.UIKit.UIDevice

/**
 * Sur iOS : le nom et la version du système, par exemple « iOS 18.0 ».
 *
 * `platform.UIKit.UIDevice` est la classe UIKit d'Apple : Kotlin/Native donne accès directement
 * aux API d'Apple (Objective-C) depuis iosMain, sans rien écrire en Swift.
 */
internal actual fun platformName(): String =
    UIDevice.currentDevice.let { "${it.systemName} ${it.systemVersion}" }

/** Sur iOS : Darwin, qui passe par NSURLSession, la pile réseau d'Apple. */
internal actual fun platformEngine(): HttpClientEngineFactory<HttpClientEngineConfig> = Darwin

/**
 * Sur iOS : Darwin (NSURLSession) avec une session « éphémère », sans stockage de cookies. Par
 * défaut, NSURLSession range les cookies reçus dans le stockage partagé de l'app.
 */
internal actual fun cookielessHttpClient(
    block: io.ktor.client.HttpClientConfig<*>.() -> Unit,
): io.ktor.client.HttpClient = io.ktor.client.HttpClient(Darwin) {
    engine {
        configureSession {
            setHTTPCookieStorage(null)
            setHTTPShouldSetCookies(false)
            setHTTPCookieAcceptPolicy(platform.Foundation.NSHTTPCookieAcceptPolicy.NSHTTPCookieAcceptPolicyNever)
        }
    }
    block()
}
