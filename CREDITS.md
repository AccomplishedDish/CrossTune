# Crédits

CrossTune est un portage iOS d'InterTune. Presque tout le code de ce dépôt vient des projets
ci-dessous ; leurs avis de copyright et leurs en-têtes `SPDX-License-Identifier` sont conservés
dans chaque fichier repris.

| Projet | Ce que CrossTune en reprend | Licence |
|---|---|---|
| [InterTune](https://github.com/ItzSkyeYT/InterTune) | Le projet dont CrossTune est un fork : modules `innertube`, `kugou`, `lrclib`, `lastfm`, `fingerprint`, et la connaissance du fonctionnement de YouTube (`docs/reference-youtube/`) | GPL-3.0 |
| [OuterTune](https://github.com/OuterTune/OuterTune) | Le projet sur lequel InterTune est construit | GPL-3.0 |
| [InnerTune](https://github.com/z-huang/InnerTune) | Le projet d'origine d'OuterTune, dont vient le client `com.zionhuang.innertube` | GPL-3.0 |
| [InnerTubeX](https://github.com/MetrolistGroup/innertubex) (Metrolist) | Sous-module `innertubex/` : client InnerTube multiplateforme, déchiffrement des URL, PoToken, SABR | GPL-3.0 (`innertubex/LICENSE`) |
| [yt-dlp/ejs](https://github.com/yt-dlp/ejs) | Scripts du solveur de défis JavaScript, `resources/web/solver/` | Unlicense (`resources/web/solver/LICENSE`) ; ses dépendances groupées : ISC et MIT |
| [QuickJS](https://bellard.org/quickjs/) et [quickjs-kt](https://github.com/dokar3/quickjs-kt) | Moteur JavaScript utilisé par `innertubex`, y compris sur iOS | MIT / Apache-2.0 (à confirmer à l'étape 3) |
| [Ktor](https://github.com/ktorio/ktor) (JetBrains) | Client HTTP multiplateforme de tous les modules, avec ses moteurs OkHttp (JVM) et Darwin (iOS), et `ktor-client-mock` pour les tests | Apache-2.0 |
| [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) (JetBrains) | `kotlinx-coroutines-test` (`runTest`) pour les tests multiplateformes | Apache-2.0 |
| [Gramophone](https://github.com/FoedusProgramme/Gramophone) | Analyseur de paroles LRC, si on le porte (étape 9) ; voir `docs/Modules.md` | GPL-3.0 |

Autres codes tiers repris par InterTune et leurs licences : voir [`docs/Modules.md`](docs/Modules.md)
et [`docs/licenses/`](docs/licenses/).

CrossTune n'est pas InterTune et n'est affilié ni à YouTube, ni à Google, ni à Apple.
