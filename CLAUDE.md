# CrossTune

## Objectif

CrossTune est un portage iOS d'[InterTune](https://github.com/ItzSkyeYT/InterTune), un client
YouTube Music libre. Le but du MVP : chercher une chanson, la lire (y compris en arrière-plan et
depuis l'écran verrouillé), gérer une file d'attente et afficher les paroles synchronisées.

La référence technique est [`docs/analyse-intertune.md`](docs/analyse-intertune.md). Les notes sur
le fonctionnement de YouTube sont dans [`docs/reference-youtube/`](docs/reference-youtube/).

## Contraintes (à respecter toujours)

- **Règles de fork d'InterTune** : [`docs/FORKS.md`](docs/FORKS.md). Nom et icône propres,
  identifiant propre (`dev.accomplished.crosstune`), problèmes signalés dans les Issues de CrossTune.
- **GPL-3.0** : garder `LICENSE`, chaque avis de copyright et chaque en-tête
  `SPDX-License-Identifier` des fichiers repris. Toute dépendance ajoutée doit être compatible
  GPL-3.0 et figurer dans [`CREDITS.md`](CREDITS.md).
- **Aucun service d'InterTune** : pas de vérification de mise à jour, annonces, compteurs,
  « Signaler un problème », page de partage, Discord, projet de traduction ni liste de donateurs.
- **Auteur** : les commits et le projet sont signés du pseudonyme « accomplished ». Ne jamais
  ajouter de nom réel ni d'adresse e-mail personnelle.
- **Distribution** : pas d'App Store. Seulement des `.ipa` non signés dans les Releases, à
  installer par sideload (AltStore, SideStore).
- **Ne jamais modifier `~/Developer/InterTune`** : c'est le clone de référence, en lecture seule.
  Toutes les commandes (Gradle, Xcode, git) s'exécutent dans CrossTune.

## Décisions prises

- Interface en **SwiftUI** ; cœur partagé en **Kotlin Multiplatform** (KMP).
- L'app Android d'InterTune est **supprimée** de ce dépôt (le clone InterTune suffit pour la lire).
- **iOS 17 minimum** (framework `Observation`, `@Observable`).
- **Pas de connexion au compte YouTube** dans le MVP.
- On **garde les noms de paquets** `com.zionhuang.innertube` et `com.metrolist.innertubex`, pour
  pouvoir fusionner plus tard avec InterTune et Metrolist.
- `innertubex` reste un **sous-module git** (`.gitmodules`).
- **SKIE** (Touchlab) est **adopté** (étape 3) : les fonctions `suspend` deviennent des `async` Swift.
  SKIE 0.10.16 n'a pas de variante pour Kotlin 2.4.20 (la plus proche : 2.4.0) mais fonctionne ;
  à revérifier à chaque montée de Kotlin. Ses statistiques (envoyées à Touchlab par défaut) sont
  coupées dans `shared/build.gradle.kts`.
- **Kotlin 2.4.20, Ktor 3.6.0, coroutines 1.11.0, Gradle 9.8.0** : alignés sur `innertubex`, car
  Kotlin/Native ne lit pas les klib d'un compilateur plus récent que le sien.
- `Shared.xcframework` est un framework **statique** (rien à embarquer ni à signer à part).

## Plan d'étapes

Chaque étape se termine par un commit qui fonctionne et une vérification concrète.

**Étape courante : 4.**

| # | Étape | Commit | Comment vérifier |
|---|---|---|---|
| 0 | Préparer l'outillage : Xcode, JDK 21, un simulateur iPhone | *(aucun)* | `xcrun simctl list devices` affiche un iPhone ; `java -version` affiche 21 |
| 1 | Nettoyer le dépôt : supprimer l'app Android et ce qui en dépend ; alléger Gradle ; ajouter `CREDITS.md` | `chore: retirer l'app Android et garder les modules à porter` | `./gradlew :lrclib:test :kugou:test :lastfm:test :innertube:compileKotlin` réussit ; plus de service d'InterTune |
| 2 | Premier module KMP : `lrclib` (cibles `jvm`, `iosArm64`, `iosSimulatorArm64`, moteur Ktor Darwin dans `iosMain`) | `build: lrclib en Kotlin Multiplatform` | `./gradlew :lrclib:allTests` |
| 3 | Module `shared` (KMP) qui dépend d'`innertubex` et de `lrclib`, avec `ping()`, et produit `Shared.xcframework` ; choix de SKIE | `build: module shared et framework iOS` | `./gradlew :shared:assembleSharedXCFramework` ; `./gradlew :innertubex:iosSimulatorArm64Test` |
| 4 | App SwiftUI minimale `ios/CrossTune.xcodeproj` (`dev.accomplished.crosstune`) qui affiche `ping()` | `feat(ios): squelette SwiftUI relié au code Kotlin` | `xcodebuild -scheme CrossTune -destination 'platform=iOS Simulator,name=iPhone 17' build` |
| 5 | Recherche : modèles et `pages/` d'`innertube` en KMP ; écran de recherche SwiftUI | `feat(ios): recherche de chansons` | « daft punk » affiche titres, artistes et pochettes ; tests JVM des parseurs |
| 6 | Lecture : `streamUrl(videoId)` (client VISIONOS, itag 140) ; `AVPlayer` ; mini-lecteur | `feat(ios): lecture d'une chanson` | Un titre joue jusqu'à la fin (pas d'arrêt vers 1 Mo) |
| 7 | Arrière-plan et écran verrouillé (`AVAudioSession`, `MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`) | `feat(ios): lecture en arrière-plan et commandes système` | Sur iPhone réel : la musique continue écran verrouillé |
| 8 | File d'attente et radio (`next` partagé, URL du suivant résolue à l'avance) | `feat(ios): file d'attente et radio` | 3 titres réordonnés s'enchaînent ; la radio ajoute des titres |
| 9 | Paroles : `lrclib` + analyse LRC + vue synchronisée | `feat(ios): paroles synchronisées` | La ligne en surbrillance suit la musique |
| 10 | Secours : client web avec le cipher d'`innertubex` (QuickJS) et `WKWebView` + `resources/web/po_token.html` | `feat(ios): clients de secours avec déchiffrement` | « Forcer le client web » permet de lire un titre |
| 11 | Distribution : GitHub Actions (macOS) qui produit un `.ipa` non signé | `ci: construire un ipa non signé` | Le `.ipa` s'installe avec AltStore ou SideStore |

Hors MVP : bibliothèque et favoris (SwiftData), téléchargements, connexion au compte, Last.fm,
SABR, reconnaissance de musique (`fingerprint`).

## Organisation du dépôt

- `lrclib/` : module KMP (cibles `jvm`, `iosArm64`, `iosSimulatorArm64`), le modèle pour les suivants.
- `innertube/`, `kugou/`, `lastfm/`, `fingerprint/` : modules Kotlin/JVM à porter en KMP.
- `shared/` : module KMP « façade » appelé par l'app SwiftUI ; dépend d'`innertubex` et de `lrclib` ;
  produit `Shared.xcframework` (voir « Pont Kotlin vers Swift »).
- `innertubex/` : sous-module git de Metrolist, déjà KMP avec cibles iOS. Branché par
  `includeBuild("innertubex")` (`settings.gradle.kts`) : **ne jamais modifier ses fichiers**. Ses
  tâches se lancent avec le préfixe `:innertubex:` (par exemple `./gradlew :innertubex:iosSimulatorArm64Test`).
- `resources/web/` : `po_token.html` et le solveur JavaScript (`solver/`, avec sa `LICENSE`), pour l'étape 10.
- `docs/` : analyse, règles de fork, licences tierces, notes sur YouTube.

## Comment est fait un module KMP

Modèle : [`lrclib/`](lrclib/). Un module Kotlin Multiplatform compile **un seul code source** pour
plusieurs plateformes. Ce qui ne peut pas être commun (le moteur HTTP, l'accès aux fichiers…) est
placé dans le dossier de sa plateforme.

```
lrclib/
├── build.gradle.kts          kotlin("multiplatform") ; cibles jvm(), iosArm64(), iosSimulatorArm64()
└── src/
    ├── commonMain/kotlin/    le code du module, pour toutes les cibles : jamais d'import java.*
    ├── commonTest/kotlin/    les tests, exécutés sur chaque cible (jvmTest et iosSimulatorArm64Test)
    ├── jvmMain/kotlin/       code propre à la JVM (ici : le moteur Ktor OkHttp)
    └── iosMain/kotlin/       code propre à iOS, commun à iosArm64 et iosSimulatorArm64 (ici : Darwin)
```

- **`expect` / `actual`** : `commonMain` déclare `internal expect fun platformEngine()` sans la
  définir ; `jvmMain` et `iosMain` fournissent chacun leur `actual fun platformEngine()`. Nommer ces
  fichiers `Nom.jvm.kt` et `Nom.ios.kt`.
- **Dépendances** : dans `kotlin { sourceSets { commonMain.dependencies { … } } }`, seulement des
  bibliothèques multiplateformes ; les autres vont dans `jvmMain` ou `iosMain`. Versions dans
  `gradle/libs.versions.toml`.
- **Tests sans réseau** : le client HTTP est construit par une fonction `internal` qui reçoit le
  moteur, pour que les tests lui passent un `MockEngine` (`ktor-client-mock`). Le code suspend se
  teste avec `runTest` (`kotlinx-coroutines-test`), les assertions avec `kotlin("test")`.
- **Vérifier** : `./gradlew :<module>:allTests` lance les tests JVM et ceux du simulateur iOS ; les
  résultats sont dans `<module>/build/test-results/`.
- **Garder l'API publique** et le nom de paquet d'InterTune ; les ajouts pour les tests restent
  `internal`.

## Pont Kotlin vers Swift

Kotlin/Native compile `shared` en un framework Objective-C : Swift voit les classes et fonctions
**publiques** de `shared` (pas celles d'`innertubex` ni de `lrclib`, qui ne sont pas « exportées »).
SKIE ajoute par-dessus une couche Swift qui rend cette API plus naturelle.

**Régénérer le framework** (après toute modification du code Kotlin) :

```
./gradlew :shared:assembleSharedXCFramework
```

Résultat : `shared/build/XCFrameworks/{debug,release}/Shared.xcframework`, avec les tranches
`ios-arm64` (iPhone) et `ios-arm64-simulator`. Ce dossier n'est pas versionné (`.gitignore`).

**Avant / après SKIE**, pour `suspend fun innertubexCheck(): String` :

```swift
// Sans SKIE : un « completion handler » (fonction de rappel), ou l'async généré par Swift,
// qui ne sait pas annuler la coroutine Kotlin.
SharedKt.innertubexCheck { texte, erreur in
    if let texte { print(texte) }
}

// Avec SKIE : une vraie fonction async ; annuler la Task Swift annule la coroutine Kotlin.
let texte = try await innertubexCheck()
```

À retenir :
- Une fonction Kotlin de premier niveau (`fun ping()` dans `Shared.kt`) devient `SharedKt.ping()`
  en Objective-C ; SKIE ajoute la forme Swift globale `ping()`.
- `suspend` → `async throws` : toute exception Kotlin arrive dans Swift comme une `Error`.
- Les types de base sont convertis : `String` → `String`, `List<String>` → `[String]`,
  `Int` → `Int32`, `Long` → `Int64`. Les génériques de nos propres classes sont en partie perdus :
  on garde donc une API `shared` simple, faite de types à nous.
- Kotlin a son propre ramasse-miettes : les objets Kotlin vivent tant que Swift les référence.

## Conventions

- **Un commit qui fonctionne par étape**, vérifié avant de committer.
- Messages en **conventional commits, en français** (`feat(ios): …`, `build: …`, `chore: …`).
- **Explications pédagogiques** : l'auteur débute en Kotlin et en Swift. Expliquer le « pourquoi »
  des choix (KMP, `expect`/`actual`, SwiftUI, Gradle) avec des mots simples, et commenter le code
  nouveau quand ce n'est pas évident.
- Mettre à jour ce fichier à la fin de chaque étape : l'étape courante et une ligne de journal.

## Journal

- **Étape 1** (29 nov. 2026) : app Android, `sabr`, `material-color-utilities`, sous-modules
  `taglib` et `ffMetadataEx`, `fastlane/`, `wiki/`, `assets/`, `.github/` et docs d'InterTune
  supprimés ; `docs/403.md` déplacé dans `docs/reference-youtube/` ; `po_token.html` et le solveur
  déplacés dans `resources/web/` ; Gradle allégé (`rootProject.name = "CrossTune"`) ; `CREDITS.md`
  ajouté. Paquet de `fingerprint` renommé de `com.dd3boh.outertune.fingerprint` en
  `com.dd3boh.fingerprint`.
- **Étape 2** (29 nov. 2026) : `lrclib` en KMP (`jvm`, `iosArm64`, `iosSimulatorArm64`) ; code dans
  `commonMain`, moteur Ktor OkHttp (`jvmMain`) ou Darwin (`iosMain`) choisi par `expect`/`actual` ;
  7 tests `MockEngine` dans `commonTest`, verts sur la JVM et le simulateur. `xcode-select` pointe
  vers les Command Line Tools, donc `xcrun simctl` échoue dans le terminal. Gradle trouve Xcode
  tout seul ; `xcodebuild` (étape 4) demandera `sudo xcode-select -s /Applications/Xcode.app`.
- **Étape 3** (29 nov. 2026) : module `shared` (KMP, `jvm` + iOS) avec `ping()` et
  `innertubexCheck()` (démarre QuickJS et charge le solveur EJS, sans réseau) ; 2 tests verts sur
  la JVM et le simulateur (iOS 26.5). `innertubex` branché par `includeBuild`, sans modifier ses
  fichiers ; ses 376 tests passent sur le simulateur, donc QuickJS fonctionne sur iOS. Kotlin
  2.2.21 → 2.4.20, Ktor 3.3.1 → 3.6.0, coroutines 1.10.2 → 1.11.0 et Gradle 9.1.0 → 9.8.0, pour
  suivre `innertubex`. `Shared.xcframework` statique (QuickJS inclus). SKIE 0.10.16 adopté,
  statistiques coupées. Licences confirmées : QuickJS MIT, quickjs-kt Apache-2.0, SKIE Apache-2.0.
