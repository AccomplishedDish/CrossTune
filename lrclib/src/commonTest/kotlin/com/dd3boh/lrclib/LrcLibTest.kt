package com.dd3boh.lrclib

import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.MockRequestHandleScope
import io.ktor.client.engine.mock.respond
import io.ktor.client.plugins.ClientRequestException
import io.ktor.client.plugins.ServerResponseException
import io.ktor.client.request.HttpRequestData
import io.ktor.client.request.HttpResponseData
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * Tests de [LrcLib] sans réseau : le client est construit sur le MockEngine de Ktor, qui répond
 * aux requêtes avec le JSON écrit ci-dessous (au format de https://lrclib.net/docs). Ces tests
 * sont dans commonTest, donc ils tournent sur la JVM et sur le simulateur iOS.
 */
class LrcLibTest {
    /** Les requêtes reçues par le faux serveur, pour vérifier ce que LrcLib a demandé. */
    private val requests = mutableListOf<HttpRequestData>()

    /** Remplace le client de LrcLib par un client dont le serveur est [handler]. */
    private fun mockServer(handler: suspend MockRequestHandleScope.(HttpRequestData) -> HttpResponseData) {
        LrcLib.client = LrcLib.createClient(
            MockEngine { request ->
                requests += request
                handler(request)
            },
        )
    }

    private fun MockRequestHandleScope.json(body: String, status: HttpStatusCode = HttpStatusCode.OK) =
        respond(body, status, headersOf(HttpHeaders.ContentType, "application/json"))

    @AfterTest
    fun tearDown() {
        LrcLib.client.close()
    }

    @Test
    fun getLyricsReturnsTheSyncedLyricsOfTheEntryMatchingTheDuration() = runTest {
        mockServer { json(SEARCH_RESPONSE) }

        val result = LrcLib.getLyrics(title = "Night Drive", artist = "The Test Band", duration = 214)

        // L'entrée de 214 s est choisie, pas la version longue de 305 s ni celle sans paroles.
        assertEquals(SYNCED_LYRICS, result.getOrThrow())

        val request = requests.single()
        assertEquals("lrclib.net", request.url.host)
        assertEquals("/api/search", request.url.encodedPath)
        assertEquals("Night Drive", request.url.parameters["track_name"])
        assertEquals("The Test Band", request.url.parameters["artist_name"])
        assertNull(request.url.parameters["album_name"])
    }

    @Test
    fun getAllLyricsListsTimedLyricsClosestToTheDurationFirst() = runTest {
        mockServer { json(SEARCH_RESPONSE) }

        val found = mutableListOf<String>()
        LrcLib.getAllLyrics("Night Drive", "The Test Band", duration = 300) { found += it }

        // L'entrée instrumentale (sans syncedLyrics) est écartée ; 305 s est plus proche de 300 s.
        assertEquals(listOf(EXTENDED_SYNCED_LYRICS, SYNCED_LYRICS), found)
    }

    @Test
    fun searchWithNoResultGivesAnEmptyListAndGetLyricsFails() = runTest {
        mockServer { json("[]") }

        assertTrue(LrcLib.search("Unknown Song", "Nobody").isEmpty())

        val result = LrcLib.getLyrics("Unknown Song", "Nobody", duration = 180)
        assertIs<IllegalStateException>(result.exceptionOrNull())
    }

    @Test
    fun getReturnsNullWhenLrclibAnswers404() = runTest {
        mockServer {
            json(
                """{"code":404,"name":"TrackNotFound","message":"Failed to find specified track"}""",
                HttpStatusCode.NotFound,
            )
        }

        assertNull(LrcLib.get("Unknown Song", "Nobody", duration = 180))
        assertEquals("/api/get", requests.single().url.encodedPath)
        assertEquals("180", requests.single().url.parameters["duration"])
    }

    @Test
    fun getFindsTheExactEntry() = runTest {
        mockServer { json(GET_RESPONSE) }

        val track = LrcLib.get("Night Drive", "The Test Band", duration = 214)

        assertEquals(1001, track?.id)
        assertEquals(SYNCED_LYRICS, track?.syncedLyrics)
    }

    @Test
    fun otherHttpErrorsAreReported() = runTest {
        mockServer { json("""{"message":"Internal error"}""", HttpStatusCode.InternalServerError) }

        // get() ne masque que le 404 : une erreur serveur remonte à l'appelant…
        assertFailsWith<ServerResponseException> { LrcLib.get("Night Drive", "The Test Band", 214) }
        // … et getLyrics() la renvoie dans son Result au lieu de la lancer.
        assertIs<ServerResponseException>(LrcLib.getLyrics("Night Drive", "The Test Band", 214).exceptionOrNull())

        mockServer { json("""{"message":"Too many requests"}""", HttpStatusCode.TooManyRequests) }
        assertFailsWith<ClientRequestException> { LrcLib.get("Night Drive", "The Test Band", 214) }
    }

    @Test
    fun lyricsSentencesAreTimedInMilliseconds() {
        val sentences = LrcLib.Lyrics(SYNCED_LYRICS).sentences!!

        assertEquals("", sentences[0L])
        // Le texte commence au 11e caractère : l'espace après « ] » est gardé, comme dans InterTune.
        assertEquals(" Headlights on an empty road", sentences[12_340L])
        assertEquals(" We sing along to the radio", sentences[75_000L])
    }

    private companion object {
        val SYNCED_LYRICS =
            """
            [00:12.34] Headlights on an empty road
            [00:18.90] The city sleeping far behind
            [01:15.00] We sing along to the radio
            """.trimIndent()

        val EXTENDED_SYNCED_LYRICS =
            """
            [00:30.00] Headlights on an empty road
            [00:36.50] The city sleeping far behind
            """.trimIndent()

        /** Une réponse de /api/get : un seul objet. Les sauts de ligne sont échappés en \n. */
        val GET_RESPONSE =
            """
            {
              "id": 1001,
              "name": "Night Drive",
              "trackName": "Night Drive",
              "artistName": "The Test Band",
              "albumName": "Test Album",
              "duration": 214.0,
              "instrumental": false,
              "plainLyrics": "Headlights on an empty road\nThe city sleeping far behind\nWe sing along to the radio",
              "syncedLyrics": "${SYNCED_LYRICS.replace("\n", "\\n")}"
            }
            """.trimIndent()

        /**
         * Une réponse de /api/search : une liste, avec ce que LRCLIB renvoie vraiment — une
         * version longue, une entrée instrumentale sans paroles et une durée nulle.
         */
        val SEARCH_RESPONSE =
            """
            [
              {
                "id": 1002,
                "name": "Night Drive (Extended Mix)",
                "trackName": "Night Drive (Extended Mix)",
                "artistName": "The Test Band",
                "albumName": "Night Drive (Remixes)",
                "duration": 305.0,
                "instrumental": false,
                "plainLyrics": "Headlights on an empty road\nThe city sleeping far behind",
                "syncedLyrics": "${EXTENDED_SYNCED_LYRICS.replace("\n", "\\n")}"
              },
              {
                "id": 1003,
                "name": "Night Drive (Instrumental)",
                "trackName": "Night Drive (Instrumental)",
                "artistName": "The Test Band",
                "albumName": null,
                "duration": null,
                "instrumental": true,
                "plainLyrics": null,
                "syncedLyrics": null
              },
              $GET_RESPONSE
            ]
            """.trimIndent()
    }
}
