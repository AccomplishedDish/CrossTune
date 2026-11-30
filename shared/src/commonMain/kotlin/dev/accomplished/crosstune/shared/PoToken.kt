package dev.accomplished.crosstune.shared

import com.metrolist.innertubex.extraction.PoTokenResult
import com.metrolist.innertubex.extraction.TokenProvider
import com.metrolist.innertubex.extraction.TokenProviderCapabilities
import com.metrolist.innertubex.extraction.potoken.parseIntegrityTokenData
import com.metrolist.innertubex.extraction.potoken.stringToU8
import com.metrolist.innertubex.extraction.potoken.u8ToBase64
import com.metrolist.innertubex.extraction.strategy.PoTokenProviderKind
import io.ktor.client.HttpClient
import io.ktor.client.request.header
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsText
import io.ktor.util.date.getTimeMillis
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.io.encoding.Base64

/*
 * Le PoToken (« proof of origin token ») du client web de YouTube Music, étape 10.
 *
 * Le client web (WEB_REMIX) reçoit des adresses qu'il faut accompagner d'un jeton prouvant qu'elles
 * sont lues par un vrai navigateur : sans lui, YouTube sert ~1 Mo puis répond 403. Ce jeton est
 * fabriqué par BotGuard, un programme JavaScript de Google, qui doit tourner dans un vrai moteur web.
 * Sur iOS, c'est une WKWebView cachée (BotGuardPage.swift) ; ici, on n'a que l'enchaînement, le
 * même que celui d'InterTune (PoTokenWebView.kt et PoTokenGenerator.kt), résumé dans
 * docs/reference-youtube/potoken.md :
 *
 * 1. la page vide po_token.html est chargée dans la WebView ;
 * 2. on demande à YouTube un « défi » (requête Create) ;
 * 3. BotGuard exécute ce défi dans la page et rend une réponse (runBotGuard) ;
 * 4. on échange cette réponse contre un « jeton d'intégrité » (requête GenerateIT), valable
 *    quelques heures ;
 * 5. avec lui, la page fabrique (« mint ») un PoToken pour chaque identifiant : un pour le
 *    visiteur (visitorData), puis un par vidéo.
 *
 * Pourquoi l'enchaînement est en Kotlin et pas en Swift : il est ainsi testé sans réseau ni WebView
 * (PoTokenTest), et la WebView n'a qu'un seul rôle, exécuter du JavaScript. Elle ne fait aucune
 * requête elle-même : les deux requêtes vers youtube.com partent d'ici, sans cookie.
 */

/**
 * La page web qui exécute BotGuard, fournie par l'app (une WKWebView cachée sur iOS).
 *
 * Kotlin appelle ces fonctions depuis n'importe quel fil ; l'implémentation passe d'elle-même sur
 * le fil principal. Chaque fonction appelle sa `completion` **une seule fois**.
 */
interface BotGuardPage {
    /**
     * Charge (ou recharge, en repartant de zéro) la page `po_token.html`. `completion(null)` quand
     * elle est prête, `completion(message)` en cas d'échec.
     */
    fun load(completion: (String?) -> Unit)

    /**
     * Exécute [script] comme le corps d'une fonction JavaScript `async` (il peut donc utiliser
     * `await` et doit finir par `return` une chaîne). `completion(résultat, null)` en cas de
     * succès, `completion(null, message)` en cas d'erreur.
     */
    fun run(script: String, completion: (String?, String?) -> Unit)

    /** Détruit la page (et la WebView) : plus rien ne tourne jusqu'au prochain [load]. */
    fun close()
}

/** Le PoToken n'a pas pu être fabriqué ; le message dit à quelle étape. */
class PoTokenException(message: String) : Exception(message)

/** Clé de requête des serveurs BotGuard de YouTube (la même qu'InterTune, NewPipe et yt-dlp). */
private const val BOTGUARD_REQUEST_KEY = "O43z0dpjhgX20SCx4KAo"

