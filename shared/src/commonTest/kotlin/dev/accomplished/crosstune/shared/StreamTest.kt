package dev.accomplished.crosstune.shared

import com.zionhuang.innertube.YouTube
import com.zionhuang.innertube.models.YouTubeClient
import com.zionhuang.innertube.models.response.PlayerResponse
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

// La résolution d'une adresse audio (Stream.kt), sans réseau. La réponse player de VISIONOS pour
// « Harder, Better, Faster, Stronger » a été enregistrée une fois (29 nov. 2026) dans
// src/commonTest/resources/player/, puis nettoyée : ni visitorData, ni suivi, et des adresses
// factices (les vraies contiennent l'adresse IP de la machine qui les a demandées).
// Ces tests tournent sur la JVM et sur le simulateur iOS (./gradlew :shared:allTests).
class StreamTest {
    private val recorded: PlayerResponse =
        YouTube.decodePlayerAnswer(fixture("player/visionos-gAjR4_CbPpQ.json"))

    /** Une réponse de refus, comme YouTube en envoie au client qu'il soupçonne d'être un robot. */
    private val refused: PlayerResponse = YouTube.decodePlayerAnswer(
        """{"responseContext":{"visitorData":"CgtNEUF"},
           "playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm you're not a bot"}}"""
    )

    /** La réponse du client qui fournit le visitorData : seul son responseContext compte. */
    private val visitorAnswer: PlayerResponse = YouTube.decodePlayerAnswer(
        """{"responseContext":{"visitorData":"CgtVISITOR"},"playabilityStatus":{"status":"OK"}}"""
    )

    /** La même réponse, avec seulement les formats audio qui passent [keep]. */
    private fun recordedWith(keep: (PlayerResponse.StreamingData.Format) -> Boolean) = recorded.copy(
        streamingData = recorded.streamingData!!.copy(
            adaptiveFormats = recorded.streamingData!!.adaptiveFormats.filter { !it.isAudio || keep(it) }
        )
    )

    /** Ce que le faux serveur a reçu : (client, visitorData). */
    private val asked = mutableListOf<Pair<String, String?>>()
    private var clock = 1_000_000L

    /**
     * Un résolveur branché sur un faux serveur : [answers] donne la réponse de chaque client (par
     * libellé), [checks] dit si l'adresse d'un client passe la vérification.
     */
    private fun resolver(
        answers: (String) -> PlayerResponse,
        checks: (String) -> Boolean = { true },
        visitorData: String? = null,
    ) = StreamResolver(
        fetchPlayer = { client, _, visitor ->
            val label = label(client)
            asked += label to visitor
            if (client == YouTubeClient.ANDROID_VR_NO_AUTH) visitorAnswer else answers(label)
        },
        check = { stream -> checks(stream.clientName) },
        now = { clock },
        visitorData = visitorData,
    )

    private fun label(client: YouTubeClient) = when (client) {
        YouTubeClient.VISIONOS_1_04 -> "VISIONOS_1_04"
        YouTubeClient.VISIONOS_SAFARI -> "VISIONOS_SAFARI"
        else -> client.clientName
    }

    // --- Sélection du format ---

    @Test
    fun lItag140EstChoisi() {
        val format = selectAudioFormat(recorded.streamingData!!.adaptiveFormats)!!
        assertEquals(140, format.itag)
        assertTrue(format.mimeType.startsWith("audio/mp4"))
    }

    @Test
    fun sans140UnAutreMp4EstChoisiJamaisLeWebm() {
        val formats = recordedWith { it.itag != 140 }.streamingData!!.adaptiveFormats
        // Restent : 139 (MP4, 50 kb/s) et 249/250/251 (Opus en WebM, de plus haut débit).
        assertEquals(139, selectAudioFormat(formats)!!.itag)
    }

    @Test
    fun duWebmSeulNeDonneRien() {
        val formats = recordedWith { it.mimeType.startsWith("audio/webm") }.streamingData!!.adaptiveFormats
        assertNull(selectAudioFormat(formats))
    }

    @Test
    fun unFormatSansAdresseDirecteEstIgnore() {
        // Un format qui n'a qu'un signatureCipher demande le déchiffrement des clients web (étape 10).
        val formats = recorded.streamingData!!.adaptiveFormats.map { if (it.itag == 140) it.copy(url = null) else it }
        assertEquals(139, selectAudioFormat(formats)!!.itag)
    }

    // --- Ordre des clients et refus ---

