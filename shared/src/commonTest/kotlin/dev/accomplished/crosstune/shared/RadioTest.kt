package dev.accomplished.crosstune.shared

import com.zionhuang.innertube.YouTube
import com.zionhuang.innertube.models.WatchEndpoint
import com.zionhuang.innertube.models.response.NextResponse
import com.zionhuang.innertube.pages.NextResult
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

// La radio (Radio.kt), sans réseau. Trois réponses « next » de YouTube Music (client WEB_REMIX,
// sans compte ni visitorData) ont été enregistrées le 29 nov. 2026 pour « Harder, Better, Faster,
// Stronger » (src/commonTest/resources/next/) : l'onglet « À suivre » de la chanson, l'automix
// RDAMVM qu'il annonce, et la page suivante de cet automix. Nettoyées : ni responseContext
// (visitorData), ni paramètres de suivi, ni menus ; 12 titres gardés par page.
class RadioTest {
    private val json = Json { ignoreUnknownKeys = true; explicitNulls = false }

    private fun recorded(name: String, endpoint: WatchEndpoint): NextResult =
        YouTube.nextResult(json.decodeFromString<NextResponse>(fixture("next/$name.json")), endpoint)

    private val seed = WatchEndpoint(videoId = "gAjR4_CbPpQ")
    private val automix = WatchEndpoint(
        playlistId = "RDAMVMgAjR4_CbPpQ",
        params = "wAEB8gECeAHqBAtnQWpSNF9DYlBwUQ%3D%3D",
    )

    /** Ce que le faux serveur a reçu : (endpoint, continuation). */
    private val asked = mutableListOf<Pair<WatchEndpoint, String?>>()

    /**
     * Un faux YouTube.next : au départ, la chanson suivie de son automix, mis bout à bout comme le
     * fait YouTube.next ; avec un jeton, la page suivante enregistrée.
     */
    private val loader = RadioLoader { endpoint, continuation ->
        asked += endpoint to continuation
        if (continuation == null) {
            val first = recorded("radio-gAjR4_CbPpQ", endpoint)
            val more = recorded("automix-RDAMVMgAjR4_CbPpQ", automix)
            more.copy(items = first.items + more.items, currentIndex = first.currentIndex)
        } else {
            recorded("continuation-RDAMVMgAjR4_CbPpQ", endpoint)
        }
    }

    @Test
    fun laReponseDeLaChansonAnnonceUnAutomix() {
        // L'hypothèse de YouTube.next (et donc de la radio) : la chanson seule, sans suite propre.
        val first = recorded("radio-gAjR4_CbPpQ", seed)
        assertEquals(listOf("gAjR4_CbPpQ"), first.items.map { it.id })
        assertEquals(0, first.currentIndex)
        assertNull(first.continuation)
    }

    @Test
    fun laRadioDonneLesTitresSuivantsSansLaChansonDeDepart() = runTest {
        val page = loader.start("gAjR4_CbPpQ")
        assertEquals(12, page.items.size)
        assertFalse(page.items.any { it.videoId == "gAjR4_CbPpQ" })
        val first = page.items.first()
        assertEquals("6S3ISlvlEbs", first.videoId)
        assertEquals("Daft Punk - Crescendolls (Official Video)", first.title)
        assertEquals(listOf("Daft Punk"), first.artists)
        assertTrue(first.durationSeconds > 0)
        assertTrue(first.thumbnailUrl.startsWith("https://"))
        // Tous les titres ont ce qu'il faut pour être lus et affichés.
        page.items.forEach {
            assertEquals(11, it.videoId.length)
            assertTrue(it.title.isNotEmpty() && it.artists.isNotEmpty() && it.durationText.isNotEmpty())
        }
    }

    @Test
    fun laSuiteSeDemandeAvecLAutomixEtSonJeton() = runTest {
        val page = loader.start("gAjR4_CbPpQ")
        val continuation = assertNotNull(page.continuation)
        loader.more(continuation)
        val (endpoint, token) = asked.last()
        // Le jeton va avec l'automix, pas avec la chanson de départ.
        assertEquals("RDAMVMgAjR4_CbPpQ", endpoint.playlistId)
        assertEquals("wAEB8gECeAHqBAtnQWpSNF9DYlBwUQ%3D%3D", endpoint.params)
        assertTrue(token!!.startsWith("CDIS"))
    }

    @Test
    fun laPageSuivanteNeRedonnePasLesTitresDejaVus() = runTest {
        val first = loader.start("gAjR4_CbPpQ")
        val second = loader.more(first.continuation!!)
        val firstIds = first.items.map { it.videoId }.toSet()
        val secondIds = second.items.map { it.videoId }
        // La page enregistrée en contient 12, dont 4 déjà dans la première.
        assertEquals(8, secondIds.size)
        assertTrue(secondIds.none { it in firstIds || it == "gAjR4_CbPpQ" })
        assertEquals("sOS9aOIXPEk", secondIds.first())
        // Et la suite continue : un nouveau jeton, qui retient les 1 + 12 + 8 titres vus.
        val next = assertNotNull(second.continuation)
        assertEquals(21, next.seen.size)
    }

    @Test
    fun uneReponseSansSuiteTermineLaRadio() = runTest {
        val empty = RadioLoader { endpoint, _ -> NextResult(items = emptyList(), continuation = null, endpoint = endpoint) }
        val page = empty.start("gAjR4_CbPpQ")
        assertTrue(page.items.isEmpty())
        assertNull(page.continuation)
    }
}
