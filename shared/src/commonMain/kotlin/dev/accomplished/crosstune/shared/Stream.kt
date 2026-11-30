package dev.accomplished.crosstune.shared

import com.zionhuang.innertube.YouTube
import com.zionhuang.innertube.models.YouTubeClient
import com.zionhuang.innertube.models.response.PlayerResponse
import io.ktor.client.HttpClient
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.util.date.getTimeMillis
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/*
 * La lecture (étape 6) : trouver, pour un videoId, une adresse audio que AVPlayer sait lire.
 *
 * Le principe vient d'InterTune (YTPlayerUtils.kt, voir docs/analyse-intertune.md, section 3) :
 *
 * 1. On demande à YouTube la « réponse player » de la chanson, en se présentant comme un client
 *    donné (une appli YouTube précise). La réponse liste les formats disponibles, chacun avec son
 *    adresse.
 * 2. Le client VISIONOS (l'appli du casque Apple Vision Pro) passe en premier : depuis août 2026,
 *    YouTube coupe les clients IOS et ANDROID_VR après environ 1 Mo s'ils n'envoient pas de jeton
 *    PoToken, mais VISIONOS en est exempté (docs/reference-youtube/403-visionos.md).
 * 3. Si VISIONOS est refusé, on essaie ses deux autres « identités » (même client, autre
 *    User-Agent), puis IOS, puis en dernier recours le client web (WebClient.kt, étape 10 :
 *    adresse déchiffrée par QuickJS et PoToken de BotGuard), voir [WEB_CLIENT_IN_CHAIN].
 * 4. Chaque adresse est vérifiée avant d'être donnée au lecteur (voir [StreamResolver.check]).
 *
 * Seul l'audio MP4/AAC est retenu : AVPlayer ne lit pas le conteneur WebM (donc pas l'Opus).
 *
 * Les trois premiers clients passent par innertube (le code d'InterTune porté en KMP), comme
 * InterTune ; seul le client web passe par l'extracteur d'innertubex (InnerTubeExtractor), qui sait
 * déchiffrer ses adresses (décision de l'étape 10, voir WebClient.kt). La règle de sélection
 * « MP4 strict pour les lecteurs natifs » est la même des deux côtés (AudioQuality.MP4).
 */

/**
 * Une adresse audio prête pour AVPlayer.
 *
 * @property url l'adresse du fichier audio (MP4/AAC), à lire telle quelle.
 * @property headers les en-têtes HTTP à envoyer avec chaque requête vers [url] : le User-Agent du
 *   client YouTube qui a obtenu l'adresse. En Swift : un `[String: String]`.
 * @property contentLength la taille du fichier en octets (0 si YouTube ne la donne pas).
 * @property durationMs la durée de la piste en millisecondes (0 si inconnue).
 * @property expiresAtEpochMs l'instant où l'adresse cesse de marcher, en millisecondes depuis 1970.
 * @property clientName le client YouTube qui a fourni l'adresse (« VISIONOS », « IOS »…).
 * @property fromCache vrai si l'adresse vient du cache (déjà obtenue et vérifiée) : aucune requête.
 * @property fetchMs le temps passé dans les requêtes player à YouTube pour l'obtenir (0 si cache).
 * @property checkMs le temps passé à la vérifier (dernier octet ; 0 si cache ou déjà vérifiée).
 * @property tokenMs client web seulement : le temps passé à obtenir le PoToken (0 sinon).
 * @property decipherMs client web seulement : script du lecteur et déchiffrement dans QuickJS.
 * @property steps client web seulement : les étapes et leurs durées, pour le journal de l'app.
 * @property attempts les clients essayés avant celui-ci et leur refus (vide si le premier a servi).
 */
data class AudioStream(
    val videoId: String,
    val url: String,
    val headers: Map<String, String>,
    val itag: Int,
    val mimeType: String,
    val bitrate: Int,
    val contentLength: Long,
    val durationMs: Long,
    val expiresAtEpochMs: Long,
    val clientName: String,
    val fromCache: Boolean = false,
    val fetchMs: Long = 0,
    val checkMs: Long = 0,
    val tokenMs: Long = 0,
    val decipherMs: Long = 0,
    val steps: List<String> = emptyList(),
    val attempts: List<String> = emptyList(),
)

