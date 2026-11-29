package dev.accomplished.crosstune.shared

import com.zionhuang.innertube.YouTube
import com.zionhuang.innertube.models.SongItem

/*
 * La recherche (étape 5), vue de Swift.
 *
 * innertube renvoie des types riches (SongItem, Artist, Album, WatchEndpoint…) qu'on ne veut pas
 * tous exposer à Swift : shared les traduit en un type simple, SearchResultItem, fait seulement de
 * String et d'Int (voir CLAUDE.md, « Pont Kotlin vers Swift »).
 */

/**
 * Une chanson trouvée par la recherche.
 *
 * `data class` : Kotlin écrit pour nous equals, hashCode et toString. En Swift, c'est une classe
 * avec des propriétés en lecture seule : `item.title`, `item.artists` ([String]), etc.
 *
 * @property videoId l'identifiant YouTube de la chanson (11 caractères), pour la lecture (étape 6).
 * @property artists les noms des artistes, dans l'ordre de YouTube.
 * @property durationSeconds la durée en secondes, ou 0 si YouTube ne la donne pas. Pas d'Int?
 *   (nullable) : Swift le verrait comme un objet KotlinInt, moins pratique qu'un simple Int32.
 * @property durationText la durée lisible (« 3:47 »), vide si inconnue.
 * @property thumbnailUrl l'adresse de la pochette, en taille [THUMBNAIL_SIZE].
 */
data class SearchResultItem(
    val videoId: String,
    val title: String,
    val artists: List<String>,
    val albumName: String,
    val durationSeconds: Int,
    val durationText: String,
    val thumbnailUrl: String,
) {
    /** Les artistes séparés par des virgules : « Daft Punk, Pharrell Williams ». */
    val artistsText: String get() = artists.joinToString(", ")

    /** La pochette en [size] pixels, par exemple pour le lecteur plein écran. */
    fun thumbnailUrl(size: Int): String = resizeThumbnail(thumbnailUrl, size)
}

/** La taille des pochettes demandée à YouTube, en pixels (60 par défaut, trop flou à l'écran). */
const val THUMBNAIL_SIZE = 226

/**
 * Cherche des chansons sur YouTube Music (filtre « Chansons » de YouTube Music).
 *
 * Depuis Swift, grâce à SKIE : `let items = try await searchSongs(query: "daft punk")`.
 *
 * `@Throws` : sans lui, une exception Kotlin (pas de réseau, réponse inattendue) arrêterait l'app
 * au lieu d'arriver dans Swift comme une `Error` qu'on peut attraper avec `catch`.
 */
@Throws(Exception::class)
suspend fun searchSongs(query: String): List<SearchResultItem> {
    val result = YouTube.search(query, YouTube.SearchFilter.FILTER_SONG).getOrElse { rethrow(it) }
    return result.items.filterIsInstance<SongItem>().map { it.toSearchResultItem() }
}

/**
 * Les suggestions de recherche pour un début de saisie (« daft p » → « daft punk », …).
 *
 * Depuis Swift : `try await searchSuggestions(query: "daft p")`, un tableau de String.
 */
@Throws(Exception::class)
suspend fun searchSuggestions(query: String): List<String> =
    YouTube.searchSuggestions(query).getOrElse { rethrow(it) }.queries

/**
 * innertube rend un Result qui contient l'erreur ; on la relance pour qu'elle devienne une `Error`
 * Swift. Une erreur qui n'est pas une Exception (une Error de la JVM, par exemple) est enveloppée,
 * car @Throws(Exception::class) ne laisse passer que les Exception.
 */
internal fun rethrow(error: Throwable): Nothing =
    throw (error as? Exception) ?: IllegalStateException(error.message, error)

/** La traduction d'un SongItem d'innertube en SearchResultItem. `internal` : visible des tests. */
internal fun SongItem.toSearchResultItem() = SearchResultItem(
    videoId = id,
    title = title,
    artists = artists.map { it.name },
    albumName = album?.name.orEmpty(),
    durationSeconds = duration ?: 0,
    durationText = duration?.let(::formatDuration).orEmpty(),
    thumbnailUrl = resizeThumbnail(thumbnail, THUMBNAIL_SIZE),
)

/** 227 → « 3:47 », 3723 → « 1:02:03 ». */
internal fun formatDuration(seconds: Int): String {
    val h = seconds / 3600
    val m = (seconds % 3600) / 60
    val s = (seconds % 60).toString().padStart(2, '0')
    return if (h > 0) "$h:${m.toString().padStart(2, '0')}:$s" else "$m:$s"
}

/**
 * Les pochettes de googleusercontent.com finissent par leur taille : « …=w60-h60-l90-rj ». On
 * remplace la taille pour en avoir une plus nette. Les autres adresses restent telles quelles.
 */
internal fun resizeThumbnail(url: String, size: Int): String =
    url.replace(Regex("=w\\d+-h\\d+"), "=w$size-h$size")
