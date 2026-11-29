package com.dd3boh.lrclib

import io.ktor.client.engine.HttpClientEngineConfig
import io.ktor.client.engine.HttpClientEngineFactory
import io.ktor.client.engine.darwin.Darwin

/** Sur iOS : Darwin, qui passe par NSURLSession, la pile réseau d'Apple. */
internal actual fun platformEngine(): HttpClientEngineFactory<HttpClientEngineConfig> = Darwin
