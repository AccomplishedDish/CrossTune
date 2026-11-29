package dev.accomplished.crosstune.shared

import kotlinx.coroutines.runBlocking
import java.io.File
import kotlin.test.Test

/**
 * Sonde réseau de streamUrl, sur la JVM : ignorée sauf si STREAM_PROBE=1, pour que les tests
 * ordinaires ne touchent jamais le réseau.
 *
 *     STREAM_PROBE=1 STREAM_OUT=/un/dossier ./gradlew :shared:jvmTest --tests "*StreamProbe*" -i
 *
 * Pour chaque videoId (STREAM_IDS, séparés par des virgules), elle écrit dans STREAM_OUT un fichier
 * `<videoId>.txt` : l'adresse, les en-têtes et la taille annoncée, de quoi télécharger le fichier
 * entier avec curl et comparer les tailles (vérification de l'étape 6, voir CLAUDE.md).
 */
class StreamProbe {
    @Test
    fun probe() = runBlocking {
        if (System.getenv("STREAM_PROBE") != "1") return@runBlocking
        val out = File(System.getenv("STREAM_OUT") ?: "build/stream-probe").apply { mkdirs() }
        // STREAM_QUERIES (séparées par « ; ») : le premier résultat de chaque recherche.
        val ids = (System.getenv("STREAM_IDS") ?: "gAjR4_CbPpQ").split(",") +
            System.getenv("STREAM_QUERIES").orEmpty().split(";").filter { it.isNotBlank() }
                .map { q -> searchSongs(q).first().also { println("« $q » → ${it.videoId} ${it.title}") }.videoId }
        for (id in ids) {
            val stream = runCatching { streamUrl(id) }
            println("[$id] $stream")
            // La réponse player brute du client retenu, pour en tirer une réponse enregistrée des
            // tests (à nettoyer avant de la versionner : visitorData, adresses, adresse IP).
            stream.onSuccess { s ->
                com.zionhuang.innertube.YouTube.playerAnswers.latest(id, "VISIONOS")
                    ?.let { File(out, "$id.player.json").writeText(it.text) }
            }
            stream.onSuccess { s ->
                File(out, "$id.txt").writeText(
                    buildString {
                        appendLine(s.url)
                        appendLine(s.contentLength)
                        appendLine(s.clientName)
                        appendLine(s.itag)
                        s.headers.forEach { (k, v) -> appendLine("$k: $v") }
                    }
                )
            }
        }
    }
}
