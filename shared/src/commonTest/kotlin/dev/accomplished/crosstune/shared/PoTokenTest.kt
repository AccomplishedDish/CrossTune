package dev.accomplished.crosstune.shared

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.io.encoding.Base64
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

// Le PoToken (PoToken.kt), sans réseau ni WebView : une fausse page qui répond comme po_token.html
// et de fausses requêtes Create et GenerateIT. Les valeurs sont inventées.
class PoTokenTest {
    /** Le défi tel que Create le renvoie, une fois « débrouillé » (valeurs inventées). */
    private val challenge = """["msg-1",[null,"var vm={a:1};"],[null,"//www.google.com/js/th/abc.js"],"hash-1","program-1","vmGlobal",null,"blob-1"]"""

    @Test
    fun leDefiEnClairEstLu() {
        val parsed = Json.parseToJsonElement(parseChallengeData("[$challenge]")).jsonObject
        assertEquals("msg-1", parsed["messageId"]!!.jsonPrimitive.content)
        assertEquals("program-1", parsed["program"]!!.jsonPrimitive.content)
        assertEquals("vmGlobal", parsed["globalName"]!!.jsonPrimitive.content)
        assertEquals("blob-1", parsed["clientExperimentsStateBlob"]!!.jsonPrimitive.content)
        val js = parsed["interpreterJavascript"]!!.jsonObject
        assertEquals("var vm={a:1};", js["privateDoNotAccessOrElseSafeScriptWrappedValue"]!!.jsonPrimitive.content)
    }

    @Test
    fun leDefiBrouilleEstDebrouille() {
        // Brouillage de YouTube : chaque octet diminué de 97, puis base64 « URL ».
        val bytes = challenge.encodeToByteArray().map { (it - 97).toByte() }.toByteArray()
        val scrambled = Base64.UrlSafe.encode(bytes)
        val parsed = Json.parseToJsonElement(parseChallengeData("""[null,"$scrambled"]""")).jsonObject
        assertEquals("hash-1", parsed["interpreterHash"]!!.jsonPrimitive.content)
        assertEquals("vmGlobal", parsed["globalName"]!!.jsonPrimitive.content)
    }

    /** Une page qui répond comme po_token.html ; le jeton d'un identifiant est sa longueur en octets. */
    private class FakePage : BotGuardPage {
        val scripts = mutableListOf<String>()
        var loads = 0
        var closes = 0
        var hang = false
        var failBotGuard = false

        override fun load(completion: (String?) -> Unit) {
            loads++
            completion(null)
        }

        override fun run(script: String, completion: (String?, String?) -> Unit) {
            scripts += script
            when {
                hang -> Unit // ne répond jamais
                script == WATCH_PAGE_SCRIPT || "globalThis.yt =" in script -> completion("ok", null)
                "createPoTokenMinter(" in script -> completion("ok", null)
                "obtainPoToken" in script && "runBotGuard" !in script -> {
                    val count = script.substringAfter("Uint8Array([").substringBefore("])").split(',').size
                    completion("1,2,$count", null)
                }
                "runBotGuard" in script -> if (failBotGuard) completion(null, "VM not found") else completion("bg-response", null)
                "integrityToken =" in script -> completion("ok", null)
                "obtainPoToken" in script -> {
                    // Le nombre d'octets de l'identifiant, d'après « new Uint8Array([..]) ».
                    val count = script.substringAfter("Uint8Array([").substringBefore("])").split(',').size
                    completion("1,2,$count", null)
                }
                else -> completion(null, "script inattendu")
            }
        }

        override fun close() {
            closes++
        }
    }

    private val posts = mutableListOf<String>()
    private val gets = mutableListOf<String>()
    private var clock = 0L

    /** Une page de lecture réduite à ce qu'en lit innertubex : l'EVENT_ID et le défi (inventés). */
    private val watchPage = """ytcfg.set({"EVENT_ID":"evt-1"}); window.ytAtN({R:'{"bgChallenge":{"interpreterUrl":""" +
        """{"privateDoNotAccessOrElseTrustedResourceUrlWrappedValue":"//www.google.com/js/th/abcdefghijklmnopqrstuvwxyz.js"},""" +
        """"interpreterHash":"hash-2","program":"program-2","globalName":"vmGlobal2"}}'});"""

    private fun provider(
        page: BotGuardPage?,
        lifetimeSeconds: Long = 3600,
        timeoutMs: Long = PO_TOKEN_TIMEOUT_MS,
        source: PoTokenChallenge = PoTokenChallenge.CREATE,
    ) =
        WebPoTokenProvider(
            page = { page },
            get = { url, headers ->
                gets += url
                assertEquals(BOTGUARD_USER_AGENT, headers["User-Agent"])
                if ("/watch" in url) watchPage else "var vm2 = {};"
            },
            challengeSource = { source },
            post = { url, body ->
                posts += url.substringAfterLast('/')
                if (url.endsWith("Create")) "[$challenge]"
                else {
                    assertTrue("bg-response" in body)
                    """["AQID",$lifetimeSeconds,"x"]"""
                }
            },
            now = { clock },
            timeoutMs = timeoutMs,
        )

