/*
 * Copyright (C) 2026 InterTune
 *
 * SPDX-License-Identifier: GPL-3.0
 */

package com.dd3boh.outertune.lyrics

// CrossTune : la classe LyricsQuery d'InterTune (lyrics/LyricsProvider.kt), seule, en `internal`
// et sans ce qui ne sert qu'à la recherche de paroles tapée à la main (`typed`, `searchArtists`).

/**
 * The song the automatic lookup is for.
 *
 * @param artists each artist on its own, as the player has them, not joined into one string
 * @param duration in seconds, or -1 when it is not known
 */
internal data class LyricsQuery(
    val id: String,
    val title: String,
    val artists: List<String>,
    val album: String? = null,
    val duration: Int,
) {
    /** All the artists as one string, the way the app shows them. */
    val artist: String get() = artists.joinToString()

    /**
     * The title to search with: version tags such as "(Video Edit)" taken off, and a leading
     * "Artist - " dropped when it names one of the artists, as video titles often have.
     */
    val searchTitle: String by lazy { LyricsMatch.cleanTitle(LyricsMatch.dropArtistPrefix(title, artists)) }

    /**
     * The artist strings to try, in order: the whole list, then the first artist alone. LRCLIB's
     * exact lookup found nothing for "Paradisio, Marisa" that it found for "Paradisio". A song with
     * no artist, such as an untagged file, is searched for by title alone.
     */
    val artistVariants: List<String>
        get() = listOfNotNull(artist, artists.firstOrNull()).filter { it.isNotBlank() }.distinct().ifEmpty { listOf("") }

    val knowsDuration: Boolean get() = duration > 0
}