/** Clé d'API publique de la page web de YouTube pour ces deux requêtes. */
private const val BOTGUARD_API_KEY = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"

/** Le User-Agent d'InterTune pour ces requêtes : un Chrome de bureau. */
internal const val BOTGUARD_USER_AGENT =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.3"

/** Le User-Agent que la page BotGuard doit annoncer (le même que les requêtes Create et GenerateIT). */
fun botGuardUserAgent(): String = BOTGUARD_USER_AGENT

/** Délai maximal pour obtenir un jeton (page, deux requêtes, BotGuard) : celui d'InterTune. */
internal const val PO_TOKEN_TIMEOUT_MS = 20_000L

/** Marge retirée à la durée de vie du jeton d'intégrité, comme InterTune : 10 minutes. */
internal const val INTEGRITY_MARGIN_MS = 10 * 60 * 1000L

/**
 * Transforme la réponse brute de la requête Create en objet JavaScript pour `runBotGuard`.
 *
 * Repris d'InterTune (`parseChallengeData`, JavaScriptUtil.kt, lui-même tiré de NewPipe, GPL-3.0) :
 * la réponse est un tableau JSON ; quand son 2e élément est une chaîne, c'est le défi « brouillé »
 * (base64, chaque octet décalé de 97), sinon le défi est le 1er élément.
 */
internal fun parseChallengeData(rawChallengeData: String): String {
    val scrambled = Json.parseToJsonElement(rawChallengeData).jsonArray
    val challengeData = if (scrambled.size > 1 && (scrambled[1] as? JsonPrimitive)?.isString == true) {
        val bytes = youTubeBase64(scrambled[1].jsonPrimitive.content)
        val descrambled = ByteArray(bytes.size) { (bytes[it] + 97).toByte() }.decodeToString()
        Json.parseToJsonElement(descrambled).jsonArray
    } else {
        scrambled[0].jsonArray
    }

    fun firstString(element: kotlinx.serialization.json.JsonElement) =
        (element as? JsonArray)?.firstOrNull { (it as? JsonPrimitive)?.isString == true } ?: JsonNull

    val result = JsonObject(
        mapOf(
            "messageId" to JsonPrimitive(challengeData[0].jsonPrimitive.content),
            "interpreterJavascript" to JsonObject(
                mapOf(
                    "privateDoNotAccessOrElseSafeScriptWrappedValue" to firstString(challengeData[1]),
                    "privateDoNotAccessOrElseTrustedResourceUrlWrappedValue" to firstString(challengeData[2]),
                )
            ),
            "interpreterHash" to JsonPrimitive(challengeData[3].jsonPrimitive.content),
            "program" to JsonPrimitive(challengeData[4].jsonPrimitive.content),
            "globalName" to JsonPrimitive(challengeData[5].jsonPrimitive.content),
            "clientExperimentsStateBlob" to JsonPrimitive(challengeData[7].jsonPrimitive.content),
        )
    )
    return Json.encodeToString(JsonObject.serializer(), result)
}

/** Le base64 de YouTube : alphabet « URL » (-_), et parfois « . » à la place de « = ». */
private fun youTubeBase64(value: String): ByteArray {
    val normalized = value.replace('+', '-').replace('/', '_').replace('.', '=').trimEnd('=')
    return Base64.UrlSafe.withPadding(Base64.PaddingOption.ABSENT_OPTIONAL).decode(normalized)
}

/**
 * Les deux requêtes vers les serveurs BotGuard de youtube.com : (adresse, corps) → réponse.
 * Séparées pour que les tests les remplacent.
 */
internal typealias BotGuardPost = suspend (url: String, body: String) -> String