    @Test
    fun unJetonParVideoEtLeJetonDuVisiteurEnCache() = runTest {
        val page = FakePage()
        val tokens = provider(page)
        val first = assertNotNull(tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null))
        // Le jeton de la vidéo : 11 octets (« 1,2,11 ») ; celui du visiteur : 11 octets aussi.
        assertEquals(Base64.UrlSafe.encode(byteArrayOf(1, 2, 11)), first.streamingDataToken)
        assertEquals("CgtVISITOR1", first.visitorData)
        assertEquals(listOf("Create", "GenerateIT"), posts)

        val second = assertNotNull(tokens.getPoToken("bbbbbbbbbbb", "CgtVISITOR1", null))
        assertEquals(first.playerRequestToken, second.playerRequestToken)
        // Pas de nouvelle session : ni page rechargée, ni requête BotGuard.
        assertEquals(1, page.loads)
        assertEquals(2, posts.size)
        assertNull(tokens.lastError)
    }

    @Test
    fun leDefiDeLaPageDeLectureSuitLeCheminDInnertubex() = runTest {
        val page = FakePage()
        val tokens = provider(page, source = PoTokenChallenge.WATCH_PAGE)
        val result = assertNotNull(tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null))
        assertEquals(Base64.UrlSafe.encode(byteArrayOf(1, 2, 11)), result.streamingDataToken)
        // La page de lecture de la vidéo, puis l'interpréteur de Google ; Create n'est pas demandé.
        assertEquals(
            listOf("https://www.youtube.com/watch?v=aaaaaaaaaaa", "https://www.google.com/js/th/abcdefghijklmnopqrstuvwxyz.js"),
            gets,
        )
        assertEquals(listOf("GenerateIT"), posts)
        // Le script d'innertubex est injecté, l'EVENT_ID donné, puis le jeton fabriqué par sa fonction.
        assertTrue(page.scripts.first() == WATCH_PAGE_SCRIPT)
        assertTrue(page.scripts.any { "evt-1" in it })
        val botguard = page.scripts.first { "await runBotGuard" in it }
        assertTrue("program-2" in botguard && "var vm2" in botguard, botguard)
        assertTrue(page.scripts.any { "createPoTokenMinter(" in it })
        assertTrue(page.scripts.last().contains("obtainPoTokenAsync"))
    }

    @Test
    fun changerDeDefiRelanceLaSession() = runTest {
        val page = FakePage()
        var source = PoTokenChallenge.CREATE
        val tokens = WebPoTokenProvider(
            page = { page },
            post = { url, _ -> if (url.endsWith("Create")) "[$challenge]" else """["AQID",3600]""" },
            get = { url, _ -> if ("/watch" in url) watchPage else "var vm2 = {};" },
            challengeSource = { source },
        )
        tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null)
        source = PoTokenChallenge.WATCH_PAGE
        tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null)
        assertEquals(2, page.loads)
    }

    @Test
    fun unAutreVisiteurOuLExpirationRelanceLaSession() = runTest {
        val page = FakePage()
        val tokens = provider(page, lifetimeSeconds = 3600)
        tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null)
        tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR2", null)
        assertEquals(2, page.loads)
        // 1 h de vie, moins 10 min de marge : à 51 min, la session est refaite.
        clock += 51 * 60 * 1000L
        tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR2", null)
        assertEquals(3, page.loads)
        assertEquals(6, posts.size)
    }

    @Test
    fun sansPagePasDeJetonEtUneErreurClaire() = runTest {
        val tokens = provider(null)
        assertNull(tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null))
        assertTrue("aucune page" in tokens.lastError!!, tokens.lastError)
    }

    @Test
    fun uneErreurDeBotGuardDetruitLaPage() = runTest {
        val page = FakePage().apply { failBotGuard = true }
        val tokens = provider(page)
        assertNull(tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null))
        assertTrue("VM not found" in tokens.lastError!!, tokens.lastError)
        assertEquals(1, page.closes)
        // La suivante repart de zéro.
        page.failBotGuard = false
        assertNotNull(tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null))
        assertEquals(2, page.loads)
    }

    @Test
    fun unePageMuetteEstAbandonneeApresLeDelai() = runTest {
        val page = FakePage().apply { hang = true }
        val tokens = provider(page, timeoutMs = 5_000)
        val result = CompletableDeferred<Any?>()
        result.complete(tokens.getPoToken("aaaaaaaaaaa", "CgtVISITOR1", null))
        assertNull(result.await())
        assertTrue("délai" in tokens.lastError!!, tokens.lastError)
        assertEquals(1, page.closes)
    }
}
