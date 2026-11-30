package dev.accomplished.crosstune.shared

import com.metrolist.innertubex.InnerTube
import com.metrolist.innertubex.InnerTubeLogLevel
import com.metrolist.innertubex.InnerTubeLogger
import com.metrolist.innertubex.cipher.YouTubeCipherService
import com.metrolist.innertubex.extraction.AudioQuality
import com.metrolist.innertubex.extraction.ContentHints
import com.metrolist.innertubex.extraction.ExtractedStream
import com.metrolist.innertubex.extraction.ExtractionCipherService
import com.metrolist.innertubex.extraction.InnerTubeExtractor
import com.metrolist.innertubex.extraction.StreamExtractor
import com.metrolist.innertubex.extraction.StreamResolveException
import com.metrolist.innertubex.extraction.TokenProvider
import com.metrolist.innertubex.extraction.YtConfigParserImpl
import com.metrolist.innertubex.models.YouTubeLocale
import com.metrolist.innertubex.models.response.PlayerResponse.StreamingData.Format
import com.zionhuang.innertube.YouTube
import io.ktor.client.HttpClient
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.serialization.kotlinx.json.json
import kotlinx.serialization.json.Json
import io.ktor.util.date.getTimeMillis
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/*
 * Le plan B de la lecture (étape 10) : le client web de YouTube Music, WEB_REMIX.
 *
 * Il ne sert que lorsque VISIONOS, ses variantes et IOS n'ont rien donné (ou avec le réglage Debug
 * « Forcer le client web », -forceWebClient). Pour l'instant, seulement avec le réglage : YouTube
 * refuse le PoToken (WEB_CLIENT_IN_CHAIN, Stream.kt). Il coûte bien plus cher qu'eux :
 * - ses adresses sont **chiffrées** : la signature (`s`) et le paramètre `n` doivent passer par des
 *   fonctions du script du lecteur web de YouTube (`base.js`, ~2,6 Mo). innertubex les exécute dans
 *   QuickJS, un petit moteur JavaScript embarqué, avec le solveur EJS de yt-dlp ;
 * - il faut un **PoToken** sur l'adresse (PoToken.kt), fabriqué par BotGuard dans une WebView.
 *
 * Décision de l'étape 10 : tout cela passe par l'extracteur d'innertubex (InnerTubeExtractor),
 * limité au seul profil WEB_REMIX et à l'audio MP4 (AVPlayer ne lit pas le WebM), au lieu d'écrire
 * notre propre déchiffrement dans Stream.kt. Les trois premiers clients restent ceux d'innertube
 * (Stream.kt), comme avant.
 *
 * Rien de tout cela n'est créé tant que le client web n'a pas servi : ni QuickJS, ni WebView, ni
 * téléchargement du script. Un titre que VISIONOS sert coûte exactement ce qu'il coûtait.
 */

/**
 * D'où vient le défi de BotGuard (voir [PoTokenChallenge]). Les deux donnent un jeton accepté ; par
 * défaut CREATE (InterTune), mesuré plus rapide au simulateur : premier jeton en ~0,6 s contre
 * 1,7 à 1,9 s pour la page de lecture, qui télécharge ~1 Mo de HTML et l'interpréteur. La page de
 * lecture (chemin d'innertubex) reste en secours : argument Debug -poTokenChallenge WATCH_PAGE.
 */
fun setPoTokenChallenge(challenge: PoTokenChallenge) {
    poTokenChallenge = challenge
}

private var poTokenChallenge = PoTokenChallenge.CREATE

/** Le nom du profil d'innertubex, et celui que l'app voit dans AudioStream.clientName. */
internal const val WEB_CLIENT_ID = "WEB_REMIX"

/**
 * La partie « extracteur » du client web, séparée pour les tests : (videoId, visitorData) → flux.
 * Dans l'app : [InnerTubeExtractor] ; dans les tests, un extracteur branché sur un MockEngine.
 */
internal typealias WebExtract = suspend (videoId: String, visitorData: String?) -> ExtractedStream?

/** Ce que le client web a mesuré pendant une résolution, pour le journal de l'app. */
internal class WebClientTimings {
    var tokenMs = 0L
    var decipherMs = 0L
    val steps = mutableListOf<String>()
}