/**
 * Tous les clients ont été refusés. [attempts] dit, client par client, ce qui a échoué ; le message
 * les reprend, pour qu'on le voie tel quel dans l'app.
 */
class StreamUnavailableException(val videoId: String, val attempts: List<String>) :
    Exception("Aucun flux lisible pour $videoId : ${attempts.joinToString(" ; ")}")

/**
 * L'adresse audio de la chanson [videoId], gardée en cache jusqu'à peu avant son expiration.
 *
 * Depuis Swift : `let stream = try await streamUrl(videoId: "…")`.
 */
@Throws(Exception::class)
suspend fun streamUrl(videoId: String): AudioStream = defaultResolver.resolve(videoId)

/** Oublie l'adresse gardée pour [videoId] (par exemple quand AVPlayer n'a pas réussi à la lire). */
fun forgetStreamUrl(videoId: String) = defaultResolver.forget(videoId)

/**
 * Réglage de test (Debug) : n'utiliser que le client web, comme si VISIONOS, ses variantes et IOS
 * étaient tous refusés. Changer ce réglage vide le cache des adresses.
 */
fun setForceWebClient(force: Boolean) {
    if (forceWebClient == force) return
    forceWebClient = force
    defaultResolver.forgetAll()
}

/**
 * Donne à Kotlin la page qui fabrique les PoToken du client web (une WKWebView cachée sur iOS).
 * Sans elle, le client web échoue faute de jeton et les autres clients sont seuls.
 */
fun installBotGuardPage(page: BotGuardPage?) {
    botGuardPage = page
}

private var forceWebClient = false

/**
 * Le client web en dernier recours, après IOS, pour tous les titres. **Allumé** depuis que son
 * PoToken est accepté (30 nov. 2026, identité Safari cohérente : voir PoToken.kt).
 *
 * Décidé sur mesures (simulateur, build Debug ; docs/reference-youtube/potoken.md) : il ne coûte
 * rien tant qu'un autre client sert (ni WebView, ni QuickJS, ni requête). Quand tous échouent, il
 * ajoute ~12 s au premier titre (dont 9 s de premier déchiffrement, 2,4 s sur la JVM), ~1,5 s au
 * deuxième, ~0,3 s ensuite, et ~0,7 à 3 s pour un titre que YouTube refuse aussi au client web ;
 * en échange, la lecture continue le jour où VISIONOS est refusé. Le réglage Debug « Forcer le
 * client web » l'utilise seul.
 */
internal const val WEB_CLIENT_IN_CHAIN = true
private var botGuardPage: BotGuardPage? = null

/** L'ordre des clients, comme InterTune : VISIONOS, ses autres identités, puis IOS. */
internal val STREAM_CLIENTS: List<YouTubeClient> = listOf(
    YouTubeClient.VISIONOS,
    YouTubeClient.VISIONOS_1_04,
    YouTubeClient.VISIONOS_SAFARI,
    YouTubeClient.IOS,
)

/**
 * Le client qui sert à obtenir un visitorData quand on n'en a pas encore (même choix
 * qu'InterTune, MAIN_CLIENT de YTPlayerUtils.kt) : sa réponse en contient toujours un neuf.
 */
private val VISITOR_CLIENT = YouTubeClient.ANDROID_VR_NO_AUTH

/** Le format préféré : AAC 128 kb/s dans du MP4. Les autres MP4 (139 : 48 kb/s) en secours. */
internal const val PREFERRED_ITAG = 140

/** On redemande une adresse un peu avant son expiration, pour qu'elle ne meure pas en pleine lecture. */
internal const val EXPIRY_MARGIN_MS = 10 * 60 * 1000L

