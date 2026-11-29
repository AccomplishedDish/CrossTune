package dev.accomplished.crosstune.shared

import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.minutes

// Ces tests tournent sur chaque cible : jvmTest et iosSimulatorArm64Test.
class SharedTest {
    @Test
    fun pingNommeLaPlateforme() {
        val texte = ping()
        assertTrue(texte.startsWith("pong depuis Kotlin sur "), texte)
        // La plateforme est bien remplie par jvmMain ou iosMain.
        assertTrue(texte.contains("JVM") || texte.contains("iOS"), texte)
    }

    // runTest exécute du code suspend. Le délai est allongé : charger le solveur EJS (environ
    // 1 Mo de JavaScript) dans QuickJS peut prendre quelques secondes sur un simulateur.
    @Test
    fun innertubexChargeLeSolveurSansReseau() =
        runTest(timeout = 2.minutes) {
            val texte = innertubexCheck()
            assertTrue(texte.startsWith("innertubex : solveur EJS chargé"), texte)
        }
}
