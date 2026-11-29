// CrossTune : tests sans réseau de la recherche (étape 5). Les réponses de YouTube Music ont été
// enregistrées une fois (29 nov. 2026, hl=en) dans src/commonTest/resources/search/, sans
// visitorData ni responseContext. MockEngine les renvoie à la place du vrai serveur, et on vérifie
// ce que les parseurs (pages/SearchPage.kt, YouTube.search, YouTube.searchSuggestions) en tirent.
// Ces tests tournent sur la JVM et sur le simulateur iOS (./gradlew :innertube:allTests).
package com.zionhuang.innertube

import com.zionhuang.innertube.models.SongItem
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.MockRequestHandleScope
import io.ktor.client.engine.mock.respond
import io.ktor.client.request.HttpRequestData
import io.ktor.client.request.HttpResponseData
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.content.TextContent
import io.ktor.http.headersOf
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SearchParsingTest {
    /** Les requêtes reçues par le faux serveur, pour vérifier ce qui part. */
    private val requests = mutableListOf<HttpRequestData>()

    /** Branche un MockEngine qui répond [fixturePath] à toute requête. */
    private fun answerWith(fixturePath: String) {
        YouTube.innerTube.testEngine = MockEngine { request ->
            requests += request
            respondJson(fixture(fixturePath))
        }
    }

    private fun MockRequestHandleScope.respondJson(body: String): HttpResponseData =
        respond(body, HttpStatusCode.OK, headersOf(HttpHeaders.ContentType, "application/json"))

    private val HttpRequestData.bodyText: String get() = (body as TextContent).text

    @AfterTest
    fun reset() {
        YouTube.innerTube.testEngine = null
    }

    @Test
    fun searchSongsReadsTitlesArtistsDurationsAndThumbnails() = runTest {
        answerWith("search/search-daft-punk-songs.json")

        val result = YouTube.search("daft punk", YouTube.SearchFilter.FILTER_SONG).getOrThrow()

        assertEquals(20, result.items.size)
        val songs = result.items.filterIsInstance<SongItem>()
        assertEquals(result.items.size, songs.size, "le filtre « chansons » ne renvoie que des chansons")

        val first = songs.first()
        assertEquals("Derezzed (Remixed by The Glitch Mob)", first.title)
        assertEquals(listOf("Daft Punk"), first.artists.map { it.name })
        assertEquals(4 * 60 + 23, first.duration)
        assertEquals("TRON: Legacy Reconfigured", first.album?.name)

        val harder = songs.first { it.title == "Harder, Better, Faster, Stronger" }
        assertEquals(3 * 60 + 47, harder.duration)

        for (song in songs) {
            assertEquals(11, song.id.length, "un videoId YouTube a 11 caractères : ${song.id}")
            assertTrue(song.thumbnail.startsWith("https://"), "pochette : ${song.thumbnail}")
            assertTrue(song.artists.isNotEmpty(), "artistes de ${song.title}")
        }
        // La suite des résultats, pour une page suivante.
        assertTrue(result.continuation != null)
    }

    @Test
    fun searchSendsTheQueryAndTheSongFilter() = runTest {
        answerWith("search/search-daft-punk-songs.json")

        YouTube.search("daft punk", YouTube.SearchFilter.FILTER_SONG).getOrThrow()

        val request = requests.single()
        assertEquals("/youtubei/v1/search", request.url.encodedPath)
        assertTrue("\"query\":\"daft punk\"" in request.bodyText, request.bodyText)
        assertTrue(YouTube.SearchFilter.FILTER_SONG.value in request.bodyText, request.bodyText)
        assertEquals("WEB_REMIX", Regex("\"clientName\":\"([A-Z_]+)\"").find(request.bodyText)?.groupValues?.get(1))
    }

    @Test
    fun searchSuggestionsReadsQueriesAndRecommendedItems() = runTest {
        answerWith("search/suggestions-daft-p.json")

        val suggestions = YouTube.searchSuggestions("daft p").getOrThrow()

        assertEquals(
            listOf(
                "daft punk",
                "daft punk harder better faster stronger",
                "daft punk around the world",
                "daft punk one more time",
                "daft punk veridis quo",
                "daft punk alive 2007",
            ),
            suggestions.queries,
        )
        assertTrue(suggestions.recommendedItems.isNotEmpty())
        assertEquals("/youtubei/v1/music/get_search_suggestions", requests.single().url.encodedPath)
        assertTrue("\"input\":\"daft p\"" in requests.single().bodyText)
    }

    @Test
    fun aServerErrorBecomesAFailure() = runTest {
        YouTube.innerTube.testEngine = MockEngine { respond("", HttpStatusCode.InternalServerError) }

        assertTrue(YouTube.search("daft punk", YouTube.SearchFilter.FILTER_SONG).isFailure)
    }
}
