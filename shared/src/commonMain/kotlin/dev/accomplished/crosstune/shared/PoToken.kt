package dev.accomplished.crosstune.shared

import com.metrolist.innertubex.extraction.PoTokenResult
import com.metrolist.innertubex.extraction.TokenProvider
import com.metrolist.innertubex.extraction.TokenProviderCapabilities
import com.metrolist.innertubex.extraction.potoken.parseAttestationChallengeData
import com.metrolist.innertubex.extraction.potoken.parseAttestationInterpreterUrl
import com.metrolist.innertubex.extraction.potoken.parseIntegrityTokenData
import com.metrolist.innertubex.extraction.potoken.parseWebPageAttestationContext
import com.metrolist.innertubex.extraction.potoken.requireTrustedAttestationInterpreterUrl
import com.metrolist.innertubex.extraction.potoken.stringToU8
import com.metrolist.innertubex.extraction.potoken.u8ToBase64
import com.metrolist.innertubex.extraction.strategy.PoTokenProviderKind
import io.ktor.client.HttpClient
import io.ktor.client.request.get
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

/**
 * L'identité de la page BotGuard **et** des requêtes qui l'entourent (Create, GenerateIT, page de
 * lecture, interpréteur) : un Safari de bureau.
 *
 * CrossTune : InterTune annonce un Chrome de bureau, ce qui est vrai sur Android (la WebView y est
 * Chromium). Sur iOS, la WKWebView est WebKit : BotGuard voit qu'elle n'est pas Chrome, et le
 * jeton fabriqué est refusé par googlevideo.com (1 Mio puis 403). Avec le User-Agent de WebKit
 * mobile, youtube.com/watch redirige vers m.youtube.com. Un Safari de bureau est cohérent avec le
 * moteur, et le jeton est accepté (simulateur, 30 nov. 2026 ; docs/reference-youtube/potoken.md).
 */
internal const val BOTGUARD_USER_AGENT =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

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

/** Les vraies requêtes, avec les en-têtes de la page web (ceux d'InterTune, sauf le User-Agent), sans cookie. */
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

/** Une requête GET (page de lecture, interpréteur de BotGuard) : (adresse, en-têtes) → corps. */
internal typealias BotGuardGet = suspend (url: String, headers: Map<String, String>) -> String

/** Les vraies requêtes GET, sans cookie autre que ceux de [headers]. Au plus 8 Mo lus. */
internal fun botGuardGet(client: HttpClient): BotGuardGet = { url, headers ->
    val response = client.get(url) { headers.forEach { (k, v) -> header(k, v) } }
    if (response.status.value != 200) throw PoTokenException("BotGuard : HTTP ${response.status.value} sur ${url.substringBefore('?').substringAfterLast('/')}")
    response.bodyAsText().also { if (it.length > 8 * 1024 * 1024) throw PoTokenException("BotGuard : réponse trop grande") }
}

/**
 * D'où vient le défi de BotGuard.
 *
 * - [CREATE] : la requête `jnn/v1/Create`, comme InterTune et `po_token.html`.
 * - [WATCH_PAGE] : le chemin `WEBPAGE_ATTESTATION` d'innertubex (son banc d'essai,
 *   `HarnessTokenProvider`), le seul qu'innertubex a validé en lecture : le défi est lu dans la
 *   page de lecture de la vidéo (`ytAtN`), l'interpréteur téléchargé depuis www.google.com, et la
 *   machine virtuelle lancée avec sa signature récente ([WATCH_PAGE_SCRIPT]).
 *
 * Les deux donnent un jeton accepté, à condition que l'identité soit cohérente
 * ([BOTGUARD_USER_AGENT]). Le choix par défaut est fait sur mesures dans WebClient.kt.
 */
enum class PoTokenChallenge { CREATE, WATCH_PAGE }

/**
 * Les fonctions de BotGuard du chemin [PoTokenChallenge.WATCH_PAGE], injectées dans la page.
 *
 * Adapté du script `PAGE_BOUND_TOKEN_SCRIPT` du banc d'essai d'innertubex
 * (`harness/…/BrowserRuntime.kt`, GPL-3.0) : mêmes appels, écrits en `globalThis.… = function`
 * parce que Swift exécute ce texte comme le corps d'une fonction (des déclarations y resteraient
 * locales). Ils remplacent ceux de `po_token.html`.
 */