/**
 * Le format retenu dans une réponse player, ou null : l'itag 140 s'il a une adresse directe, sinon
 * le MP4 audio au plus haut débit. Jamais de WebM, ni de format qui n'a qu'un `signatureCipher`
 * (adresse chiffrée, qui demande le script du lecteur web : étape 10).
 */
internal fun selectAudioFormat(formats: List<PlayerResponse.StreamingData.Format>) =
    formats
        .filter { it.isAudio && it.mimeType.startsWith("audio/mp4") && !it.url.isNullOrBlank() }
        .let { mp4 -> mp4.firstOrNull { it.itag == PREFERRED_ITAG } ?: mp4.maxByOrNull { it.bitrate } }

/** Les en-têtes à envoyer avec l'adresse d'un client : son User-Agent. */
internal fun headersFor(client: YouTubeClient): Map<String, String> = mapOf("User-Agent" to client.userAgent)

/** Un visitorData valide commence par « Cgt » ou « Cgs » (règle d'InterTune, StreamCheck.kt). */
internal fun looksLikeVisitorData(value: String?) =
    value != null && (value.startsWith("Cgt") || value.startsWith("Cgs"))

/**
 * La logique de [streamUrl], séparée du réseau pour être testée : les tests lui passent de fausses
 * fonctions [fetchPlayer] et [check], et une horloge [now] qu'ils contrôlent.
 *
 * @param fetchPlayer la requête player : (client, videoId, visitorData) → réponse.
 * @param check la vérification d'une adresse : vrai si elle sert bien la fin du fichier.
 * @param visitorData où lire et ranger le visitorData (par défaut celui d'innertube, partagé).
 */
