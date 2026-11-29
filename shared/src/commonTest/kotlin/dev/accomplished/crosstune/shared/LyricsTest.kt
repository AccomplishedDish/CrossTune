package dev.accomplished.crosstune.shared

import com.dd3boh.lrclib.models.Track
import com.dd3boh.outertune.lyrics.LyricsMatch
import com.dd3boh.outertune.lyrics.LyricsQuery
import com.zionhuang.innertube.YouTube
import com.zionhuang.innertube.models.WatchEndpoint
import com.zionhuang.innertube.models.response.NextResponse
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

// La recherche des paroles (Lyrics.kt), sans réseau. Les réponses de LRCLIB
// (src/commonTest/resources/lrclib/) sont au format de https://lrclib.net/docs, mais les chansons,
// les artistes et les paroles sont inventés : « Lumière du Nord » des « Inventés » existe en
// plusieurs versions (longue, en public, par un autre groupe, sans temps), pour vérifier que la
// bonne est choisie.
class LyricsTest {
    private val json = Json { ignoreUnknownKeys = true }
    private val lumiere: List<Track> = json.decodeFromString(fixture("lrclib/search-lumiere-du-nord.json"))
    private val ventCalme: List<Track> = json.decodeFromString(fixture("lrclib/search-vent-calme.json"))

    /** Ce que le faux LRCLIB a reçu : « exact:titre|artiste|durée » ou « search:titre|artiste ». */
    private val asked = mutableListOf<String>()
    private var youtubeAsked = 0

    private fun finder(
        exact: (String, String, Int) -> Track? = { _, _, _ -> null },
        search: (String, String) -> List<Track> = { _, _ -> lumiere },
        youtube: (String) -> String? = { null },
    ) = LyricsFinder(
        exact = { t, a, d -> asked += "exact:$t|$a|$d"; exact(t, a, d) },
        search = { t, a -> asked += "search:$t|$a"; search(t, a) },
        youtube = { id -> youtubeAsked++; youtube(id) },
    )

    private fun query(title: String, duration: Int, artists: List<String> = listOf("Les Inventés")) =
        LyricsQuery(id = "abc", title = title, artists = artists, duration = duration)

    @Test
    fun laVersionSynchroniseeDeLaBonneDureeEstChoisie() = runTest {
        val result = assertNotNull(finder().find(query("Lumière du Nord (Remastered 2011)", duration = 213)))
        assertTrue(result.isSynced)
        assertEquals("LRCLIB", result.source)
        // L'entrée de 214 s (« Lumiere » sans accent), pas la longue, ni celle en public, ni celle
        // d'un autre groupe. Ses lignes sont analysées : deux temps pour le refrain, la pause.
        assertEquals(
            listOf(
                LyricsLine(12_400, "Sur la route du nord"),
                LyricsLine(15_900, "Les phares dans le brouillard"),
                LyricsLine(19_050, "On suit la lumière"),
                LyricsLine(24_000, ""),
                LyricsLine(31_200, "Un matin tranquille"),
                LyricsLine(62_500, "On suit la lumière"),
                LyricsLine(70_000, ""),
            ),
            result.lines,
        )
        // Le titre est cherché nettoyé : sans « (Remastered 2011) ».
        assertEquals("exact:Lumière du Nord|Les Inventés|213", asked.first())
        assertEquals(0, youtubeAsked, "LRCLIB a répondu : YouTube n'est pas interrogé")
    }

    @Test
    fun featEtArtisteEnTeteSontRetiresDuTitre() = runTest {
        finder().find(query("Les Inventés - Lumière du Nord (feat. Invitée)", duration = 214, listOf("Les Inventés", "Invitée")))
        // Tous les artistes ensemble d'abord, puis le premier seul (InterTune).
        assertEquals(
            listOf(
                "exact:Lumière du Nord|Les Inventés, Invitée|214",
                "search:Lumière du Nord|Les Inventés, Invitée",
            ),
            asked,
            "des paroles synchronisées dès la première recherche : on s'arrête là",
        )
    }

    @Test
    fun laVersionEnPublicNEstDonneeQuAuTitreEnPublic() = runTest {
        val live = assertNotNull(finder().find(query("Lumière du Nord (Live)", duration = 214)))
        assertEquals(listOf(LyricsLine(5_000, "En public")), live.lines)
    }

