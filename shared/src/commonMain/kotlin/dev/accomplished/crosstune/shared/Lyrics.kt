// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

package dev.accomplished.crosstune.shared

import com.dd3boh.lrclib.LrcLib
import com.dd3boh.lrclib.models.Track
import com.dd3boh.outertune.lyrics.LyricsMatch
import com.dd3boh.outertune.lyrics.LyricsQuery
import com.zionhuang.innertube.YouTube
import com.zionhuang.innertube.models.WatchEndpoint
import kotlinx.coroutines.CancellationException

/*
 * Les paroles (étape 9).
 *
 * Même chemin qu'InterTune (lyrics/LyricsHelper.kt, LrcLibLyricsProvider.kt, YouTubeLyricsProvider.kt) :
 *
 * 1. LRCLIB (lrclib.net, base libre de paroles synchronisées) : d'abord sa recherche exacte
 *    (/api/get, titre + artiste + durée à 2 s près), puis sa recherche large (/api/search), avec le
 *    titre nettoyé (« (Remastered 2011) », « feat. X », « Artiste - » retirés), pour tous les
 *    artistes ensemble, puis le premier seul. Chaque réponse passe par les règles d'InterTune
 *    (LyricsMatch.chooseLrcLib) : même titre, même artiste, durée à 3 s près pour des paroles
 *    synchronisées, à 10 s près pour des paroles simples. De mauvaises paroles sont pires que pas
 *    de paroles.
 * 2. Si LRCLIB n'a rien : l'onglet « Paroles » de YouTube Music (YouTube.next, puis YouTube.lyrics
 *    sur son lien). Ce sont toujours des paroles simples, sans temps.
 */

/**
 * Les paroles d'un titre, vues de Swift.
 *
 * @property lines les lignes. Synchronisées : chacune avec son temps de début, triées. Simples :
 *   `startMs` vaut 0 partout.
 * @property isSynced vrai si les lignes ont des temps (LRC).
 * @property isInstrumental vrai si LRCLIB range ce titre parmi les instrumentaux (alors [lines]
 *   est vide).
 * @property source « LRCLIB » ou « YouTube Music », affiché discrètement sous les paroles.
 */
data class Lyrics(
    val lines: List<LyricsLine>,
    val isSynced: Boolean,
    val isInstrumental: Boolean,
    val source: String,
)

/**
 * Les paroles du titre, ou null s'il n'y en a nulle part. Une erreur (pas de réseau) arrive dans
 * Swift comme une `Error`, pour proposer de réessayer.
 *
 * Depuis Swift : `try await lyrics(videoId:title:artists:album:durationSeconds:)`.
 */
@Throws(Exception::class)
suspend fun lyrics(
    videoId: String,
    title: String,
    artists: List<String>,
    album: String?,
    durationSeconds: Int,
): Lyrics? = LyricsFinder().find(
    LyricsQuery(
        id = videoId,
        title = title,
        artists = artists,
        album = album?.takeIf { it.isNotBlank() },
        duration = if (durationSeconds > 0) durationSeconds else -1,
    )
)

/** LRCLIB refuse (400) une durée hors de 1 à 3600 s dans sa recherche exacte (InterTune). */
private const val EXACT_MAX_DURATION = 3600

/**
 * Le travail de [lyrics], avec les trois requêtes passées en paramètre pour que les tests leur
 * donnent des réponses enregistrées ou inventées (même principe que StreamResolver).
 */