internal class StreamResolver(
    private val clients: List<YouTubeClient> = STREAM_CLIENTS,
    private val fetchPlayer: suspend (YouTubeClient, String, String?) -> PlayerResponse,
    private val check: suspend (AudioStream) -> Boolean,
    private val now: () -> Long = ::getTimeMillis,
    private var visitorData: String? = null,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
    /** Le client web, essayé en dernier (null : pas de client web, comme avant l'étape 10). */
    private val web: (suspend (videoId: String, visitorData: String?) -> AudioStream)? = null,
    /** Vrai : seulement le client web (réglage Debug -forceWebClient). */
    private val forceWeb: () -> Boolean = { false },
    /** Faux : le client web ne sert que forcé, jamais en dernier recours (voir [WEB_CLIENT_IN_CHAIN]). */
    private val webInChain: () -> Boolean = { true },
) {
    private val cache = mutableMapOf<String, AudioStream>()
    /**
     * Les résolutions en cours, par videoId. CrossTune prépare les titres suivants à l'avance : si
     * l'utilisateur touche « Suivant » pendant que l'adresse de ce titre est déjà demandée, il
     * attend cette demande-là au lieu d'en lancer une seconde (deux fois plus de requêtes à YouTube,
     * pour rien).
     */
    private val inFlight = mutableMapOf<String, Deferred<AudioStream>>()
    private val mutex = Mutex()

    suspend fun resolve(videoId: String): AudioStream {
        val pending = mutex.withLock {
            cache[videoId]?.let {
                if (now() < it.expiresAtEpochMs - EXPIRY_MARGIN_MS) return it.copy(fromCache = true, fetchMs = 0, checkMs = 0)
            }
            inFlight[videoId] ?: scope.async {
                try {
                    resolveUncached(videoId).also { stream -> mutex.withLock { cache[videoId] = stream } }
                } finally {
                    mutex.withLock { inFlight.remove(videoId) }
                }
            }.also { inFlight[videoId] = it }
        }
        // La demande tourne dans [scope], pas dans la coroutine de l'appelant : si celui-ci est
        // annulé (la préparation d'un titre retiré de la file), la demande continue pour les autres
        // qui l'attendent, et son résultat finit dans le cache.
        return pending.await()
    }

    fun forget(videoId: String) {
        // tryLock : forget est appelé depuis Swift sans attendre ; au pire, l'adresse expirera.
        if (mutex.tryLock()) try {
            cache.remove(videoId)
        } finally {
            mutex.unlock()
        }
    }

    /** Oublie toutes les adresses gardées (changement du réglage « Forcer le client web »). */
    fun forgetAll() {
        if (mutex.tryLock()) try {
            cache.clear()
        } finally {
            mutex.unlock()
        }
    }

    /** Le temps passé dans les requêtes player et dans la vérification, pour le journal de l'app. */
    private class Timing(var fetchMs: Long = 0, var checkMs: Long = 0)

    /**
     * Essaie chaque client dans l'ordre. Si tous échouent alors que le visitorData était ancien, on
     * recommence une fois avec un visitorData neuf : InterTune a constaté qu'un visitorData obtenu
     * pendant que YouTube se méfiait du réseau reste refusé ensuite (StreamCheck.kt).
     */
    private suspend fun resolveUncached(videoId: String): AudioStream {
        val attempts = mutableListOf<String>()
        val timing = Timing()
        val hadVisitorData = looksLikeVisitorData(visitorData)
        if (!hadVisitorData) mintVisitorData(videoId, attempts, timing)
        if (!forceWeb()) {
            tryClients(videoId, attempts, timing)?.let { return it.withTiming(timing, attempts) }
            if (hadVisitorData && mintVisitorData(videoId, attempts, timing)) {
                tryClients(videoId, attempts, timing)?.let { return it.withTiming(timing, attempts) }
            }
        } else {
            attempts += "VISIONOS, variantes et IOS : sautés (client web forcé)"
        }
        // Le client web en dernier, une seule fois (il coûte un script, QuickJS et un PoToken).
        // Il a ses propres mesures (jeton, déchiffrement) : on n'y ajoute que les requêtes d'avant.
        if (web != null && (forceWeb() || webInChain())) {
            try {
                val stream = web.invoke(videoId, visitorData)
                return stream.copy(fetchMs = stream.fetchMs + timing.fetchMs, attempts = attempts.toList())
            } catch (e: CancellationException) {
                throw e
            } catch (e: WebClientRefused) {
                attempts += "$WEB_CLIENT_ID : ${e.reason}" +
                    e.timings.steps.takeIf { it.isNotEmpty() }?.joinToString(" ; ", " [", "]").orEmpty()
            } catch (e: Exception) {
                attempts += "$WEB_CLIENT_ID : erreur ${e::class.simpleName} : ${e.message?.take(160)}"
            }
        }
        throw StreamUnavailableException(videoId, attempts)
    }

    private fun AudioStream.withTiming(timing: Timing, attempts: List<String>) =
        copy(fetchMs = timing.fetchMs, checkMs = timing.checkMs, attempts = attempts.toList())

    private suspend fun tryClients(videoId: String, attempts: MutableList<String>, timing: Timing): AudioStream? {
        for (client in clients) {
            val name = clientLabel(client)
            val outcome = try {
                tryClient(client, videoId, timing)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Outcome.Refused("erreur ${e::class.simpleName} : ${e.message?.take(120)}")
            }
            when (outcome) {
                is Outcome.Found -> return outcome.stream
                is Outcome.Refused -> attempts += "$name : ${outcome.reason}"
            }
        }
        return null
    }

    /** Ce que donne un client : une adresse, ou la raison du refus. */
    private sealed interface Outcome {
        data class Found(val stream: AudioStream) : Outcome
        data class Refused(val reason: String) : Outcome
    }

    private suspend fun tryClient(client: YouTubeClient, videoId: String, timing: Timing): Outcome {
        val asked = now()
        val answer = fetchPlayer(client, videoId, visitorData)
        timing.fetchMs += now() - asked
        val status = answer.playabilityStatus
        if (status.status != "OK") {
            return Outcome.Refused("refusé (${status.status}${status.reason?.let { ", $it" }.orEmpty()})")
        }
        val data = answer.streamingData ?: return Outcome.Refused("pas de streamingData")
        val format = selectAudioFormat(data.adaptiveFormats) ?: return Outcome.Refused(
            "aucun audio MP4 avec adresse directe (itags audio : " +
                data.adaptiveFormats.filter { it.isAudio }.joinToString { "${it.itag}" } + ")"
        )
        val stream = AudioStream(
            videoId = videoId,
            url = format.url!!,
            headers = headersFor(client),
            itag = format.itag,
            mimeType = format.mimeType,
            bitrate = format.bitrate,
            contentLength = format.contentLength ?: 0,
            durationMs = format.approxDurationMs?.toLongOrNull()
                ?: answer.videoDetails?.lengthSeconds?.toLongOrNull()?.times(1000) ?: 0,
            expiresAtEpochMs = asked + data.expiresInSeconds * 1000L,
            clientName = clientLabel(client),
        )
        // Une seule vérification par adresse : ensuite elle est servie par le cache (ou par la
        // demande déjà en cours, voir [inFlight]) jusqu'à peu avant son expiration.
        val checkStarted = now()
        val passed = check(stream)
        timing.checkMs += now() - checkStarted
        return if (passed) Outcome.Found(stream)
        else Outcome.Refused("adresse refusée à la vérification (fin du fichier)")
    }

    /** Obtient un visitorData neuf ; faux si YouTube n'en a pas donné. */
    private suspend fun mintVisitorData(videoId: String, attempts: MutableList<String>, timing: Timing): Boolean {
        val started = now()
        val fresh = try {
            fetchPlayer(VISITOR_CLIENT, videoId, null).responseContext.visitorData
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            attempts += "visitorData : erreur ${e::class.simpleName}"
            null
        } finally {
            timing.fetchMs += now() - started
        }
        if (!looksLikeVisitorData(fresh)) return false
        visitorData = fresh
        return true
    }

    /** VISIONOS et ses identités ont le même clientName : on les distingue par leur version/UA. */
    private fun clientLabel(client: YouTubeClient) = when (client) {
        YouTubeClient.VISIONOS_1_04 -> "VISIONOS_1_04"
        YouTubeClient.VISIONOS_SAFARI -> "VISIONOS_SAFARI"
        else -> client.clientName
    }
}