/**
 * Le client web : appelle l'extracteur, puis vérifie l'adresse comme les autres (dernier octet).
 *
 * @param extract l'extracteur (voir [WebExtract]).
 * @param check la vérification d'une adresse : le code HTTP de la demande du dernier octet.
 * @param timings là où l'extracteur et le fournisseur de jetons notent leurs durées.
 */
internal class WebClientResolver(
    private val extract: WebExtract,
    private val check: suspend (AudioStream) -> Int,
    /** Commence les mesures d'une résolution (appelée au début de chacune). */
    private val timings: () -> WebClientTimings,
    private val now: () -> Long = ::getTimeMillis,
) {
    /**
     * Une seule résolution web à la fois : QuickJS et la WebView sont partagés, et CrossTune prépare
     * jusqu'à 4 titres en même temps. En file, le 2e profite du script déjà chargé et du jeton
     * d'intégrité déjà obtenu par le 1er.
     */
    private val mutex = Mutex()

    /** L'adresse du client web pour [videoId], vérifiée ; [WebClientRefused] sinon. */
    suspend fun resolve(videoId: String, visitorData: String?): AudioStream = mutex.withLock {
        val started = now()
        val timing = timings()
        val extracted = try {
            extract(videoId, visitorData)
        } catch (e: StreamResolveException) {
            throw WebClientRefused("extracteur : ${e.reason}${timing.steps.lastOrNull()?.let { " ($it)" }.orEmpty()}", timing)
        } ?: throw WebClientRefused("extracteur : aucun flux", timing)
        val fetchMs = now() - started

        val stream = AudioStream(
            videoId = videoId,
            url = extracted.audioUrl,
            headers = extracted.headers,
            itag = extracted.itag,
            mimeType = extracted.mimeType.orEmpty(),
            bitrate = extracted.bitrate ?: 0,
            contentLength = extracted.contentLengthBytes ?: 0,
            // La durée exacte est dans l'adresse (dur=222.865) ; celle de la vidéo est arrondie à
            // la seconde, et AVPlayer s'arrête à cette durée (forwardPlaybackEndTime, étape 6).
            durationMs = durationFromUrl(extracted.audioUrl) ?: ((extracted.mediaMetadata?.durationSeconds ?: 0) * 1000),
            expiresAtEpochMs = extracted.expiresAt?.toEpochMilliseconds() ?: (started + 6 * 3600 * 1000L),
            clientName = WEB_CLIENT_ID,
            fetchMs = fetchMs,
            tokenMs = timing.tokenMs,
            decipherMs = timing.decipherMs,
        )
        if (!stream.mimeType.startsWith("audio/mp4")) {
            throw WebClientRefused("format ${stream.mimeType} (itag ${stream.itag}), pas de MP4", timing)
        }
        val checkStarted = now()
        val status = check(stream)
        val checkMs = now() - checkStarted
        timing.steps += "vérification du dernier octet (au-delà de 1 Mo) : HTTP $status en $checkMs ms"
        if (status !in 200..299) throw WebClientRefused("adresse refusée à la vérification (HTTP $status)", timing)
        stream.copy(checkMs = checkMs, steps = timing.steps.toList())
    }
}

/** La durée en millisecondes du paramètre  d'une adresse de googlevideo.com, ou null. */
internal fun durationFromUrl(url: String): Long? =
    Regex("[?&]dur=([0-9]+(?:\\.[0-9]+)?)").find(url)?.groupValues?.get(1)?.toDoubleOrNull()
        ?.let { (it * 1000).toLong() }?.takeIf { it > 0 }

/** Le client web n'a pas donné d'adresse ; [timings] dit jusqu'où il est allé. */
internal class WebClientRefused(val reason: String, val timings: WebClientTimings) : Exception(reason)

/**
 * Le chiffrement mesuré : chaque appel au service d'innertubex est chronométré (téléchargement et
 * préparation du script du lecteur, puis déchiffrement des formats dans QuickJS).
 */
