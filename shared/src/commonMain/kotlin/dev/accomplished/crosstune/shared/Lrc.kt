// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

package dev.accomplished.crosstune.shared

/*
 * L'analyse du format LRC, celui des paroles synchronisées de LRCLIB. Écrite pour CrossTune (pas
 * reprise de Gramophone, dont l'analyseur dépend d'Android et fait bien plus que ce qu'il faut ici).
 *
 * Une ligne LRC commence par un ou plusieurs horodatages entre crochets, puis le texte :
 *
 *     [00:12.34]Première ligne
 *     [01:02.50][02:10.00]Refrain       ← la même ligne chantée deux fois
 *     [00:20.00]                        ← une ligne vide : un passage sans paroles
 *     [ar:Artiste]                      ← une étiquette (métadonnée), pas une ligne
 *     [offset:+250]                     ← décalage de toutes les lignes, en millisecondes
 *
 * Les minutes peuvent avoir 1 à 3 chiffres ; les fractions de seconde 1 à 3 chiffres (dixièmes,
 * centièmes ou millièmes), après un point ou deux-points. Le LRC « enrichi » ajoute des temps par
 * mot (`<00:12.80>`) : ils sont retirés, on ne garde que le temps de la ligne.
 */

/** Une ligne de paroles. [startMs] : quand elle commence, en millisecondes depuis le début du titre. */
data class LyricsLine(val startMs: Long, val text: String)

/** `[mm:ss.xx]` en tête de ligne. Groupes : minutes, secondes, fraction (facultative). */
private val TIME_TAG = Regex("""^\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?]""")

/** Une étiquette `[clé:valeur]` dont la clé est faite de lettres : `[ar:…]`, `[offset:…]`. */
private val META_TAG = Regex("""^\[([a-zA-Z#]+):(.*)]\s*$""")

/** Les temps par mot du LRC enrichi : `<00:12.80>`. */
private val WORD_TAG = Regex("""<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>""")

/**
 * Les lignes synchronisées de [text], triées par temps de début. Liste vide si le texte n'a aucune
 * ligne horodatée (des paroles simples, par exemple).
 */
internal fun parseLrc(text: String): List<LyricsLine> {
    var offsetMs = 0L
    // L'index de la ligne dans le fichier départage deux lignes au même temps : leur ordre est gardé.
    val lines = mutableListOf<Pair<Int, LyricsLine>>()
    text.lineSequence().forEachIndexed { index, raw ->
        val line = raw.trim()
        META_TAG.matchEntire(line)?.let { meta ->
            if (meta.groupValues[1].equals("offset", ignoreCase = true)) {
                offsetMs = meta.groupValues[2].trim().toLongOrNull() ?: offsetMs
            }
            return@forEachIndexed
        }
        // Plusieurs horodatages à la suite : chacun donne une ligne avec le même texte.
        var rest = line
        val starts = mutableListOf<Long>()
        while (true) {
            val tag = TIME_TAG.find(rest) ?: break
            starts += tag.toMillis()
            rest = rest.substring(tag.range.last + 1)
        }
        if (starts.isEmpty()) return@forEachIndexed
        val words = WORD_TAG.replace(rest, "").trim().replace(Regex("""\s+"""), " ")
        starts.forEach { lines += index to LyricsLine(it, words) }
    }
    // LRC : un décalage positif fait apparaître les paroles plus tôt.
    return lines
        .sortedWith(compareBy({ it.second.startMs }, { it.first }))
        .map { (_, line) -> line.copy(startMs = (line.startMs - offsetMs).coerceAtLeast(0)) }
        .dropLeadingBlanks()
}

private fun MatchResult.toMillis(): Long {
    val minutes = groupValues[1].toLong()
    val seconds = groupValues[2].toLong()
    val fraction = groupValues[3]
    // « 5 » = 500 ms, « 05 » = 50 ms, « 005 » = 5 ms.
    val millis = if (fraction.isEmpty()) 0 else fraction.padEnd(3, '0').toLong()
    return (minutes * 60 + seconds) * 1000 + millis
}

/**
 * Retire les lignes vides du début (avant la première parole, il n'y a rien à mettre en évidence)
 * et fusionne les lignes vides qui se suivent : il n'en faut qu'une pour marquer un passage sans
 * paroles. Celle de la fin est gardée : elle dit que le chant est fini (pendant la fin
 * instrumentale, plus aucune ligne n'est en évidence).
 */
private fun List<LyricsLine>.dropLeadingBlanks(): List<LyricsLine> {
    val merged = filterIndexed { i, line -> !(line.text.isEmpty() && i > 0 && this[i - 1].text.isEmpty()) }
    return merged.dropWhile { it.text.isEmpty() }
}

/** Des paroles simples (sans temps) en lignes, sans les lignes vides en tête et en fin. */
internal fun plainLines(text: String): List<String> =
    text.lines().map { it.trim() }.dropWhile { it.isEmpty() }.dropLastWhile { it.isEmpty() }