internal class LyricsFinder(
    private val exact: suspend (title: String, artist: String, duration: Int) -> Track? = LrcLib::get,
    private val search: suspend (title: String, artist: String) -> List<Track> = LrcLib::search,
    private val youtube: suspend (videoId: String) -> String? = ::youtubeLyrics,
) {
    suspend fun find(query: LyricsQuery): Lyrics? {
        // Une panne de LRCLIB n'empêche pas d'essayer YouTube ; elle n'est remontée que si
        // personne n'a de paroles (« pas de réseau » n'est pas « pas de paroles »).
        var failure: Exception? = null
        val fromLrcLib = try {
            lookUpLrcLib(query)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
            LrcLibAnswer(null, instrumental = false)
        }
        fromLrcLib.text?.let { text -> toLyrics(text, "LRCLIB")?.let { return it } }
        if (fromLrcLib.instrumental) return Lyrics(emptyList(), isSynced = false, isInstrumental = true, source = "LRCLIB")

        val fromYouTube = try {
            youtube(query.id)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = failure ?: e
            null
        }
        fromYouTube?.let { text -> toLyrics(text, "YouTube Music")?.let { return it } }
        failure?.let { throw it }
        return null
    }

    /** Ce que LRCLIB donne : des paroles (synchronisées de préférence), et s'il le dit instrumental. */
    private class LrcLibAnswer(val text: String?, val instrumental: Boolean)

    /**
     * InterTune, LrcLibLyricsProvider.lookUp : recherche exacte puis large, pour chaque façon
     * d'écrire les artistes ; des paroles synchronisées arrêtent tout, des paroles simples sont
     * gardées de côté au cas où une autre requête aurait mieux.
     */
    private suspend fun lookUpLrcLib(query: LyricsQuery): LrcLibAnswer {
        var plain: String? = null
        var instrumental = false
        for (artist in query.artistVariants) {
            // La recherche exacte refuse un artiste vide et une durée hors limites (400).
            if (query.duration in 1..EXACT_MAX_DURATION && artist.isNotBlank()) {
                exactOrNull { exact(query.searchTitle, artist, query.duration) }?.let { track ->
                    instrumental = instrumental || LyricsMatch.isInstrumental(listOf(track), query)
                    LyricsMatch.chooseLrcLib(listOf(track), query)?.let { text ->
                        if (LyricsMatch.isSynced(text)) return LrcLibAnswer(text, instrumental = false)
                        if (plain == null) plain = text
                    }
                }
            }
            val found = search(query.searchTitle, artist)
            instrumental = instrumental || LyricsMatch.isInstrumental(found, query)
            LyricsMatch.chooseLrcLib(found, query)?.let { text ->
                if (LyricsMatch.isSynced(text)) return LrcLibAnswer(text, instrumental = false)
                if (plain == null) plain = text
            }
        }
        return LrcLibAnswer(plain, instrumental && plain == null)
    }

    /**
     * Toute panne de la recherche exacte compte comme « pas trouvé » : la recherche large est une
     * autre requête, qui peut réussir (InterTune : un 503 de LRCLIB sur l'une, 200 sur l'autre).
     */
    private suspend fun exactOrNull(request: suspend () -> Track?): Track? = try {
        request()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        null
    }

    /** Le texte reçu en [Lyrics] : synchronisé s'il a des lignes LRC, simple sinon ; null si vide. */
    private fun toLyrics(text: String, source: String): Lyrics? {
        if (LyricsMatch.isSynced(text)) {
            val lines = parseLrc(text)
            if (lines.any { it.text.isNotEmpty() }) return Lyrics(lines, isSynced = true, isInstrumental = false, source = source)
        }
        val lines = plainLines(text)
        if (lines.none { it.isNotEmpty() }) return null
        return Lyrics(lines.map { LyricsLine(0, it) }, isSynced = false, isInstrumental = false, source = source)
    }
}

/** InterTune, YouTubeLyricsProvider : l'onglet « Paroles » de la page « À suivre » du titre. */
private suspend fun youtubeLyrics(videoId: String): String? {
    val next = YouTube.next(WatchEndpoint(videoId = videoId)).getOrElse { rethrow(it) }
    val endpoint = next.lyricsEndpoint ?: return null
    return YouTube.lyrics(endpoint).getOrElse { rethrow(it) }
}