/** Le client HTTP de la vérification, créé une fois. */
private val checkClient by lazy { HttpClient(platformEngine()) }

/** Le code HTTP de la demande du dernier octet de [stream] (206 : la piste ira jusqu'au bout). */
internal suspend fun lastByteStatus(stream: AudioStream): Int {
    val last = stream.contentLength - 1
    val range = if (last > 0) "bytes=$last-$last" else "bytes=0-0"
    val response = checkClient.get(stream.url) {
        stream.headers.forEach { (k, v) -> header(k, v) }
        header("Range", range)
    }
    return response.status.value
}

/**
 * Vérifie qu'une adresse sert vraiment tout le fichier : on demande son **dernier octet**.
 *
 * Une simple requête HEAD ne suffit pas (docs/reference-youtube/403-visionos.md) : un client qui doit
 * un PoToken reçoit le début du fichier normalement, et le 403 n'arrive qu'après environ 1 Mo. Le
 * dernier octet est au-delà de cette limite pour toute chanson : s'il est servi (206), la piste ira
 * jusqu'au bout. Coût : une petite requête.
 */
internal suspend fun checkLastByte(stream: AudioStream): Boolean = lastByteStatus(stream) in 200..299

/** Le client web de l'app, créé au premier usage seulement (voir WebClient.kt). */
private val webClient by lazy { WebClient { botGuardPage } }

private val defaultResolver = StreamResolver(
    fetchPlayer = { client, videoId, visitorData ->
        YouTube.player(videoId, client = client, visitorData = visitorData).getOrThrow()
    },
    check = ::checkLastByte,
    web = { videoId, visitorData -> webClient.resolver.resolve(videoId, visitorData) },
    forceWeb = { forceWebClient },
    webInChain = { WEB_CLIENT_IN_CHAIN },
)
