# Crédits

CrossTune est un portage iOS d'InterTune. Presque tout le code de ce dépôt vient des projets
ci-dessous ; leurs avis de copyright et leurs en-têtes `SPDX-License-Identifier` sont conservés
dans chaque fichier repris.

| Projet | Ce que CrossTune en reprend | Licence |
|---|---|---|
| [InterTune](https://github.com/ItzSkyeYT/InterTune) | Le projet dont CrossTune est un fork : modules `innertube`, `kugou`, `lrclib`, `lastfm`, `fingerprint`, les règles de choix des paroles (`LyricsMatch`, `LyricsQuery`, recherche LRCLIB et repli YouTube, étape 9) et la connaissance du fonctionnement de YouTube (`docs/reference-youtube/`) | GPL-3.0 |
| [OuterTune](https://github.com/OuterTune/OuterTune) | Le projet sur lequel InterTune est construit | GPL-3.0 |
| [InnerTune](https://github.com/z-huang/InnerTune) | Le projet d'origine d'OuterTune, dont vient le client `com.zionhuang.innertube` | GPL-3.0 |
| [InnerTubeX](https://github.com/MetrolistGroup/innertubex) (Metrolist) | Sous-module `innertubex/` : client InnerTube multiplateforme, déchiffrement des URL, PoToken, SABR | GPL-3.0 (`innertubex/LICENSE`) |
| [yt-dlp/ejs](https://github.com/yt-dlp/ejs) | Scripts du solveur de défis JavaScript, `resources/web/solver/` | Unlicense (`resources/web/solver/LICENSE`) ; ses dépendances groupées : ISC et MIT |
| [QuickJS](https://bellard.org/quickjs/) (Fabrice Bellard, Charlie Gordon) | Moteur JavaScript intégré à `quickjs-kt` (version `2026-06-04`), lié dans le framework iOS | MIT (`LICENSE` du dépôt [bellard/quickjs](https://github.com/bellard/quickjs), sous-module de quickjs-kt) |
| [quickjs-kt](https://github.com/dokar3/quickjs-kt) 1.0.15 (dokar3) | Liaison Kotlin Multiplatform de QuickJS, utilisée par `innertubex` (cipher, solveur EJS), y compris sur iOS | Apache-2.0 (POM `io.github.dokar3:quickjs-kt:1.0.15` et `LICENSE.txt` du dépôt) |
| [SKIE](https://github.com/touchlab/SKIE) 0.10.16 (Touchlab) | Plugin Gradle et code Swift généré dans `Shared.xcframework` : fonctions `suspend` en `async`, `Flow` en `AsyncSequence` | Apache-2.0 (POM `co.touchlab.skie:gradle-plugin:0.10.16`) |
| [Ktor](https://github.com/ktorio/ktor) (JetBrains) | Client HTTP multiplateforme de tous les modules, avec ses moteurs OkHttp (JVM) et Darwin (iOS), la négociation de contenu JSON (client web, étape 10), et `ktor-client-mock` pour les tests | Apache-2.0 |
| [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) (JetBrains) | Coroutines (utilisées par `innertubex` et `shared`) et `kotlinx-coroutines-test` (`runTest`) pour les tests | Apache-2.0 |

L'analyse LRC (`shared/…/Lrc.kt`) est écrite pour CrossTune : rien n'est repris de Gramophone.
Les paroles viennent du service [LRCLIB](https://lrclib.net) et de YouTube Music, interrogés en ligne.

Autres codes tiers repris par InterTune et leurs licences : voir [`docs/Modules.md`](docs/Modules.md)
et [`docs/licenses/`](docs/licenses/).

CrossTune n'est pas InterTune et n'est affilié ni à YouTube, ni à Google, ni à Apple.
