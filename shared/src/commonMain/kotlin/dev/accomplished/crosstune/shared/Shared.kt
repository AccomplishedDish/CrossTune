package dev.accomplished.crosstune.shared

import com.metrolist.innertubex.cipher.YouTubeCipherService
import io.ktor.client.HttpClient

/*
 * L'API publique de « shared », c'est-à-dire ce que l'app SwiftUI verra du code Kotlin.
 *
 * Tout ce qui est « public » ici devient visible depuis Swift dans le framework Shared. Les modules
 * dont dépend shared (innertubex, lrclib) ne sont pas exposés directement : shared sert de
 * « façade », une petite porte d'entrée qui cache le détail et garde l'en-tête Swift léger.
 */

/** Le nom de la plateforme courante (« JVM 21… », « iOS 18.0… »), fourni par jvmMain ou iosMain. */
internal expect fun platformName(): String

/**
 * Une fonction toute simple pour vérifier que Swift sait appeler Kotlin.
 *
 * Depuis Swift : `ping()`. SKIE en fait une fonction Swift globale ; sans lui, il faudrait écrire
 * `SharedKt.ping()`, car Kotlin range les fonctions du fichier « Shared.kt » dans une classe `SharedKt`.
 */
fun ping(): String = "pong depuis Kotlin sur ${platformName()}"

/**
 * Prouve que le lien avec innertubex fonctionne, sans réseau.
 *
 * `prewarmEjs()` démarre le moteur JavaScript QuickJS et y charge le solveur de yt-dlp (EJS), qui
 * servira plus tard à déchiffrer les URL des clients web (étape 10). Aucune requête n'est faite :
 * le client HTTP est créé mais jamais utilisé.
 *
 * `suspend` : la fonction peut attendre sans bloquer le fil d'exécution. Grâce à SKIE, Swift la voit
 * comme `func innertubexCheck() async throws -> String` et l'appelle avec
 * `try await innertubexCheck()` (voir CLAUDE.md, « Pont Kotlin vers Swift »).
 *
 * @return un texte qui confirme que le solveur est chargé.
 */
suspend fun innertubexCheck(): String {
    val httpClient = HttpClient(platformEngine())
    val cipher = YouTubeCipherService(httpClient)
    try {
        cipher.prewarmEjs()
        return "innertubex : solveur EJS chargé dans QuickJS sur ${platformName()}"
    } finally {
        // Libère le moteur QuickJS (sa mémoire est hors du ramasse-miettes Kotlin) puis le client.
        cipher.dispose()
        httpClient.close()
    }
}