/** Les vraies requêtes, avec les en-têtes de la page web (ceux d'InterTune), sans cookie. */
internal fun botGuardPost(client: HttpClient): BotGuardPost = { url, body ->
    val response = client.post(url) {
        header("User-Agent", BOTGUARD_USER_AGENT)
        header("Accept", "application/json")
        header("Content-Type", "application/json+protobuf")
        header("x-goog-api-key", BOTGUARD_API_KEY)
        header("x-user-agent", "grpc-web-javascript/0.1")
        setBody(body)
    }
    if (response.status.value != 200) throw PoTokenException("BotGuard : HTTP ${response.status.value} sur ${url.substringAfterLast('/')}")
    response.bodyAsText()
}

/** Une étape du jeton, pour le journal de l'app : jamais la valeur d'un jeton, seulement des durées. */
internal data class PoTokenTiming(val totalMs: Long, val freshSession: Boolean, val detail: String)

/**
 * Fabrique les PoToken pour innertubex (son interface [TokenProvider]), avec la [page] de l'app.
 *
 * Le jeton d'intégrité et le jeton du visiteur sont **gardés en cache** dans la page jusqu'à
 * l'expiration annoncée par YouTube (moins [INTEGRITY_MARGIN_MS]) ou jusqu'au changement de
 * visitorData ; seul le jeton de la vidéo est fabriqué à chaque titre (quelques millisecondes).
 * Après un échec, la page est détruite et la suivante repart de zéro, comme dans InterTune (une
 * page qui ne répond plus ne répond plus jamais).
 *
 * @param page la page de l'app, ou null si elle n'en a pas fourni (le client web échoue alors).
 * @param post les requêtes Create et GenerateIT.
 * @param onTiming appelée après chaque jeton, pour le journal.
 */
