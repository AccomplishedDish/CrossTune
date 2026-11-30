package dev.accomplished.crosstune.shared

import com.metrolist.innertubex.InnerTube
import com.metrolist.innertubex.InnerTubeLogger
import com.metrolist.innertubex.cipher.YouTubeCipherService
import com.metrolist.innertubex.extraction.AudioQuality
import com.metrolist.innertubex.extraction.ContentHints
import com.metrolist.innertubex.extraction.InnerTubeExtractor
import com.metrolist.innertubex.extraction.PoTokenResult
import com.metrolist.innertubex.extraction.TokenProvider
import com.metrolist.innertubex.extraction.TokenProviderCapabilities
import com.metrolist.innertubex.extraction.YtConfigParserImpl
import com.metrolist.innertubex.extraction.strategy.PoTokenProviderKind
import io.ktor.client.HttpClient
import io.ktor.client.engine.okhttp.OkHttp
import io.ktor.serialization.kotlinx.json.json
import kotlinx.coroutines.runBlocking
import java.io.File
import kotlin.test.Test

/**
 * Sonde réseau du client web, sur la JVM : ignorée sauf si WEB_PROBE=1.
 *
 *     WEB_PROBE=1 WEB_OUT=/un/dossier ./gradlew :shared:jvmTest --tests "*WebClientProbe*" -i
 *
 * La JVM n'a pas de WebView, donc pas de vrai PoToken : la sonde donne à innertubex un jeton
 * factice (WEB_FAKE_POT, sinon « AAAA »), ou le vrai jeton passé par WEB_POT (fabriqué ailleurs).
 * Elle montre la réponse player de WEB_REMIX (enregistrée dans WEB_OUT pour les tests, à nettoyer
 * avant de la versionner), le déchiffrement par QuickJS, et écrit l'adresse obtenue et ses
 * en-têtes dans `<videoId>.web.txt`, pour essayer de la télécharger avec curl.
 */
class WebClientProbe {
    @Test
    fun probe() = runBlocking {
        if (System.getenv("WEB_PROBE") != "1") return@runBlocking
        val out = File(System.getenv("WEB_OUT") ?: "build/web-probe").apply { mkdirs() }
        val ids = (System.getenv("WEB_IDS") ?: "gAjR4_CbPpQ").split(",")
        val http = HttpClient(OkHttp) {
            install(io.ktor.client.plugins.contentnegotiation.ContentNegotiation) {
                json(kotlinx.serialization.json.Json { ignoreUnknownKeys = true })
            }
            followRedirects = false
            engine {
                addInterceptor { chain ->
                    val response = chain.proceed(chain.request())
                    val url = chain.request().url
                    if (url.encodedPath.endsWith("/player")) {
                        File(out, "player-${System.nanoTime()}.json").writeText(response.peekBody(10_000_000).string())
                    }
                    println("HTTP ${response.code} ${chain.request().method} ${url.host}${url.encodedPath}")
                    response
                }
            }
        }
        val logger = InnerTubeLogger { println("innertubex ${it.level} ${it.tag}: ${it.message} ${it.details}") }
        val innerTube = InnerTube(http, logger = logger)
        val cipher = YouTubeCipherService(http, logger = logger)
        val pot = System.getenv("WEB_POT") ?: System.getenv("WEB_FAKE_POT") ?: "AAAA"
        val tokens = object : TokenProvider {
            override val capabilities = TokenProviderCapabilities(setOf(PoTokenProviderKind.WEB_BOTGUARD), usesWebView = true)
            override suspend fun getPoToken(videoId: String, visitorData: String, cookie: String?) =
                PoTokenResult(pot, pot, visitorData)
        }
        val extractor = InnerTubeExtractor(
            YtConfigParserImpl(http, innerTube, cipherService = cipher, logger = logger),
            cipher, innerTube, tokenProvider = tokens, logger = logger,
        )
        for (id in ids) {
            val started = System.currentTimeMillis()
            val stream = runCatching {
                extractor.extract(
                    id,
                    ContentHints(playbackClientOverrideId = WEB_CLIENT_ID).withStreamCapabilities(allowHls = false, allowSabr = false),
                    audioQuality = AudioQuality.MP4,
                )
            }
            println("[$id] ${System.currentTimeMillis() - started} ms : $stream ${stream.exceptionOrNull()?.cause}")
            stream.getOrNull()?.let { s ->
                File(out, "$id.web.txt").writeText(
                    buildString {
                        appendLine(s.audioUrl)
                        appendLine(s.contentLengthBytes)
                        appendLine(s.itag)
                        s.headers.forEach { (k, v) -> appendLine("$k: $v") }
                    }
                )
            }
        }
    }
}