internal val WATCH_PAGE_SCRIPT = """
globalThis.bgVmFunctions = null;
globalThis.poTokenMinter = null;
globalThis.loadBotGuard = function(challengeData) {
  var bgVm = window[challengeData.globalName];
  globalThis.bgVmFunctions = null;
  if (!bgVm || !bgVm.a) throw new Error("BotGuard VM is unavailable");
  var vmLoad = bgVm.a(challengeData.program, function(asyncSnapshotFunction, shutdownFunction, passEventFunction, checkCameraFunction) {
    globalThis.bgVmFunctions = { asyncSnapshotFunction: asyncSnapshotFunction, shutdownFunction: shutdownFunction,
      passEventFunction: passEventFunction, checkCameraFunction: checkCameraFunction };
  }, true, undefined, function() {}, [[], []], undefined, false,
    [function() {}, function() {}, function() {}, function() {}, function() {}]);
  return Promise.resolve(vmLoad).then(function() {
    return new Promise(function(resolve, reject) {
      var attempts = 0;
      var interval = setInterval(function() {
        if (globalThis.bgVmFunctions && globalThis.bgVmFunctions.asyncSnapshotFunction) { clearInterval(interval); resolve(globalThis.bgVmFunctions); }
        else if (++attempts >= 10000) { clearInterval(interval); reject(new Error("Timed out waiting for BotGuard snapshot")); }
      }, 1);
    });
  });
};
globalThis.bgSnapshot = function(vmFunctions, webPoSignalOutput) {
  return new Promise(function(resolve, reject) {
    try { vmFunctions.asyncSnapshotFunction(function(response) { resolve(response); },
      [undefined, undefined, webPoSignalOutput, undefined]); } catch (error) { reject(error); }
  });
};
globalThis.runBotGuard = function(challengeData) {
  var interpreter = challengeData.interpreterJavascript.privateDoNotAccessOrElseSafeScriptWrappedValue;
  if (!interpreter) throw new Error("BotGuard interpreter is unavailable");
  new Function(interpreter)();
  var webPoSignalOutput = [];
  return globalThis.loadBotGuard({ globalName: challengeData.globalName, program: challengeData.program })
    .then(function(vmFunctions) { return globalThis.bgSnapshot(vmFunctions, webPoSignalOutput); })
    .then(function(response) { return { webPoSignalOutput: webPoSignalOutput, botguardResponse: response }; });
};
globalThis.createPoTokenMinter = async function(webPoSignalOutput, integrityToken) {
  var getMinter = webPoSignalOutput[0];
  if (typeof getMinter !== "function") throw new Error("BotGuard minter factory is unavailable");
  globalThis.poTokenMinter = await getMinter(integrityToken);
  if (typeof globalThis.poTokenMinter !== "function") throw new Error("BotGuard minter is unavailable");
};
globalThis.obtainPoTokenAsync = async function(identifier) {
  if (!globalThis.poTokenMinter) throw new Error("BotGuard minter has not been initialized");
  var result = await globalThis.poTokenMinter(identifier);
  if (!(result instanceof Uint8Array)) throw new Error("BotGuard returned an invalid token");
  return result;
};
return 'ok';
"""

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
 * @param get la page de lecture et l'interpréteur (chemin [PoTokenChallenge.WATCH_PAGE]).
 * @param onTiming appelée après chaque jeton, pour le journal.
 */
