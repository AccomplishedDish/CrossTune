package dev.accomplished.crosstune.shared

import com.zionhuang.innertube.YouTube
import com.zionhuang.innertube.models.WatchEndpoint
import com.zionhuang.innertube.pages.NextResult

/*
 * La radio (étape 8) : les titres que YouTube Music propose à la suite d'une chanson.
 *
 * Même chemin qu'InterTune (playback/queues/YouTubeQueue.kt) : YouTube.next(WatchEndpoint(videoId))
 * demande l'onglet « À suivre » de la chanson. YouTube n'y met que la chanson elle-même et un
 * « automix » (une playlist RDAMVM<videoId>) ; YouTube.next suit cet automix tout seul et renvoie
 * les deux listes bout à bout. La suite se demande ensuite page par page avec le jeton
 * « continuation » de la réponse précédente (environ 50 titres par page).
 */

/**
 * Une page de radio, vue de Swift : `page.items` ([SearchResultItem], les mêmes que la recherche)
 * et `page.continuation`, à passer à [radioMore] pour la page suivante (nil à la dernière).
 */
class RadioPage(
    val items: List<SearchResultItem>,
    val continuation: RadioContinuation?,
)

/**
 * De quoi demander la page suivante d'une radio. Swift n'a pas besoin de regarder dedans : il le
 * garde et le rend à [radioMore]. Son contenu reste `internal` (WatchEndpoint est un type
 * d'innertube, que le framework ne montre pas à Swift).
 */
class RadioContinuation internal constructor(
    internal val endpoint: WatchEndpoint,
    internal val token: String,
    /** Les titres déjà donnés par cette radio, pour ne pas les redonner (YouTube répète parfois). */
    internal val seen: Set<String>,
)

/**
 * La radio d'une chanson : les titres proposés **après** elle (sans elle, sans doublon).
 *
 * Depuis Swift : `let page = try await radio(videoId: "gAjR4_CbPpQ")`.
 */
@Throws(Exception::class)
suspend fun radio(videoId: String): RadioPage = RadioLoader().start(videoId)

/** La page suivante d'une radio. Depuis Swift : `try await radioMore(continuation: page.continuation!)`. */
@Throws(Exception::class)
suspend fun radioMore(continuation: RadioContinuation): RadioPage = RadioLoader().more(continuation)

/**
 * Le travail de [radio] et [radioMore], avec la requête réseau passée en paramètre ([fetch]) pour
 * que les tests lui donnent des réponses enregistrées (même principe que StreamResolver).
 */
internal class RadioLoader(
    private val fetch: suspend (WatchEndpoint, String?) -> NextResult = { endpoint, continuation ->
        YouTube.next(endpoint, continuation).getOrElse { rethrow(it) }
    },
) {
    suspend fun start(videoId: String): RadioPage =
        page(fetch(WatchEndpoint(videoId = videoId), null), seen = setOf(videoId))

    suspend fun more(continuation: RadioContinuation): RadioPage =
        page(fetch(continuation.endpoint, continuation.token), seen = continuation.seen)

    /**
     * Garde les chansons pas encore vues, dans l'ordre de YouTube. [NextResult.endpoint] est celui
     * de l'automix quand YouTube.next l'a suivi : c'est lui qui va avec le jeton de la suite.
     */
    private fun page(result: NextResult, seen: Set<String>): RadioPage {
        val known = seen.toMutableSet()
        // add() renvoie false si l'identifiant y était déjà : la chanson de départ et les doublons
        // sont écartés en une fois.
        val items = result.items.filter { known.add(it.id) }.map { it.toSearchResultItem() }
        val continuation = result.continuation?.let { RadioContinuation(result.endpoint, it, known) }
        return RadioPage(items, continuation)
    }
}
