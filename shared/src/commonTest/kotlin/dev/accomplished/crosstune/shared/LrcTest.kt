package dev.accomplished.crosstune.shared

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

// L'analyse LRC (Lrc.kt), avec des paroles inventées. Sur la JVM et le simulateur iOS.
class LrcTest {
    private fun times(text: String) = parseLrc(text).map { it.startMs }

    @Test
    fun lesFractionsDeSecondeSontLuesSelonLeurNombreDeChiffres() {
        val lines = parseLrc(
            """
            [00:01.5]dixièmes
            [00:02.25]centièmes
            [00:03.125]millièmes
            [00:04]sans fraction
            [00:05:50]deux-points
            [123:04.00]minutes à trois chiffres
            """.trimIndent()
        )
        assertEquals(listOf(1_500L, 2_250, 3_125, 4_000, 5_500, (123 * 60 + 4) * 1000L), lines.map { it.startMs })
        assertEquals("minutes à trois chiffres", lines.last().text)
    }

    @Test
    fun plusieursHorodatagesDonnentPlusieursLignesTriees() {
        val lines = parseLrc(
            """
            [00:10.00]Couplet
            [00:20.00][01:00.00]Refrain
            [00:40.00]Second couplet
            """.trimIndent()
        )
        assertEquals(
            listOf(
                LyricsLine(10_000, "Couplet"),
                LyricsLine(20_000, "Refrain"),
                LyricsLine(40_000, "Second couplet"),
                LyricsLine(60_000, "Refrain"),
            ),
            lines,
        )
    }

    @Test
    fun lesLignesVidesMarquentUnePauseUneSeuleFois() {
        val lines = parseLrc(
            """
            [00:00.00]
            [00:05.00]Première

            [00:10.00]
            [00:11.00]
            [00:15.00]Deuxième
            [00:30.00]
            """.trimIndent()
        )
        // La ligne vide du début est retirée, les deux du milieu n'en font qu'une, celle de la fin
        // reste (la fin instrumentale) ; la ligne sans horodatage (vraiment vide) est ignorée.
        assertEquals(
            listOf(LyricsLine(5_000, "Première"), LyricsLine(10_000, ""), LyricsLine(15_000, "Deuxième"), LyricsLine(30_000, "")),
            lines,
        )
    }

    @Test
    fun lesEtiquettesSontIgnoreesEtLeDecalageApplique() {
        val lines = parseLrc(
            """
            [ar:Les Inventés]
            [ti:Chanson d'essai]
            [by:personne]
            [offset:+500]
            [00:00.20]Tout au début
            [00:10.00]Dix secondes
            """.trimIndent()
        )
        // Décalage positif : les paroles arrivent 500 ms plus tôt (jamais avant 0).
        assertEquals(listOf(LyricsLine(0, "Tout au début"), LyricsLine(9_500, "Dix secondes")), lines)
    }

    @Test
    fun lesTempsParMotDuLrcEnrichiSontRetires() {
        val line = parseLrc("[00:12.00]<00:12.00>Un <00:12.40>matin  <00:13.10>tranquille").single()
        assertEquals(LyricsLine(12_000, "Un matin tranquille"), line)
    }

    @Test
    fun deuxLignesAuMemeTempsGardentLeurOrdre() {
        assertEquals(
            listOf("voix 1", "voix 2"),
            parseLrc("[00:07.00]voix 1\n[00:07.00]voix 2").map { it.text },
        )
    }

    @Test
    fun desParolesSimplesNeDonnentAucuneLigneSynchronisee() {
        assertTrue(parseLrc("Première ligne\nDeuxième ligne\n[pas un temps]").isEmpty())
        assertEquals(listOf("Une", "", "Deux"), plainLines("\n\n  Une\n\nDeux  \n\n"))
    }

    @Test
    fun lesFinsDeLigneWindowsSontAcceptees() {
        assertEquals(listOf(1_000L, 2_000), times("[00:01.00]Un\r\n[00:02.00]Deux\r\n"))
    }
}
