package com.dd3boh.lrclib

import io.ktor.client.engine.HttpClientEngineConfig
import io.ktor.client.engine.HttpClientEngineFactory

/**
 * Le moteur HTTP de la plateforme courante.
 *
 * `expect` déclare une fonction sans la définir : chaque plateforme fournit sa version `actual`,
 * dans jvmMain (OkHttp) et dans iosMain (Darwin, c'est-à-dire NSURLSession d'Apple). Le code
 * commun l'appelle sans savoir sur quelle plateforme il tourne.
 */
internal expect fun platformEngine(): HttpClientEngineFactory<HttpClientEngineConfig>