internal class WebPoTokenProvider(
    private val page: () -> BotGuardPage?,
    private val post: BotGuardPost,
    private val now: () -> Long = ::getTimeMillis,
    private val timeoutMs: Long = PO_TOKEN_TIMEOUT_MS,
    private val onTiming: (PoTokenTiming) -> Unit = {},
) : TokenProvider {
    // WEB_BOTGUARD : le jeton de la page web (celui que demande WEB_REMIX dans le catalogue
    // d'innertubex). usesWebView : innertubex sait qu'il est coûteux à fabriquer.
    override val capabilities = TokenProviderCapabilities(setOf(PoTokenProviderKind.WEB_BOTGUARD), usesWebView = true)

    private val mutex = Mutex()
    private var activePage: BotGuardPage? = null
    private var sessionVisitor: String? = null
    private var sessionToken: String? = null
    private var expiresAt = 0L

    /** La dernière erreur, pour expliquer au journal pourquoi le client web n'a pas eu de jeton. */
    var lastError: String? = null
        private set

    override suspend fun getPoToken(videoId: String, visitorData: String, cookie: String?): PoTokenResult? =
        mutex.withLock {
            val started = now()
            try {
                withTimeout(timeoutMs) {
                    val steps = mutableListOf<String>()
                    val fresh = sessionToken == null || sessionVisitor != visitorData || now() >= expiresAt ||
                        activePage == null
                    if (fresh) startSession(visitorData, steps)
                    val mintStarted = now()
                    val videoToken = mint(checkNotNull(activePage), videoId)
                    steps += "jeton de la vidéo ${now() - mintStarted} ms"
                    lastError = null
                    onTiming(PoTokenTiming(now() - started, fresh, steps.joinToString(", ")))
                    // innertubex : streamingDataToken est le jeton lié à la vidéo (mis sur l'adresse),
                    // playerRequestToken celui du visiteur (PlayerClientDirector.tokenFor).
                    PoTokenResult(
                        playerRequestToken = checkNotNull(sessionToken),
                        streamingDataToken = videoToken,
                        visitorData = visitorData,
                    )
                }
            } catch (e: CancellationException) {
                // withTimeout lance une TimeoutCancellationException : c'est notre délai, pas une
                // annulation venue de l'appelant. Dans les deux cas, la page ne sert plus.
                withContext(NonCancellable) { reset() }
                if (e is kotlinx.coroutines.TimeoutCancellationException) {
                    lastError = "PoToken : délai de ${timeoutMs / 1000} s dépassé"
                    onTiming(PoTokenTiming(now() - started, true, "échec : délai dépassé"))
                    return@withLock null
                }
                throw e
            } catch (e: Exception) {
                reset()
                lastError = "PoToken : ${e.message ?: e::class.simpleName}"
                onTiming(PoTokenTiming(now() - started, true, "échec : ${e.message}"))
                null
            }
        }

    /** Recharge la page, fait tourner BotGuard et garde le jeton d'intégrité et celui du visiteur. */
    private suspend fun startSession(visitorData: String, steps: MutableList<String>) {
        reset()
        val webPage = page() ?: throw PoTokenException("aucune page BotGuard fournie par l'app")
        var at = now()
        webPage.awaitLoad()
        activePage = webPage
        steps += "page ${now() - at} ms"

        at = now()
        val challenge = parseChallengeData(post(CREATE_URL, "[ \"$BOTGUARD_REQUEST_KEY\" ]"))
        steps += "défi ${now() - at} ms"

        at = now()
        val botguardResponse = webPage.awaitRun(
            """
            const result = await runBotGuard($challenge);
            globalThis.webPoSignalOutput = result.webPoSignalOutput;
            return result.botguardResponse;
            """.trimIndent()
        )
        steps += "BotGuard ${now() - at} ms"

        at = now()
        val integrity = parseIntegrityTokenData(
            post(GENERATE_IT_URL, "[ \"$BOTGUARD_REQUEST_KEY\", ${Json.encodeToString(JsonPrimitive.serializer(), JsonPrimitive(botguardResponse))} ]")
        )
        webPage.awaitRun("globalThis.integrityToken = ${integrity.tokenJavaScript}; return 'ok';")
        expiresAt = now() + integrity.lifetimeSeconds * 1000 - INTEGRITY_MARGIN_MS
        steps += "jeton d'intégrité ${now() - at} ms (valable ${integrity.lifetimeSeconds / 60} min)"

        at = now()
        sessionToken = mint(webPage, visitorData)
        sessionVisitor = visitorData
        steps += "jeton du visiteur ${now() - at} ms"
    }

    /** Fait fabriquer un PoToken pour [identifier] par la page (fonction obtainPoToken de po_token.html). */
    private suspend fun mint(webPage: BotGuardPage, identifier: String): String {
        val bytes = webPage.awaitRun(
            "return obtainPoToken(webPoSignalOutput, integrityToken, ${stringToU8(identifier)}).join(',');"
        )
        return u8ToBase64(bytes)
    }

    /** Oublie tout et détruit la page : le prochain jeton repart de zéro. */
    private fun reset() {
        activePage?.close()
        activePage = null
        sessionVisitor = null
        sessionToken = null
        expiresAt = 0
    }

    override suspend fun invalidateAttestation() = mutex.withLock { reset() }

    override suspend fun close() = mutex.withLock { reset() }

    private companion object {
        const val CREATE_URL = "https://www.youtube.com/api/jnn/v1/Create"
        const val GENERATE_IT_URL = "https://www.youtube.com/api/jnn/v1/GenerateIT"
    }
}

/** [BotGuardPage.load] en fonction suspend. */
private suspend fun BotGuardPage.awaitLoad() = suspendCancellableCoroutine { cont ->
    load { error ->
        if (!cont.isActive) return@load
        if (error == null) cont.resume(Unit) else cont.resumeWithException(PoTokenException("page : $error"))
    }
}

/** [BotGuardPage.run] en fonction suspend. */
private suspend fun BotGuardPage.awaitRun(script: String): String = suspendCancellableCoroutine { cont ->
    run(script) { result, error ->
        if (!cont.isActive) return@run
        when {
            error != null -> cont.resumeWithException(PoTokenException("JavaScript : $error"))
            result == null -> cont.resumeWithException(PoTokenException("JavaScript : aucun résultat"))
            else -> cont.resume(result)
        }
    }
}