internal class WebPoTokenProvider(
    private val page: () -> BotGuardPage?,
    private val post: BotGuardPost,
    private val get: BotGuardGet = { _, _ -> throw PoTokenException("pas de requête GET") },
    /** D'où vient le défi (lu à chaque nouvelle session, voir [PoTokenChallenge]). */
    private val challengeSource: () -> PoTokenChallenge = { PoTokenChallenge.CREATE },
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
    private var sessionChallenge = PoTokenChallenge.CREATE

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
                        activePage == null || sessionChallenge != challengeSource()
                    if (fresh) startSession(visitorData, videoId, steps)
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
    private suspend fun startSession(visitorData: String, videoId: String, steps: MutableList<String>) {
        reset()
        val source = challengeSource()
        val webPage = page() ?: throw PoTokenException("aucune page BotGuard fournie par l'app")
        var at = now()
        webPage.awaitLoad()
        activePage = webPage
        steps += "page ${now() - at} ms"

        at = now()
        val challenge = when (source) {
            PoTokenChallenge.CREATE -> parseChallengeData(post(CREATE_URL, "[ \"$BOTGUARD_REQUEST_KEY\" ]"))
            PoTokenChallenge.WATCH_PAGE -> watchPageChallenge(webPage, visitorData, videoId, steps)
        }
        steps += "défi ${now() - at} ms (${source.name})"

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
        when (source) {
            PoTokenChallenge.CREATE ->
                webPage.awaitRun("globalThis.integrityToken = ${integrity.tokenJavaScript}; return 'ok';")
            PoTokenChallenge.WATCH_PAGE ->
                webPage.awaitRun("await createPoTokenMinter(globalThis.webPoSignalOutput, ${integrity.tokenJavaScript}); return 'ok';")
        }
        sessionChallenge = source
        expiresAt = now() + integrity.lifetimeSeconds * 1000 - INTEGRITY_MARGIN_MS
        steps += "jeton d'intégrité ${now() - at} ms (valable ${integrity.lifetimeSeconds / 60} min)"

        at = now()
        sessionToken = mint(webPage, visitorData)
        sessionVisitor = visitorData
        steps += "jeton du visiteur ${now() - at} ms"
    }

    /**
     * Le défi du chemin [PoTokenChallenge.WATCH_PAGE], comme le banc d'essai d'innertubex : la page
     * de lecture de la vidéo (avec le visiteur, et SOCS=CAI, le refus des cookies non essentiels),
     * son défi et son EVENT_ID, puis l'interpréteur de BotGuard, téléchargé seulement depuis une
     * adresse de Google vérifiée par innertubex. Injecte aussi [WATCH_PAGE_SCRIPT] dans la page.
     */
    private suspend fun watchPageChallenge(
        webPage: BotGuardPage,
        visitorData: String,
        videoId: String,
        steps: MutableList<String>,
    ): String {
        var at = now()
        val html = get(
            "https://www.youtube.com/watch?v=$videoId",
            mapOf(
                "User-Agent" to BOTGUARD_USER_AGENT,
                "Accept" to "text/html",
                "X-Goog-Visitor-Id" to visitorData,
                "Cookie" to "SOCS=CAI",
            ),
        )
        val context = parseWebPageAttestationContext(html)
        steps += "page de lecture ${now() - at} ms"
        at = now()
        val interpreterUrl = requireTrustedAttestationInterpreterUrl(parseAttestationInterpreterUrl(context.challenge))
        val interpreter = get(interpreterUrl, mapOf("User-Agent" to BOTGUARD_USER_AGENT))
        steps += "interpréteur ${now() - at} ms"
        webPage.awaitRun(WATCH_PAGE_SCRIPT)
        // BotGuard lit l'EVENT_ID de la page dans la configuration de YouTube (yt.config_).
        webPage.awaitRun(
            "globalThis.yt = {config_: {EVENT_ID: ${Json.encodeToString(JsonPrimitive.serializer(), JsonPrimitive(context.eventId))}}}; " +
                "window.yt = globalThis.yt; return 'ok';"
        )
        return parseAttestationChallengeData(context.challenge, interpreter)
    }

    /** Fait fabriquer un PoToken pour [identifier] par la page. */
    private suspend fun mint(webPage: BotGuardPage, identifier: String): String {
        val bytes = webPage.awaitRun(
            when (sessionChallenge) {
                // obtainPoToken de po_token.html.
                PoTokenChallenge.CREATE ->
                    "return obtainPoToken(webPoSignalOutput, integrityToken, ${stringToU8(identifier)}).join(',');"
                // obtainPoTokenAsync de WATCH_PAGE_SCRIPT.
                PoTokenChallenge.WATCH_PAGE ->
                    "return Array.from(await obtainPoTokenAsync(${stringToU8(identifier)})).join(',');"
            }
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
        sessionChallenge = PoTokenChallenge.CREATE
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
