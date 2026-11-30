package dev.accomplished.crosstune.shared

import com.metrolist.innertubex.InnerTube
import com.metrolist.innertubex.extraction.AudioQuality
import com.metrolist.innertubex.extraction.ContentHints
import com.metrolist.innertubex.extraction.ExtractionCipherService
import com.metrolist.innertubex.extraction.InnerTubeExtractor
import com.metrolist.innertubex.extraction.PlayerConfig
import com.metrolist.innertubex.extraction.PoTokenResult
import com.metrolist.innertubex.extraction.TokenProvider
import com.metrolist.innertubex.extraction.TokenProviderCapabilities
import com.metrolist.innertubex.extraction.YtConfigParser
import com.metrolist.innertubex.extraction.strategy.PoTokenProviderKind
import com.metrolist.innertubex.models.response.PlayerResponse.StreamingData.Format
import com.zionhuang.innertube.YouTube
import com.zionhuang.innertube.models.YouTubeClient
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.Url
import io.ktor.http.decodeURLQueryComponent
import io.ktor.http.headersOf
import io.ktor.serialization.kotlinx.json.json
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

// Le client web (WebClient.kt) et sa place dans la chaîne (Stream.kt), sans réseau.
//
// La réponse player de WEB_REMIX pour « Harder, Better, Faster, Stronger » a été enregistrée une
// fois (30 nov. 2026, sonde WebClientProbe) dans src/commonTest/resources/player/, puis nettoyée :
// seulement les formats audio, ni visitorData, ni suivi, ni publicités, et des adresses chiffrées
// factices (s, n et lsig inventés ; les vraies contiennent l'adresse IP de la machine).
// Elle passe par le vrai extracteur d'innertubex, branché sur un MockEngine ; le déchiffrement
// lui-même (QuickJS) est remplacé par une fausse fonction, il est testé dans innertubex.
class WebClientTest {
    private val recorded = fixture("player/web-remix-gAjR4_CbPpQ.json")
    private val playerUrl = "https://www.youtube.com/s/player/b485e332/player_es6.vflset/en_US/base.js"

    /** Les requêtes reçues par le faux serveur. */
    private val requests = mutableListOf<Url>()

    private val http = HttpClient(MockEngine) {
        install(ContentNegotiation) { json(Json { ignoreUnknownKeys = true }) }
        engine {
            addHandler { request ->
                requests += request.url
                if (request.url.encodedPath.endsWith("/player")) {
                    respond(recorded, HttpStatusCode.OK, headersOf(HttpHeaders.ContentType, "application/json"))
                } else {
                    respond("", HttpStatusCode.NotFound)
                }
            }
        }
    }

    /** La configuration de la page de lecture, sans la télécharger. */
    private val config = object : YtConfigParser {
        override suspend fun fetchConfig(videoId: String, useLoginCookies: Boolean) =
            PlayerConfig(playerUrl, 20420, "CgtFAKEVISITOR", "1.20260707.12.00")
    }

    /** Un faux déchiffrement : la signature est retournée, n devient « n-résolu ». */
    private val cipher = object : ExtractionCipherService {
        var calls = 0
        override suspend fun initialize() = Unit
        override suspend fun preloadPlayerCode(playerUrl: String) = Unit
        override suspend fun prewarmEjs() = Unit
        override suspend fun processFormats(playerUrl: String, formats: List<Format>): List<Format> {
            calls++
            return formats.map { format ->
                val fields = format.signatureCipher!!.split('&').associate {
                    it.substringBefore('=') to it.substringAfter("=").decodeURLQueryComponent()
                }
                val url = fields.getValue("url").replace(Regex("([?&])n=[^&]+"), "$1n=n-resolu") +
                    "&${fields.getValue("sp")}=${fields.getValue("s").reversed()}"
                format.copy(url = url, signatureCipher = null)
            }
        }
    }

    private val tokens = object : TokenProvider {
        var asked = 0
        override val capabilities = TokenProviderCapabilities(setOf(PoTokenProviderKind.WEB_BOTGUARD), usesWebView = true)
        override suspend fun getPoToken(videoId: String, visitorData: String, cookie: String?): PoTokenResult {
            asked++
            return PoTokenResult("JETON-VISITEUR", "JETON-VIDEO", visitorData)
        }
    }

    private val innerTube = InnerTube(http).also { it.visitorData = "CgtFAKEVISITOR" }
    private val extractor = InnerTubeExtractor(config, cipher, innerTube, tokenProvider = tokens)

    // En temps réel : runTest avance son horloge virtuelle d'un coup pendant que le MockEngine
    // répond sur un autre fil, et les délais d'innertubex (8 s) expireraient aussitôt.
    private suspend fun extract(videoId: String) = withContext(Dispatchers.Default.limitedParallelism(1)) {
        extractor.extract(
            videoId,
            ContentHints(playbackClientOverrideId = WEB_CLIENT_ID).withStreamCapabilities(allowHls = false, allowSabr = false),
            audioQuality = AudioQuality.MP4,
        )
    }

