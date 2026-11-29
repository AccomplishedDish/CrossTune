package com.dd3boh.lrclib

import io.ktor.client.engine.HttpClientEngineConfig
import io.ktor.client.engine.HttpClientEngineFactory
import io.ktor.client.engine.okhttp.OkHttp

/** Sur la JVM : OkHttp, le moteur qu'utilisait déjà InterTune. */
internal actual fun platformEngine(): HttpClientEngineFactory<HttpClientEngineConfig> = OkHttp