private class TimedCipher(
    private val inner: ExtractionCipherService,
    private val timings: () -> WebClientTimings,
) : ExtractionCipherService {
    private suspend fun <T> timed(what: String, block: suspend () -> T): T {
        val started = getTimeMillis()
        try {
            return block()
        } finally {
            val elapsed = getTimeMillis() - started
            timings().decipherMs += elapsed
            timings().steps += "$what $elapsed ms"
        }
    }

    override suspend fun initialize() = inner.initialize()
    override suspend fun preloadPlayerCode(playerUrl: String) = timed("script du lecteur") { inner.preloadPlayerCode(playerUrl) }
    override suspend fun prewarmEjs() = timed("démarrage de QuickJS") { inner.prewarmEjs() }
    override suspend fun processFormats(playerUrl: String, formats: List<Format>): List<Format> =
        timed("déchiffrement (s et n)") { inner.processFormats(playerUrl, formats) }
}

/**
 * Le client web de l'app : innertubex avec un client HTTP sans cookie, la langue de l'app, et le
 * PoToken de la page fournie par Swift. Tout est créé au premier usage.
 */
internal class WebClient(private val page: () -> BotGuardPage?) {
    private var current = WebClientTimings()
    private val http: HttpClient by lazy {
        cookielessHttpClient {
            // innertubex envoie ses requêtes en objets Kotlin, que ce module transforme en JSON.
            install(ContentNegotiation) { json(Json { ignoreUnknownKeys = true }) }
            // Comme le banc d'essai d'innertubex : une redirection n'est jamais suivie en silence.
            followRedirects = false
        }
    }
    private val tokens: WebPoTokenProvider by lazy {
        WebPoTokenProvider(page, botGuardPost(http), botGuardGet(http), challengeSource = { poTokenChallenge }, onTiming = { t ->
            current.tokenMs += t.totalMs
            current.steps += "PoToken ${t.totalMs} ms (${if (t.freshSession) "session neuve : " else ""}${t.detail})"
        })
    }
    private val innerTube: InnerTube by lazy {
        InnerTube(http, logger = logger).also {
            it.locale = YouTubeLocale(gl = YouTube.locale.gl, hl = YouTube.locale.hl)
        }
    }
    private val cipher: YouTubeCipherService by lazy {
        // Sans « RemotePlayerConfigStore » : innertubex ne va chercher aucune configuration sur
        // GitHub, il ne lit que le script du lecteur de YouTube.
        YouTubeCipherService(http, logger = logger)
    }
    private val extractor: StreamExtractor by lazy {
        InnerTubeExtractor(
            configParser = YtConfigParserImpl(http, innerTube, cipherService = cipher, logger = logger),
            cipherService = TimedCipher(cipher) { current },
            innerTube = innerTube,
            tokenProvider = tokens as TokenProvider,
            logger = logger,
        )
    }

    /** Les avertissements d'innertubex vont dans les étapes du titre (jamais d'adresse ni de jeton : il n'en écrit pas). */
    private val logger = InnerTubeLogger { event ->
        if (event.level >= InnerTubeLogLevel.WARN || event.message in NOTEWORTHY) {
            val details = event.details.entries.joinToString(", ") { "${it.key}=${it.value}" }
            current.steps += "innertubex : ${event.message}${if (details.isEmpty()) "" else " ($details)"}"
        }
    }

    val resolver = WebClientResolver(
        extract = { videoId, visitorData ->
            // Le même visiteur que les autres clients, pour que le PoToken soit lié au bon visitorData.
            if (looksLikeVisitorData(visitorData)) innerTube.visitorData = visitorData
            extractor.extract(
                videoId = videoId,
                // Seulement WEB_REMIX, seulement une adresse directe (pas de HLS ni de SABR).
                hints = ContentHints(playbackClientOverrideId = WEB_CLIENT_ID)
                    .withStreamCapabilities(allowHls = false, allowSabr = false),
                audioQuality = AudioQuality.MP4,
            )?.also { if (current.tokenMs == 0L) tokens.lastError?.let { current.steps += it } }
                ?: run { tokens.lastError?.let { current.steps += it }; null }
        },
        check = ::lastByteStatus,
        timings = { WebClientTimings().also { current = it } },
    )

    private companion object {
        val NOTEWORTHY = setOf("direct stream selected", "token fetch completed", "token binding rejected")
    }
}