    @Test
    fun lExtracteurDInnertubexDonneLAdresseDechiffreeAvecLeJeton() = runTest {
        val stream = extract("gAjR4_CbPpQ")!!
        assertEquals(140, stream.itag)
        assertEquals("audio/mp4", stream.mimeType)
        assertEquals(3607779, stream.contentLengthBytes)
        assertEquals("WEB_REMIX", stream.clientName)
        val url = stream.audioUrl
        assertTrue("sig=ponmlkjihgfedcba041ERUTANGISEKAF" in url, url)
        assertTrue("n=n-resolu" in url, url)
        // Le jeton lié à la vidéo va sur l'adresse ; celui du visiteur, jamais.
        assertTrue("pot=JETON-VIDEO" in url, url)
        assertTrue("JETON-VISITEUR" !in url, url)
        assertTrue("cpn=" in url, url)
        // Les en-têtes de la page de YouTube Music.
        assertEquals("https://music.youtube.com", stream.headers["Origin"])
        assertTrue(stream.headers["User-Agent"]!!.startsWith("Mozilla/5.0"))
        assertEquals(1, cipher.calls)
        // Une seule requête player, à music.youtube.com.
        assertEquals(listOf("music.youtube.com"), requests.filter { it.encodedPath.endsWith("/player") }.map { it.host })
    }

    private fun webResolver(status: Int) = WebClientResolver(
        extract = { videoId, _ -> extract(videoId) },
        check = { status },
        timings = { WebClientTimings().apply { tokenMs = 12; decipherMs = 34 } },
    )

    @Test
    fun leResolveurWebVerifieLAdresse() = runTest {
        val stream = webResolver(206).resolve("gAjR4_CbPpQ", "CgtFAKEVISITOR")
        assertEquals("WEB_REMIX", stream.clientName)
        assertEquals(140, stream.itag)
        assertEquals(222_865, stream.durationMs)
        assertEquals(12, stream.tokenMs)
        assertEquals(34, stream.decipherMs)
        assertTrue(stream.steps.any { "HTTP 206" in it }, stream.steps.toString())
    }

    @Test
    fun uneAdresseCoupeeEstRefusee() = runTest {
        val refused = assertFailsWith<WebClientRefused> { webResolver(403).resolve("gAjR4_CbPpQ", "CgtFAKEVISITOR") }
        assertTrue("HTTP 403" in refused.reason, refused.reason)
    }

    // --- Place du client web dans la chaîne ---

    private val webStream = AudioStream(
        videoId = "gAjR4_CbPpQ", url = "https://web", headers = emptyMap(), itag = 140, mimeType = "audio/mp4",
        bitrate = 0, contentLength = 1, durationMs = 1, expiresAtEpochMs = Long.MAX_VALUE, clientName = WEB_CLIENT_ID,
    )
    private val asked = mutableListOf<String>()
    private val refused = YouTube.decodePlayerAnswer(
        """{"responseContext":{"visitorData":"CgtNEUF"},"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"bot"}}"""
    )
    private val visionos = YouTube.decodePlayerAnswer(fixture("player/visionos-gAjR4_CbPpQ.json"))

    private fun chain(
        appsServe: Boolean,
        force: Boolean = false,
        inChain: Boolean = true,
        web: suspend () -> AudioStream = { webStream },
    ) = StreamResolver(
        fetchPlayer = { client, _, _ ->
            asked += client.clientName
            if (appsServe && client == YouTubeClient.VISIONOS) visionos else refused
        },
        check = { true },
        visitorData = "CgtOLD",
        web = { _, _ -> asked += WEB_CLIENT_ID; web() },
        forceWeb = { force },
        webInChain = { inChain },
    )

    @Test
    fun leClientWebNEstPasDemandeQuandVisionosSert() = runTest {
        assertEquals("VISIONOS", chain(appsServe = true).resolve("gAjR4_CbPpQ").clientName)
        assertTrue(WEB_CLIENT_ID !in asked)
    }

    @Test
    fun leClientWebVientEnDernierUneSeuleFois() = runTest {
        val stream = chain(appsServe = false).resolve("gAjR4_CbPpQ")
        assertEquals(WEB_CLIENT_ID, stream.clientName)
        // Les quatre clients, un visitorData neuf, les quatre de nouveau, puis le web une fois.
        assertEquals(WEB_CLIENT_ID, asked.last())
        assertEquals(1, asked.count { it == WEB_CLIENT_ID })
        assertEquals(listOf("VISIONOS", "VISIONOS", "VISIONOS", "IOS"), asked.take(4))
        assertTrue(stream.attempts.any { it.startsWith("IOS") }, stream.attempts.toString())
    }

    @Test
    fun horsDeLaChaineLeClientWebNeSertQueForce() = runTest {
        assertFailsWith<StreamUnavailableException> { chain(appsServe = false, inChain = false).resolve("gAjR4_CbPpQ") }
        assertTrue(WEB_CLIENT_ID !in asked)
        assertEquals(WEB_CLIENT_ID, chain(appsServe = false, force = true, inChain = false).resolve("gAjR4_CbPpQ").clientName)
    }

    @Test
    fun forcerLeClientWebSauteLesAutres() = runTest {
        val stream = chain(appsServe = true, force = true).resolve("gAjR4_CbPpQ")
        assertEquals(WEB_CLIENT_ID, stream.clientName)
        assertEquals(listOf(WEB_CLIENT_ID), asked)
    }

    @Test
    fun leRefusDuClientWebEstDansLeMessage() = runTest {
        val error = assertFailsWith<StreamUnavailableException> {
            chain(appsServe = false, web = { throw WebClientRefused("adresse refusée (HTTP 403)", WebClientTimings()) })
                .resolve("gAjR4_CbPpQ")
        }
        assertTrue(error.attempts.last().startsWith("WEB_REMIX : adresse refusée"), error.attempts.toString())
    }
}