    @Test
    fun visionosRepondDOffice() = runTest {
        val stream = resolver(answers = { recorded }).resolve("gAjR4_CbPpQ")
        assertEquals("VISIONOS", stream.clientName)
        assertEquals(140, stream.itag)
        assertEquals(3_607_779L, stream.contentLength)
        assertEquals(222_865L, stream.durationMs)
        assertEquals(clock + 21540 * 1000L, stream.expiresAtEpochMs)
        assertEquals(mapOf("User-Agent" to YouTubeClient.VISIONOS.userAgent), stream.headers)
        // Sans visitorData, on en obtient d'abord un (ANDROID_VR), puis VISIONOS le reçoit.
        assertEquals(listOf("ANDROID_VR" to null, "VISIONOS" to "CgtVISITOR"), asked)
    }

    @Test
    fun lesClientsSontEssayesDansLOrdreDInterTune() = runTest {
        // VISIONOS refusé, sa première autre identité sans MP4, la seconde refusée à la vérification :
        // c'est IOS, le dernier, qui fournit l'adresse.
        val stream = resolver(
            answers = { name ->
                when (name) {
                    "VISIONOS" -> refused
                    "VISIONOS_1_04" -> recordedWith { it.mimeType.startsWith("audio/webm") }
                    else -> recorded
                }
            },
            checks = { name -> name != "VISIONOS_SAFARI" },
            visitorData = "CgtANCIEN",
        ).resolve("gAjR4_CbPpQ")
        assertEquals("IOS", stream.clientName)
        assertEquals(mapOf("User-Agent" to YouTubeClient.IOS.userAgent), stream.headers)
        assertEquals(listOf("VISIONOS", "VISIONOS_1_04", "VISIONOS_SAFARI", "IOS"), asked.map { it.first })
    }

    @Test
    fun toutRefuseDonneUneErreurQuiDitPourquoi() = runTest {
        val error = assertFailsWith<StreamUnavailableException> {
            resolver(answers = { refused }, visitorData = "CgtANCIEN").resolve("gAjR4_CbPpQ")
        }
        // Avec un visitorData ancien, on recommence une fois avec un neuf : 2 × 4 clients.
        assertEquals(
            listOf("VISIONOS", "VISIONOS_1_04", "VISIONOS_SAFARI", "IOS", "ANDROID_VR") +
                listOf("VISIONOS", "VISIONOS_1_04", "VISIONOS_SAFARI", "IOS"),
            asked.map { it.first },
        )
        assertTrue(asked.drop(5).all { it.second == "CgtVISITOR" })
        assertEquals(8, error.attempts.size)
        assertTrue(error.attempts.first().startsWith("VISIONOS : refusé (LOGIN_REQUIRED"), error.attempts.first())
    }

    @Test
    fun uneErreurReseauPasseAuClientSuivant() = runTest {
        val stream = resolver(
            answers = { name -> if (name == "VISIONOS") throw IllegalStateException("hors ligne") else recorded },
            visitorData = "CgtANCIEN",
        ).resolve("gAjR4_CbPpQ")
        assertEquals("VISIONOS_1_04", stream.clientName)
    }

    // --- Cache ---

    @Test
    fun lAdresseEstGardeeJusquAPeuAvantSonExpiration() = runTest {
        val resolver = resolver(answers = { recorded }, visitorData = "CgtANCIEN")
        val first = resolver.resolve("gAjR4_CbPpQ")
        assertEquals(1, asked.size)

        clock = first.expiresAtEpochMs - EXPIRY_MARGIN_MS - 1
        val cached = resolver.resolve("gAjR4_CbPpQ")
        assertEquals(first.url, cached.url)
        assertTrue(cached.fromCache)
        assertEquals(0, cached.fetchMs + cached.checkMs)
        assertEquals(1, asked.size, "encore valide : pas de nouvelle requête")

        clock = first.expiresAtEpochMs - EXPIRY_MARGIN_MS
        resolver.resolve("gAjR4_CbPpQ")
        assertEquals(2, asked.size, "presque expirée : on redemande")
    }

    @Test
    fun oublierUneAdresseLaRedemande() = runTest {
        val resolver = resolver(answers = { recorded }, visitorData = "CgtANCIEN")
        resolver.resolve("gAjR4_CbPpQ")
        resolver.forget("gAjR4_CbPpQ")
        resolver.resolve("gAjR4_CbPpQ")
        assertEquals(2, asked.size)
    }

    @Test
    fun deuxDemandesSimultaneesNeFontQuUneRequete() = runTest {
        val resolver = resolver(answers = { recorded }, visitorData = "CgtANCIEN")
        // La préparation du titre suivant et un toucher sur « Suivant » au même moment.
        val both = listOf(async { resolver.resolve("gAjR4_CbPpQ") }, async { resolver.resolve("gAjR4_CbPpQ") }).awaitAll()
        assertEquals(1, asked.size, "la seconde demande attend la première")
        assertEquals(both[0].url, both[1].url)
    }
}