    @Test
    fun tropLoinEnDureePourDesTempsMaisAssezPourDesParolesSimples() = runTest {
        // 222 s : à 8 s de la version synchronisée (au-delà de 3 s), à 6 s de la version simple.
        val result = assertNotNull(finder().find(query("Lumière du Nord", duration = 222)))
        assertFalse(result.isSynced)
        assertEquals(listOf("Sur la route du nord", "On suit la lumière"), result.lines.map { it.text })
    }

    @Test
    fun desParolesSimplesDeLaRechercheExacteNArretentPasLaRecherche() = runTest {
        val plainOnly = lumiere.single { it.id == 105 }.copy(duration = 214.0)
        val result = assertNotNull(finder(exact = { _, _, _ -> plainOnly }).find(query("Lumière du Nord", duration = 214)))
        assertTrue(result.isSynced, "la recherche large avait des paroles synchronisées")
    }

    @Test
    fun uneRechercheExacteEnPanneNEmpechePasLaRechercheLarge() = runTest {
        val result = finder(exact = { _, _, _ -> error("503") }).find(query("Lumière du Nord", duration = 214))
        assertTrue(assertNotNull(result).isSynced)
    }

    @Test
    fun sansRienSurLrcLibOnPrendLesParolesDeYouTube() = runTest {
        val result = finder(search = { _, _ -> emptyList() }, youtube = { "Première ligne\n\nDeuxième ligne\n" })
            .find(query("Titre inconnu", duration = 200))
        assertNotNull(result)
        assertFalse(result.isSynced)
        assertEquals("YouTube Music", result.source)
        assertEquals(listOf("Première ligne", "", "Deuxième ligne"), result.lines.map { it.text })
    }

    @Test
    fun personneNAdeParolesDonneNull() = runTest {
        assertNull(finder(search = { _, _ -> emptyList() }).find(query("Titre inconnu", duration = 200)))
        assertEquals(1, youtubeAsked)
    }

    @Test
    fun unTitreInstrumentalEstSignale() = runTest {
        val result = assertNotNull(finder(search = { _, _ -> ventCalme }).find(query("Vent Calme", duration = 181)))
        assertTrue(result.isInstrumental)
        assertTrue(result.lines.isEmpty())
        assertEquals(0, youtubeAsked)
    }

    @Test
    fun unePanneDeLrcLibSansAutreReponseEstUneErreur() = runTest {
        assertFailsWith<IllegalStateException> {
            finder(search = { _, _ -> error("pas de réseau") }).find(query("Lumière du Nord", duration = 214))
        }
        // Mais si YouTube a des paroles, elles sont données.
        val result = finder(search = { _, _ -> error("pas de réseau") }, youtube = { "Une ligne" })
            .find(query("Lumière du Nord", duration = 214))
        assertEquals("YouTube Music", assertNotNull(result).source)
    }

    @Test
    fun lesNomsSontComparesSansAccentsNiPonctuation() {
        assertEquals("lumiere du nord and co", LyricsMatch.normalise("Lumière du Nord & Co."))
        assertTrue(LyricsMatch.titleMatches("Lumière du Nord (Radio Edit)", "Lumiere du nord"))
        assertFalse(LyricsMatch.titleMatches("Lumière du Nord (Acoustic)", "Lumière du Nord"))
        assertTrue(LyricsMatch.artistMatches(listOf("Les Inventés"), "Les Inventés & Invitée"))
        assertFalse(LyricsMatch.artistMatches(listOf("Les Inventés"), "Autre Groupe"))
    }

    /** La réponse « next » enregistrée (RadioTest) a bien l'onglet « Paroles » que suit le repli YouTube. */
    @Test
    fun laPageASuivreDonneLeLienDesParolesYouTube() {
        val response = Json { ignoreUnknownKeys = true; explicitNulls = false }
            .decodeFromString<NextResponse>(fixture("next/radio-gAjR4_CbPpQ.json"))
        val endpoint = assertNotNull(YouTube.nextResult(response, WatchEndpoint(videoId = "gAjR4_CbPpQ")).lyricsEndpoint)
        assertTrue(endpoint.browseId.startsWith("MPLY"), endpoint.browseId)
    }
}
