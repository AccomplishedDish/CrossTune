package dev.accomplished.crosstune.shared

import com.zionhuang.innertube.models.Album
import com.zionhuang.innertube.models.Artist
import com.zionhuang.innertube.models.SongItem
import kotlin.test.Test
import kotlin.test.assertEquals

// La traduction des résultats d'innertube vers le type simple que voit Swift. Les parseurs eux-mêmes
// sont testés dans innertube (SearchParsingTest, avec les réponses enregistrées).
class SearchTest {
    private val song = SongItem(
        id = "gAjR4_CbPpQ",
        title = "Harder, Better, Faster, Stronger",
        artists = listOf(Artist("Daft Punk", "UC_kRDKYrUlrbtrSiyu5Tflg"), Artist("Pharrell Williams", null)),
        album = Album("Discovery", "MPREb_x"),
        duration = 227,
        thumbnail = "https://lh3.googleusercontent.com/abc=w60-h60-l90-rj",
    )

    @Test
    fun unSongItemDevientUnResultatSimple() {
        val item = song.toSearchResultItem()
        assertEquals("gAjR4_CbPpQ", item.videoId)
        assertEquals("Harder, Better, Faster, Stronger", item.title)
        assertEquals(listOf("Daft Punk", "Pharrell Williams"), item.artists)
        assertEquals("Daft Punk, Pharrell Williams", item.artistsText)
        assertEquals("Discovery", item.albumName)
        assertEquals(227, item.durationSeconds)
        assertEquals("3:47", item.durationText)
        assertEquals("https://lh3.googleusercontent.com/abc=w226-h226-l90-rj", item.thumbnailUrl)
    }

    @Test
    fun uneDureeInconnueResteVide() {
        val item = song.copy(duration = null, album = null).toSearchResultItem()
        assertEquals(0, item.durationSeconds)
        assertEquals("", item.durationText)
        assertEquals("", item.albumName)
    }

    @Test
    fun lesDureesSontEcritesCommeSurYouTube() {
        assertEquals("0:05", formatDuration(5))
        assertEquals("10:00", formatDuration(600))
        assertEquals("1:02:03", formatDuration(3723))
    }

    @Test
    fun uneAdresseSansTailleNeChangePas() {
        val url = "https://i.ytimg.com/vi/gAjR4_CbPpQ/hqdefault.jpg"
        assertEquals(url, resizeThumbnail(url, 226))
    }
}
