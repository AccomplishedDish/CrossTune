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
- **Vérifications sans contrôle de l'ordinateur** : ne jamais demander le contrôle de l'ordinateur,
  l'accessibilité, l'enregistrement d'écran, ni utiliser AppleScript ou System Events. Le
  simulateur se pilote uniquement avec `xcrun simctl`. Ce qui ne peut pas se vérifier ainsi (écran
  verrouillé, son, appels) va dans la liste des tests à faire sur l'iPhone (« Tests iPhone en
  attente »).

## Décisions prises

- Interface en **SwiftUI** ; cœur partagé en **Kotlin Multiplatform** (KMP).
- L'app Android d'InterTune est **supprimée** de ce dépôt (le clone InterTune suffit pour la lire).
- **iOS 17 minimum** (framework `Observation`, `@Observable`).
- **Pas de connexion au compte YouTube** dans le MVP.
- On **garde les noms de paquets** `com.zionhuang.innertube` et `com.metrolist.innertubex`, pour
  pouvoir fusionner plus tard avec InterTune et Metrolist.
- `innertubex` reste un **sous-module git** (`.gitmodules`).
- **Client web (étape 10)** : extracteur d'`innertubex` pour le déchiffrement ; PoToken par une
  `WKWebView` cachée (`po_token.html`, comme InterTune) qui se présente en **Safari de bureau**
  (page et requêtes BotGuard) ; dans la chaîne automatique après IOS ; « Forcer le client web » en
  Debug seulement.
- **SKIE** (Touchlab) est **adopté** (étape 3) : les fonctions `suspend` deviennent des `async` Swift.
  SKIE 0.10.16 n'a pas de variante pour Kotlin 2.4.20 (la plus proche : 2.4.0) mais fonctionne ;
  à revérifier à chaque montée de Kotlin. Ses statistiques (envoyées à Touchlab par défaut) sont
  coupées dans `shared/build.gradle.kts`.
- **Kotlin 2.4.20, Ktor 3.6.0, coroutines 1.11.0, Gradle 9.8.0** : alignés sur `innertubex`, car
  Kotlin/Native ne lit pas les klib d'un compilateur plus récent que le sien.
- `Shared.xcframework` est un framework **statique** (rien à embarquer ni à signer à part).
- Projet Xcode **généré par XcodeGen** depuis `ios/project.yml` (source de vérité) ; le
  `.xcodeproj` n'est pas versionné. **Swift 6** (vérification stricte de la concurrence).
- Xcode compile le Kotlin lui-même par `./gradlew :shared:embedAndSignAppleFrameworkForXcode`
  (phase de build, `ios/scripts/compile-kotlin.sh`) : une seule tranche, celle de la destination.

## Plan d'étapes

Chaque étape se termine par un commit qui fonctionne et une vérification concrète.

**Étape courante : 11.** Ronde « fluidité » faite avant (lancement, barre de recherche, saisie,
session audio : [`docs/fluidite.md`](docs/fluidite.md)). L'étape 10 est faite au simulateur (le client web joue des titres entiers,
voir « Étape 10 » sous le plan et [`docs/reference-youtube/potoken.md`](docs/reference-youtube/potoken.md)) ;
reste à la confirmer sur l'iPhone (« Tests iPhone en attente »).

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

### Étape 10 : décisions et état

- **Contenu** : quand VISIONOS, ses variantes et IOS échouent, le client web (WEB_REMIX), dont
  l'adresse est chiffrée (signature `s` et paramètre `n`, script du lecteur `base.js` ~2,7 Mo) et
  demande un **PoToken** (BotGuard).
- **Décisions prises** (30 nov. 2026) : (1) le déchiffrement passe par l'extracteur d'`innertubex`
  (`InnerTubeExtractor`, profil `WEB_REMIX` seul, audio MP4, QuickJS) et non par du code à nous dans
  `Stream.kt` ; (2) « Forcer le client web » existe en **Debug seulement** (`-forceWebClient YES`,
  interrupteur dans À propos → Debug) ; (3) une `WKWebView` cachée fabrique le PoToken comme
  InterTune (`po_token.html`) : elle ne charge rien elle-même, ne garde rien (stockage non
  persistant), et elle est détruite après une erreur ou 5 min sans servir.
- **État** : **marche au simulateur.** Le jeton était refusé (1 Mio puis 403, simulateur et
  iPhone) parce que la WebView, qui est WebKit, se présentait en Chrome : avec une identité
  **Safari de bureau** cohérente (page et requêtes BotGuard), le jeton de la vidéo est accepté.
  Deux défis possibles (`PoTokenChallenge`) : `CREATE` (InterTune, par défaut, plus rapide) et
  `WATCH_PAGE` (page de lecture, chemin `WEBPAGE_ATTESTATION` d'innertubex, en secours). Le client
  web est **dans la chaîne automatique** après IOS (`WEB_CLIENT_IN_CHAIN = true`, décidé sur
  mesures : il ne coûte rien tant qu'un autre client sert).

Hors MVP : bibliothèque et favoris (SwiftData), téléchargements, connexion au compte, Last.fm,
SABR, reconnaissance de musique (`fingerprint`).

## Organisation du dépôt

- `lrclib/` : module KMP (cibles `jvm`, `iosArm64`, `iosSimulatorArm64`), le modèle pour les suivants.
- `innertube/` : module KMP depuis l'étape 5 (voir « Fichiers d'innertube propres à la JVM »).
- `kugou/`, `lastfm/`, `fingerprint/` : modules Kotlin/JVM à porter en KMP.
- `ios/` : l'app SwiftUI. `project.yml` (XcodeGen), `CrossTune/` (code Swift et `Assets.xcassets`),
  `CrossTuneTests/` (tests Swift Testing, `xcodebuild test -scheme CrossTune -destination …`),
  `scripts/compile-kotlin.sh` (phase de build), `scripts/make-icon.swift` (icône provisoire) et
  `scripts/make-launch-logo.swift` (logo de l'écran de lancement, tiré de l'icône).
- `shared/` : module KMP « façade » appelé par l'app SwiftUI ; dépend d'`innertubex` et de `lrclib` ;
  produit `Shared.xcframework` (voir « Pont Kotlin vers Swift »).
- `innertubex/` : sous-module git de Metrolist, déjà KMP avec cibles iOS. Branché par
  `includeBuild("innertubex")` (`settings.gradle.kts`) : **ne jamais modifier ses fichiers**. Ses
  tâches se lancent avec le préfixe `:innertubex:` (par exemple `./gradlew :innertubex:iosSimulatorArm64Test`).
- `resources/web/` : `po_token.html` (copié dans l'app, page BotGuard de l'étape 10) et le solveur
  JavaScript (`solver/`, avec sa `LICENSE`) ; innertubex embarque le sien.
- `docs/` : analyse, règles de fork, licences tierces, notes sur YouTube (dont `reference-youtube/lecture-ios.md`, la lecture avec AVPlayer) ; `docs/captures/` : une
  capture d'écran par étape.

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

## Fichiers d'innertube propres à la JVM

Pour reporter un correctif d'InterTune (`innertube/src/main/java/…`), le chemin devient
`innertube/src/commonMain/kotlin/…`, sauf pour ce qui suit. Chaque modification de CrossTune dans un
fichier repris est signalée par un commentaire « CrossTune : ».

- **Déplacés tels quels en `jvmMain`** : `NewPipe.kt` (NewPipe et OkHttp).
- **Coupés en deux** :
  - `IpFamily.kt` : l'`enum IpFamily` et `AddressPolicy` sont dans `commonMain/…/AddressPolicy.kt` ;
    `IpFamily.of`, `AddressPolicy.order` (devenues des extensions), `FamilyDns` et `keepToFamily`
    restent dans `jvmMain/…/IpFamily.kt`.
  - `InnerTube.kt` : le moteur OkHttp et ses réglages (pool partagé, `pingInterval`, proxy,
    `keepToFamily`) et `forgetIdleConnections` sont dans `jvmMain/…/InnerTube.jvm.kt`
    (`platformHttpClient`) ; Darwin dans `iosMain/…/InnerTube.ios.kt`. `Locale.getDefault()` →
    `systemLocale()`, `java.net.Proxy` → `ProxyConfig` de Ktor (le même type sur la JVM),
    `ConcurrentHashMap` → `ConcurrentMap` de Ktor, `System.currentTimeMillis()` → `getTimeMillis()`.
  - `utils/Utils.kt` : `sha1` est un `expect` ; `jvmMain/…/utils/Sha1.jvm.kt` (MessageDigest) et
    `iosMain/…/utils/Sha1.ios.kt` (CommonCrypto). `toHex` sans `String.format`.
- **Retouchés en `commonMain`** : `YouTube.kt` (`ProxyConfig`, `newPipeCacheDir: PlatformFile`,
  `innerTube` en `internal`, `assert` retiré de `queue`, `String.format` de `transcript`),
  `PlayerAnswers.kt` (`getTimeMillis()`, `@Synchronized` commun défini dans `Platform.kt`).
- **Nouveaux** : `Platform.kt` (les `expect`), `SystemLocale.kt` (choix de `hl`/`gl` repris d'`App.kt`
  d'InterTune), `InnerTube.testEngine` (MockEngine des tests).
- **Tests** : les anciens tests JUnit sont dans `jvmTest` (avec leurs ressources) ; les nouveaux,
  communs, dans `commonTest` (réponses enregistrées dans `commonTest/resources/search/`, recopiées
  en Kotlin par la tâche Gradle `generateFixtures`, car iOS n'a pas d'accès commun aux fichiers).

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

## App iOS

**Générer et ouvrir le projet** (après un clone, ou après avoir modifié `project.yml` ou
ajouté/supprimé un fichier Swift) :

```
brew install xcodegen        # une seule fois
cd ios && xcodegen generate && open CrossTune.xcodeproj
```

**Compiler et lancer sur le simulateur**, en ligne de commande :

```
cd ios
xcodebuild -scheme CrossTune -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath build/DerivedData build
xcrun simctl boot 'iPhone 17' 2>/dev/null; open -a Simulator
xcrun simctl install booted build/DerivedData/Build/Products/Debug-iphonesimulator/CrossTune.app
xcrun simctl launch booted dev.accomplished.crosstune
```

Dans Xcode : choisir un simulateur iPhone en haut, puis ⌘R.

**Scénario de vérification (Debug seulement)**, par arguments de lancement : `-searchQuery "…"`
lance la recherche, `-autoplayFirst YES` lit le premier résultat, `-openNowPlaying YES` ouvre le
lecteur plein écran, `-seekToEndAfter 35` saute à 10 s de la fin une fois la position à 35 s,
`-seekScript "0:100 8:30 0.3:-10"` enchaîne des déplacements « attente:cible » (attente en
secondes depuis le déplacement précédent ; cible négative = depuis la fin). Le journal du lecteur
(positions toutes les 5 s, chaque déplacement numéroté, « Fin de lecture ») se suit avec :

```
xcrun simctl spawn booted log stream --level info --predicate 'subsystem == "dev.accomplished.crosstune"'
```

**Barre de progression et déplacements (correctif après l'étape 9).** `SeekTracker.swift` tient
les règles, testées par `CrossTuneTests/SeekTrackerTests.swift` : un seul déplacement actif (le
dernier gagne, la fin des précédents est ignorée), position affichée figée sur le doigt pendant le
glissement, chaque déplacement lié à une place de la file (changer de titre l'annule, ainsi que le
glissement), déplacement demandé pendant le chargement envoyé dès que la piste est prête.
`ScrubBar` (`PlayerViews.swift`) remplace le `Slider` de SwiftUI : `DragGesture`, pas d'inertie, un
seul déplacement au lever du doigt (`beginScrub` / `moveScrub` / `endScrub` du lecteur). Arguments
Debug : `-stressScript "skipseek seeks scrubnext"` (10 « Suivant » en 2 s puis 10 glissements ;
20 glissements ; glissement pendant un « Suivant ») avec un contrôle par passage (« Contrôle n°… :
OK », catégorie `Stress`), et `-seekDelay 0.8` (fin de chaque déplacement retardée, comme un réseau lent).

**Règles de lecture (correctifs après l'étape 9).** `PlaybackRules.swift` (testé par
`PlaybackRulesTests`) : l'état suit l'**intention de jouer** (`intendsToPlay`), pas les signaux
d'AVPlayer, qui annonce « en pause » à chaque remplacement de piste. « Vider » garde la radio ; quand
le titre en cours est le dernier et qu'aucune radio ne peut plus en ajouter, la radio de ce titre
est lancée (`needsRadioForCurrent`). Un titre ajouté après la fin de la file est joué. Chaque
déplacement recentre les paroles (`LyricsModel.resyncCount`, `followTarget`). Argument Debug
`-bugScript "pausetap previous clear end"` : un scénario par bug, conclu par « Bug … : OK ».
« Vider » ne retire que les titres à venir (l'historique reste pour « Précédent ») ; la radio
n'ajoute aucun titre déjà dans la file. Un titre qui ne démarre pas passe au suivant après 2 s
(« Titre suivant… »), arrêt au 3e échec d'affilée (`FailureStreak`) ; un échec en pleine lecture
garde « Réessayer ». La pochette de l'écran verrouillé est liée au videoId.

**Démarrage d'un titre (correctif après l'étape 9).** `StartupGate.swift` (testé par
`StartupTests.swift`, qui injecte de fausses fonctions dans `PlayerController(queue:lyrics:fetchStream:)`) :
du chargement d'un titre à son premier son (ou son échec), la radio et la préparation des autres
titres attendent ; seules l'adresse et les paroles passent. Le titre précédent reste prêt (piste
gardée en le quittant), en plus des 3 suivants. `-skipScript "prev"` mesure « Précédent » ; le
premier titre est mesuré aussi (« Saut n°1 (Recherche…) »). Mesures :
`docs/reference-youtube/lecture-ios.md`, « Démarrage depuis la recherche et « Précédent » ».

**Récupérer les journaux de l'iPhone** (par exemple quand un déplacement échoue) : les messages
du lecteur sont au niveau `notice` ou `error`, qu'iOS garde un moment (de quelques heures à un jour
selon l'activité). Noter l'heure, puis, le plus tôt possible :

1. Brancher l'iPhone au Mac (USB), le déverrouiller.
2. Ouvrir **Console.app** (Applications → Utilitaires), choisir l'iPhone dans la colonne de gauche.
3. Pour reproduire en direct : cliquer « Démarrer la diffusion », menu Action → cocher « Inclure
   les messages d'info », puis taper `subsystem:dev.accomplished.crosstune` dans la recherche.
4. Pour récupérer ce qui s'est passé avant : dans un terminal,
   `sudo log collect --device --last 1h --output ~/Desktop/crosstune.logarchive` (1h, 4h…),
   puis ouvrir le `.logarchive` dans Console.app et filtrer de même. Le copier-coller à Claude.

Chaque déplacement donne trois lignes : « Déplacement n°N : demandé… » (état avant), « … terminé
en X ms » (position atteinte), puis 3 s après « la lecture a repris » ou, en erreur, la position et
la raison d'attente d'AVPlayer. « Journal d'accès » / « Journal d'erreurs d'AVPlayer » montrent les
connexions à `googlevideo.com`.

**Comment le Kotlin arrive dans l'app.** Avant de compiler le Swift, Xcode lance la phase
« Compiler le code Kotlin » (`ios/scripts/compile-kotlin.sh`), qui appelle
`./gradlew :shared:embedAndSignAppleFrameworkForXcode`. Gradle lit les variables d'Xcode
(`CONFIGURATION`, `SDK_NAME`, `ARCHS`) et dépose `Shared.framework` dans
`shared/build/xcode-frameworks/<Debug|Release>/<sdk>/`, où le cherche `FRAMEWORK_SEARCH_PATHS`.
Pourquoi cette tâche plutôt que `assembleSharedXCFramework` : elle ne compile que la tranche
nécessaire (plus rapide), toujours dans la bonne configuration, et Gradle ne refait rien si le
Kotlin n'a pas changé. Le script choisit un JDK 21 si `JAVA_HOME` est vide (Xcode ne lit pas
`~/.zshrc`). `ENABLE_USER_SCRIPT_SANDBOXING = NO` : le bac à sable de Xcode empêcherait Gradle
d'écrire hors d'`ios/`. `assembleSharedXCFramework` reste utile pour la CI (étape 11).

**Fluidité (avant l'étape 11).** Mesures et tableau avant/après : [`docs/fluidite.md`](docs/fluidite.md).
`Fluidity.swift` : journal `Launch` et signposts (Points of Interest) de chaque étape du lancement
depuis le début du processus, jusqu'au « premier écran interactif » (trois images de suite à
l'heure) ; arguments `-watchMainThread YES` (blocages du fil principal, `-watchThreshold 16`),
`-focusSearch 3`, `-focusPlainFieldFirst YES`, `-typeScript "daft punk|daft p"`, `-typeInterval 120`,
`-noKeyboardWarmup YES`. En Release, les scénarios n'existent qu'en compilant avec `MEASURE`
(commande dans `docs/fluidite.md`). Règles : rien de lourd avant le premier écran (QuickJS, WebView,
radio naissent à la demande ; `SystemMediaControls` au premier titre) ; écran de lancement
`UILaunchScreen` (logo `LaunchLogo` sur `LaunchBackground`, section `info:` de `project.yml`) ;
`AudioSession.swift` règle la session audio sur une file série, jamais sur le fil principal, **mais
la lecture l'attend** (règle ci-dessous) ;
`KeyboardWarmup.swift` charge le système de saisie d'iOS juste après le premier écran ; les
suggestions attendent 250 ms sans lettre (`SearchModel`, testé par `SearchModelTests`), avec
annulation et cache, et les appels Kotlin de la recherche sont `nonisolated`.

**Règle : session audio active, puis commandes, puis AVPlayer.** iOS ne montre l'app sur l'écran
verrouillé, dans la Dynamic Island et dans le Centre de contrôle que si, au moment où le son
démarre, sa session `.playback` est active et au moins une commande `MPRemoteCommandCenter` est
enregistrée. Chaque `play`/`playImmediately` passe donc par `PlayerController.startPlaying`, qui
crée `SystemMediaControls` s'il manque, puis attend `AudioSession.activate()` (hors du fil
principal, redemandée à chaque lecture, sans cache) par `SessionFirstStarter` : une pause ou un
autre titre pendant l'activation annule la lecture. Ne jamais appeler `player.play()` directement.
Testé par `CrossTuneTests/SessionFirstTests.swift` ; le journal `Player` donne pour chaque lecture
« Ordre de lecture (…) : session active → commandes enregistrées → rate 1.0 : OK ».
`MPNowPlayingInfoCenter` reçoit `nowPlayingInfo` et `playbackState` à chaque changement.

**Icône** : provisoire, dessinée par `swift ios/scripts/make-icon.swift <sortie.png>` (deux ondes
qui se croisent). Une seule image 1024 × 1024, opaque ; Xcode en tire toutes les tailles.

**Lecture en arrière-plan et système (étape 7).** `UIBackgroundModes` = `audio` est écrit par
XcodeGen dans `ios/CrossTune/Info.plist` (section `info:` de `project.yml` ; ne pas modifier ce
fichier à la main). `SystemMediaControls.swift` gère l'écran verrouillé (`MPNowPlayingInfoCenter`),
les commandes du système (`MPRemoteCommandCenter` : lecture, pause, basculer, déplacement,
suivant/précédent depuis l'étape 8), les interruptions et les sorties audio. Arguments
Debug pour imiter ces événements (l'app réagit, iOS n'est pas en jeu) : `-simulateInterruption
"10:6"`, `-simulateRouteLoss 10`, `-pauseFor "10:30"`, `-expireStreamAfter 20`. Attention : le
simulateur ne suspend pas les apps en arrière-plan, même sans `UIBackgroundModes` ; seul l'iPhone
prouve la lecture écran verrouillé.

**File d'attente (étape 8).** `QueueModel.swift` : la file (titres, place du titre en cours,
radio), sans AVPlayer, testée par `CrossTuneTests/QueueModelTests.swift`. `PlayerController` la
joue : fin d'un titre → le suivant ; dès qu'un titre joue, adresse et piste des 3 suivants
préparées (« Préparé à l'avance (n°k à venir) ») ; 3 titres restants ou moins → page suivante de
la radio. Chaque saut de titre est mesuré du toucher au premier son (« Saut n°… : premier son en
X ms », signposts « Saut de titre » dans Instruments) ; scénario Debug `-skipScript "next far near"`.
`QueueView.swift` : l'écran de la file (bouton ≡ du lecteur plein écran). Arguments Debug :
`-chainTracks 3` (saute à 25 s de la fin de 3 titres de suite ; le journal donne « Enchaînement n°…
joue X ms après la fin du précédent »), `-openQueue YES`, `-skipToQueueIndex 47`.

**Paroles (étape 9).** `shared` expose `lyrics(videoId, title, artists, album, durationSeconds)`
(`Lyrics.kt`) : LRCLIB (recherche exacte puis large, titre nettoyé, règles de choix d'InterTune
reprises dans `com/dd3boh/outertune/lyrics/LyricsMatch.kt`), puis l'onglet « Paroles » de YouTube
Music en repli ; analyse LRC dans `Lrc.kt` (écrite pour CrossTune, pas celle de Gramophone).
App : `LyricsModel.swift` (chargement au début de chaque titre, cache pour la session, ligne en
cours par `LyricsTiming`, testés par `CrossTuneTests/LyricsTimingTests.swift`), `LyricsView.swift`
(bouton « Paroles » du lecteur plein écran). Position toutes les 100 ms. Argument Debug
`-openLyrics YES` ; le journal (catégorie `Lyrics`) donne les débuts des lignes, puis chaque
changement de ligne avec son écart.

**Client web (étape 10).** `shared` : `WebClient.kt` (l'extracteur d'innertubex limité à
WEB_REMIX, MP4, sans HLS ni SABR ; `TimedCipher` mesure le déchiffrement ; requêtes sans cookie),
`PoToken.kt` (`BotGuardPage`, l'interface que Swift implémente ; `WebPoTokenProvider`, le
`TokenProvider` d'innertubex : Create, runBotGuard, GenerateIT, jetons, cache jusqu'à l'expiration
moins 10 min, délai 20 s), `setForceWebClient`, `installBotGuardPage`. App : `BotGuardPage.swift`
(la WKWebView cachée, `callAsyncJavaScript`, règle de contenu qui bloque tout, 10 s par script),
`StreamLog.swift` (journal de chaque adresse, catégorie `Stream` : client utilisé, refus des
précédents, et pour le client web PoToken, déchiffrement et vérification du dernier octet ; la
page journalise dans `PoToken`). Arguments Debug : `-forceWebClient YES`,
`-poTokenChallenge WATCH_PAGE` (défi de la page de lecture au lieu de `Create`), `-dumpStreams YES`
(adresse, taille et en-têtes de chaque flux dans `Library/Caches/streams/<videoId>.txt` du
conteneur, `xcrun simctl get_app_container booted dev.accomplished.crosstune data`, pour curl).
Tests : `PoTokenTest`, `WebClientTest` (réponse WEB_REMIX enregistrée, vrai extracteur sur
MockEngine) ; sonde réseau `WebClientProbe` (`WEB_PROBE=1`, jeton factice ou `WEB_POT`).

**Tests à faire sur l'iPhone (étape 7)**, journal ouvert dans Console.app (catégories `Player`
et `System`) :

1. Lancer une chanson, verrouiller l'iPhone : la musique continue ; l'écran verrouillé montre
   titre, artiste, pochette, la bonne durée (pas le double) et la position qui avance.
2. Depuis l'écran verrouillé : pause, lecture, puis faire glisser la barre : la musique repart à
   la nouvelle position. Les boutons suivant/précédent sont grisés.
3. Centre de contrôle et bouton des écouteurs (ou double toucher AirPods) : lecture/pause.
4. Se faire appeler (ou lancer Siri, ou une alarme du minuteur) pendant la lecture : pause ;
   raccrocher / refuser : la lecture reprend seule (« Interruption : fin (reprise proposée : true) »).
   Après un appel accepté et long, iOS peut ne pas proposer la reprise : c'est normal.
5. Débrancher les écouteurs filaires ou éteindre le casque Bluetooth : pause (pas de son sur le
   haut-parleur). Les rebrancher ne relance pas.
6. Mettre en pause, attendre longtemps (une nuit, l'adresse vaut ~6 h), relancer : la chanson
   repart à la même position (« Adresse expirée pendant la pause »).
7. Déplacer la barre dans l'app sur réseau mobile, loin de ce qui est chargé (voir le diagnostic
   du déplacement) ; en cas d'échec, récupérer le journal.

## Tests iPhone en attente

Ce que le simulateur ne peut pas prouver (voir les contraintes). Cocher au fur et à mesure, journal
ouvert dans Console.app (« Récupérer les journaux de l'iPhone ») :

- [ ] Appel ou Siri pendant la lecture : pause, puis reprise seule à la fin de l'interruption.
- [ ] Pause d'une nuit, puis reprise : la chanson repart à la même position (« Adresse expirée
  pendant la pause »).
- [ ] Débranchement des écouteurs ou coupure du Bluetooth : pause, pas de son sur le haut-parleur.
- [ ] Déplacement dans la chanson en 4G, loin de ce qui est chargé : la lecture reprend à la
  nouvelle position.
- [ ] (Étape 8) Écran verrouillé, en 4G : laisser finir un titre ; le suivant démarre seul, sans
  silence notable, et l'écran verrouillé montre son titre et sa pochette.
- [ ] (Étape 8) Suivant / précédent depuis l'écran verrouillé, le Centre de contrôle et les
  écouteurs (double et triple appui) ; « Précédent » après 3 s revient au début du titre.
- [ ] (Étape 8) Écran de la file : glisser une ligne vers la gauche la retire ; « Modifier » puis
  les poignées réordonnent (aussi : appui long puis déplacer) ; l'ordre est respecté à l'enchaînement.
- [ ] (Étape 8) Appui long sur un résultat : « Lire ensuite » et « Ajouter à la file ».
- [ ] (Étape 8) Laisser jouer la radio longtemps écran verrouillé (≥ 1 h) : elle charge sa page
  suivante sans s'arrêter.
- [ ] (Saut de titre) En 4G puis en Wi-Fi, toucher « Suivant » quelques secondes après le début
  d'un titre : le son démarre en moins d'une demi-seconde (journal : « Saut n°… : premier son en
  X ms », « piste préparée ») ; pas de coupure ni de blocage juste après le démarrage.
- [ ] (Étape 9) Paroles d'un titre connu : la ligne en évidence suit le chant, écran allumé, y
  compris après être revenu de l'arrière-plan.
- [ ] (Étape 9) Faire défiler les paroles au doigt : le suivi s'arrête, puis reprend seul ~4 s
  après ; toucher une ligne : la lecture repart à cette ligne.
- [ ] (Barre) Faire glisser la barre vite et la lâcher d'un coup sec : le curseur s'arrête sous le
  doigt, un seul « Déplacement n°… » dans le journal, la lecture repart de là.
- [ ] (Barre) Spammer « Suivant » puis déplacer la barre plusieurs fois de suite, en 4G : la
  position finale est la dernière lâchée, sur le bon titre ; aucun retour en arrière.
- [ ] (Barre) Garder le doigt sur la barre pendant qu'un titre se termine : le titre suivant
  démarre au début (« Glissement annulé : le titre a changé »).
- [ ] (Lecture) En pause, toucher un autre titre dans la recherche (et un titre de la radio, dont
  l'adresse est déjà prête) : il démarre toujours.
- [ ] (Lecture) « Précédent » après 3 s, paroles ouvertes et défilées au doigt : barre, temps,
  écran verrouillé et paroles reviennent au début aussitôt, même en 4G.
- [ ] (Lecture) « Vider » la file : la radio la remplit de nouveau dans les secondes qui suivent,
  et « Précédent » au début d'un titre revient encore au titre joué avant.
- [ ] (Démarrage) En 4G puis en Wi-Fi, toucher un titre de la recherche : premier son en moins
  d'1 s en Wi-Fi (journal « Saut n°… (Recherche…) : premier son en X ms ») ; la radio arrive
  ensuite (« Titre démarré : travail mis de côté lancé »).
- [ ] (Démarrage) « Suivant » puis « Précédent » dans les 3 s : le titre d'avant repart en moins
  d'une demi-seconde (« Saut n°… (Précédent…) », « piste préparée »), en 4G aussi.
- [ ] (Échec) Mode avion, toucher un titre jamais joué de la file : « Titre suivant… », puis au plus
  deux sauts et « 3 titres de suite n'ont pas pu être lus : lecture arrêtée » ; le réseau revenu,
  « Réessayer » relance.
- [ ] (Écran verrouillé) Enchaîner deux titres de même nom (une reprise) : chacun garde sa pochette.
- [ ] (Radio) Lancer un titre, ajouter à la main un titre que la radio proposerait : il n'apparaît
  pas une seconde fois quand la radio remplit la file.
- [ ] (Lecture) Écran verrouillé, jouer le dernier titre d'une file faite à la main (« Lire
  ensuite » sur une file vide) : la radio de ce titre se charge et la lecture continue sans arrêt.
- [ ] (Étape 9) En mode avion, ouvrir les paroles d'un nouveau titre : « Paroles indisponibles »,
  puis « Réessayer » une fois le réseau revenu.
- [ ] (Étape 10, à refaire après le correctif du User-Agent) À propos → Debug → « Forcer le client
  web », lancer un titre et le laisser jouer **jusqu'au bout**, en Wi-Fi puis en 4G. Journal
  `Stream` : « client utilisé : WEB_REMIX » et « vérification du dernier octet … HTTP 206 » ; pas
  d'arrêt vers 1 Mo (environ 1 min de musique). Noter les durées « PoToken » et « déchiffrement »
  du 1er et du 2e titre. Puis laisser s'enchaîner 2 titres écran verrouillé.
- [ ] (Étape 10) Même chose après avoir relancé l'app avec l'argument `-poTokenChallenge
  WATCH_PAGE` (schéma Xcode → Run → Arguments) : le défi de la page de lecture marche aussi.
- [ ] (Fluidité) Lancer l'app installée **sans Xcode** (icône de l'écran d'accueil, build Release
  si possible) : le logo s'affiche aussitôt, sur fond blanc ou noir selon le mode, puis l'écran de
  recherche en moins d'1 s ; jamais d'écran noir. Journal `Launch` : « premier écran interactif à
  … ms ». Refaire après avoir fermé l'app depuis le sélecteur d'apps (lancement à froid).
- [ ] (Fluidité) Juste après le lancement : aucun clavier ni barre de saisie ne clignote (« Clavier
  préparé en … ms ») ; puis toucher la barre de recherche : le clavier monte sans à-coup.
- [ ] (Fluidité) Taper vite « daft punk » : la saisie suit le doigt, une seule « Suggestions :
  requête n°… » (catégorie `Search`) après la dernière lettre ; effacer deux lettres puis les
  retaper : les suggestions reviennent sans nouvelle requête.
- [ ] (Fluidité) Lancer un titre depuis Xcode : plus d'avertissement « AVAudioSession_iOS.mm …
  UI unresponsiveness » ; puis les tests de l'étape 7 (écran verrouillé, appel ou Siri avec reprise,
  écouteurs débranchés) : rien ne change (« Session audio : activée … (hors du fil principal) »).
- [ ] (Lecture en cours) Lancer un titre depuis la recherche, verrouiller : CrossTune est sur
  l'écran verrouillé (titre, pochette, position qui avance). Déverrouiller, quitter l'app : la
  Dynamic Island montre la lecture (ou la pastille en haut sur un iPhone sans Dynamic Island) ;
  le Centre de contrôle aussi, avec lecture/pause qui marche. Refaire après une pause puis une
  reprise, et après un appel ou Siri. Journal `Player` : « Ordre de lecture … : OK » à chaque fois.
- [ ] (Étape 10) Interrupteur coupé : la lecture est comme avant (« client utilisé : VISIONOS »),
  aucune ligne `PoToken` dans le journal.

## Installer sur mon iPhone

À faire soi-même dans Xcode, avec un Apple ID gratuit (pas besoin du programme développeur payant) :

1. **Ajouter son Apple ID** : Xcode → Réglages (⌘,) → Comptes → « + » → Apple ID.
2. **Choisir l'équipe** : ouvrir `CrossTune.xcodeproj`, cliquer sur le projet CrossTune → cible
   CrossTune → onglet « Signing & Capabilities » → Team : « Ton nom (Personal Team) ». Laisser
   « Automatically manage signing » coché. Si Xcode dit que l'identifiant est déjà pris, changer
   `PRODUCT_BUNDLE_IDENTIFIER` *localement* (par exemple `dev.accomplished.crosstune.<pseudo>`).
   Ne pas committer l'équipe : `xcodegen generate` la remet à vide (c'est voulu, `project.yml` est
   public). Pour ne pas la ressaisir, on peut la noter dans Xcode à chaque génération.
3. **Brancher l'iPhone** en USB (ou même Wi-Fi après un premier branchement), le déverrouiller et
   accepter « Faire confiance à cet ordinateur ».
4. **Activer le mode développeur** sur l'iPhone : Réglages → Confidentialité et sécurité → Mode
   développeur → activer, redémarrer, confirmer. (L'option n'apparaît qu'après que Xcode a vu
   l'iPhone une fois.)
5. **Lancer** : choisir l'iPhone en haut de la fenêtre Xcode, puis ⌘R. La première compilation
   pour l'iPhone recompile le Kotlin pour `iosArm64` (quelques minutes).
6. **Faire confiance au développeur** au premier lancement : Réglages → Général → VPN et gestion de
   l'appareil → ton Apple ID → « Faire confiance ». Relancer l'app.
7. **Limite de 7 jours** : avec un Apple ID gratuit, le certificat expire au bout de 7 jours ;
   l'app refuse alors de s'ouvrir. Il suffit de la relancer depuis Xcode (⌘R) pour la re-signer.
   Autres limites : 3 apps installées ainsi à la fois, 10 identifiants d'app par semaine.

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
- **Étape 4** (29 nov. 2026) : app SwiftUI `ios/` générée par XcodeGen 2.49.0 (`project.yml`),
  `dev.accomplished.crosstune`, iOS 17, iPhone seul, Swift 6 sans difficulté. Phase de build
  `embedAndSignAppleFrameworkForXcode` ; `ContentView` affiche `ping()` et `innertubexCheck()`
  (chargement, succès, erreur avec « Réessayer »). Icône provisoire originale. Vérifié sur le
  simulateur iPhone 17 (iOS 26.5, Xcode 26.6) : `docs/captures/etape-4.png`. `xcode-select` pointe
  maintenant vers Xcode.app. Avertissement connu de l'éditeur de liens : les objets QuickJS
  (quickjs-kt, via innertubex) sont compilés pour iOS 26.5 minimum alors que l'app vise iOS 17 ;
  sans effet sur un appareil en iOS 26, à surveiller pour un iPhone resté en iOS 17/18.
- **Étape 5** (29 nov. 2026) : `innertube` en KMP (`jvm`, `iosArm64`, `iosSimulatorArm64`), fichiers
  déplacés avec `git mv` (liste plus haut) ; moteur Darwin sur iOS, SHA-1 par CommonCrypto. 7 tests
  communs sans réseau (réponses de YouTube Music « daft punk » et « daft p » enregistrées une fois,
  sans `visitorData`), verts sur la JVM et le simulateur ; les 65 anciens tests JVM passent aussi.
  `shared` expose `searchSongs(query)` (→ `SearchResultItem` : videoId, titre, artistes, album,
  durée, pochette en 226 px) et `searchSuggestions(query)`. App : `SearchView` (`.searchable`,
  suggestions, pochettes `AsyncImage`, états chargement/vide/erreur) et `SearchModel` (`@Observable`) ;
  « À propos » avec `ping()`, la GPL-3.0 (`LICENSE` copié dans l'app), le dépôt et les crédits.
  Argument de lancement Debug `-searchQuery "daft punk"`. Capture : `docs/captures/etape-5.png`.
  Problème trouvé : YouTube répond 400 à `hl=en-CA` (langue du simulateur) ; la règle d'InterTune
  (langue seule d'abord, liste des langues connues de YouTube) est reprise dans `SystemLocale.kt`.
  Les tests Gradle sur le simulateur n'ont pas accès au vrai réseau (erreur TLS -1200) : sans effet,
  les tests n'en ont pas besoin, et l'app, elle, se connecte normalement.
- **Étape 6** (29 nov. 2026) : correctif d'abord, toucher une suggestion lance la recherche. `shared`
  expose `streamUrl(videoId)` → `AudioStream` (url, en-têtes, itag, taille, durée, expiration,
  client) et `forgetStreamUrl` (`Stream.kt`). Clients dans l'ordre d'InterTune : VISIONOS,
  VISIONOS_1_04, VISIONOS_SAFARI, IOS ; visitorData obtenu par ANDROID_VR s'il manque, et renouvelé
  une fois si tout échoue ; audio MP4 seul (itag 140, sinon le meilleur MP4, jamais WebM). Chaque
  adresse est vérifiée en demandant son **dernier octet** (un HEAD ne voit pas la coupure à 1 Mo) ;
  cache jusqu'à 10 min avant l'expiration. 10 tests communs (réponse VISIONOS enregistrée et
  nettoyée), verts sur la JVM et le simulateur ; sonde réseau `StreamProbe` (`STREAM_PROBE=1`).
  Flux vérifiés avec curl : 4 titres (`gAjR4_CbPpQ`, `Jb6gcoR266U`, `4IJI6soiQhI`, `SXoQHp2cQQc`),
  tous par VISIONOS en itag 140, téléchargés **en entier** (3,4 à 7,0 Mo, taille = `contentLength`).
  Sans `Range`, YouTube bride à ~32 Ko/s ; sans `Range` et avec un autre User-Agent, 2 titres
  coupés vers 760 Ko. App : `PlayerController` (`@Observable`, `AVPlayer`, `AVAudioSession`
  `.playback`), mini-lecteur et lecteur plein écran (`PlayerViews.swift`). En-têtes passés par
  `AVURLAssetHTTPHeaderFieldsKey`, suffisant (pas de `AVAssetResourceLoaderDelegate`). Problème
  trouvé : AVFoundation **double la durée** des MP4 fragmentés de YouTube (silence après la fin) ;
  corrigé par `forwardPlaybackEndTime` = durée de YouTube. Simulateur : 35 s de lecture en temps
  réel, saut à 216 s, « Fin de lecture à 226,4 s ». Détails : `docs/reference-youtube/lecture-ios.md`.
  Capture : `docs/captures/etape-6.png`.
- **Diagnostic du déplacement** (29 nov. 2026) : chaque déplacement est journalisé (état avant,
  durée de YouTube et d'AVFoundation, tampon, résultat, vérification 3 s après, journaux d'accès et
  d'erreurs) ; argument Debug `-seekScript`. Mesures : ~40 déplacements sur le simulateur arrivent
  à la position exacte en 40-55 ms ; 72 requêtes `Range` curl (début, milieu, fin, deux User-Agent,
  à 0, 5 et 15 min) toutes 206 et complètes : ni la position visée (1), ni YouTube (2), ni l'expiration
  (3, ~6 h) ne sont en cause. Trois défauts reproduits et corrigés : déplacement pendant le
  chargement perdu (AVPlayer sans piste) ; après la fin, déplacement laissé en pause ; blocage
  à 0,1 s de la fin (1 fois sur ~17, AVPlayer attend les données de la durée doublée) traité comme
  la fin. Journaux du lecteur au niveau `notice` (gardés par l'iPhone) ; comment les récupérer :
  « Récupérer les journaux de l'iPhone ». Limite : le simulateur charge tout le fichier d'un coup,
  donc les `Range` au milieu d'AVPlayer restent à confirmer sur l'iPhone.
- **Étape 7** (29 nov. 2026) : `UIBackgroundModes` audio (`info:` de XcodeGen, qui écrit
  `ios/CrossTune/Info.plist` ; versions reprises de `MARKETING_VERSION`), session `.playback`
  activée à chaque lecture. `SystemMediaControls` : écran verrouillé (titre, artiste, album,
  pochette 720 px, durée de YouTube, position, vitesse ; mis à jour à chaque lecture, pause,
  déplacement et chanson), commandes lecture/pause/basculer/déplacement, suivant/précédent
  désactivés, interruptions (pause, reprise si `shouldResume` et qu'on jouait), sortie perdue
  (pause), services audio redémarrés. `PlayerController` : `pause()`/`resume()`, `intendsToPlay`,
  reprise après une longue pause par une nouvelle adresse à la même position. Vérifié sur le
  simulateur : compilation sans avertissement Swift, la position avance après passage en arrière-
  plan (Réglages ouvert), journal de l'écran verrouillé correct (« Derezzed », 262,2 s, vitesse 1,
  pochette 720 × 720). Mais le simulateur continue aussi **sans** `UIBackgroundModes` (contrôle
  fait) : l'arrière-plan réel, l'écran verrouillé et les interruptions restent à tester sur
  l'iPhone (liste plus haut). Pas de capture d'écran verrouillé (pas de contrôle de l'ordinateur) ;
  interruptions, sortie perdue et expiration simulées non lancées.
- **Étape 8** (29 nov. 2026) : `shared` expose `radio(videoId)` et `radioMore(continuation)`
  (`Radio.kt`, `YouTube.next` comme `YouTubeQueue` d'InterTune : la chanson, puis l'automix
  RDAMVM qu'elle annonce, puis les pages suivantes) ; mêmes `SearchResultItem` que la recherche,
  sans la chanson de départ ni doublon. 5 tests communs sur 3 réponses `next` enregistrées (sans
  visitorData ni suivi, 12 titres par page), verts sur la JVM et le simulateur. App : `QueueModel`
  (lire maintenant, lire ensuite, ajouter avant la radio, retirer, réordonner, vider, précédent à
  3 s), 18 tests Swift Testing (nouvelle cible `CrossTuneTests`) ; toucher un résultat = nouvelle
  file + radio ; menu contextuel « Lire ensuite » / « Ajouter à la file » ; boutons et commandes
  système suivant/précédent ; écran de la file ; `MPNowPlayingInfoCenter` à chaque titre (avec
  place dans la file). Simulateur : 3 enchaînements (4 titres) en **48, 49 et 33 ms**, adresse du
  suivant prête 18 à 19,5 s avant la fin ; radio 50 titres, page suivante +21 (doublons écartés).
  Problèmes : Swift 6 refuse d'envoyer `RadioContinuation` (classe Kotlin) hors du fil principal,
  réglé par `@unchecked Sendable` (objet immuable) ; `EditButton` s'affichait « Edit » (l'app ne
  déclare pas de langue), remplacé par un bouton « Modifier ». Glisser et réordonner au doigt non
  vérifiables avec `simctl` : dans les tests iPhone. Capture : `docs/captures/etape-8.png`.
- **Saut de titre plus rapide** (29 nov. 2026) : mesuré du toucher au premier son (journal
  « Saut n°… » et signposts, `-skipScript`). Avant : « Suivant » 4 s après le début d'un titre
  0,75-0,95 s (adresse 0,2-0,4 s dont vérification 50-260 ms, puis en-tête lu par AVFoundation
  0,4-0,6 s) ; titre préparé ~0,19 s. Les 3 titres suivants sont maintenant préparés (adresse et
  `AVURLAsset` chargé) dès que le titre en cours joue et après chaque changement de la file ;
  `streamUrl` rejoint une demande déjà en cours (une requête et une vérification par adresse) ;
  `playImmediately` évite une attente de tampon de 0,4 s (1 fois sur 10). Après : « Suivant »
  183-209 ms, enchaînements 149-246 ms ; saut au-delà des 3 préparés inchangé (0,6-1,9 s).
  Détails : `docs/reference-youtube/lecture-ios.md`, « Passage au titre suivant ».
- **Étape 9** (29 nov. 2026) : `lyrics()` dans `shared` : LRCLIB d'abord (`get` puis `search`,
  tous les artistes puis le premier seul, durée à 3 s près pour des paroles synchronisées, 10 s
  pour des simples, versions « Live »/« Acoustic »… écartées), instrumental signalé, repli sur
  YouTube Music (paroles simples). `LyricsMatch` d'InterTune porté en commun (NFKD par
  `expect`/`actual`, sans HanFold ni les écritures, qui servaient à KuGou). Analyseur LRC à nous
  (plusieurs horodatages, fractions de 1 à 3 chiffres, `[offset:]`, temps par mot retirés, lignes
  vides fusionnées) ; Gramophone non repris (Android, 1 500 lignes). 20 tests communs (paroles et
  chansons inventées), verts sur la JVM et le simulateur. App : vue des paroles (ligne en cours
  centrée et animée, toucher = déplacement, défilement manuel = suivi suspendu 4 s), états
  chargement / pas de paroles / instrumental / simples / erreur avec « Réessayer » ; 12 tests Swift
  (ligne en cours, cache). Simulateur : « Harder, Better, Faster, Stronger », 115 lignes LRCLIB en
  196 ms, chaque ligne mise en évidence 0 à 90 ms après son horodatage ; après un déplacement, la
  bonne ligne aussitôt ; « Aerodynamic » : « Titre instrumental ». Problème : Swift 6 refusait
  d'envoyer `SearchResultItem` à Kotlin hors du fil principal (`@unchecked Sendable`, comme
  `RadioContinuation`). Défilement au doigt et toucher d'une ligne non vérifiables avec `simctl`.
  Capture : `docs/captures/etape-9.png`.
- **Correctifs de lecture** (29 nov. 2026), retours de l'iPhone. Barre : mesuré d'abord, le modèle
  passait déjà au simulateur (10/10, et 6/6 avec 0,8 s de latence simulée) ; causes dans le
  `Slider` système (inertie, fin de glissement pas garantie) et des courses non gardées (glissement
  appliqué au titre suivant, rappels d'une piste remplacée). `SeekTracker` + `ScrubBar` : 15/15
  contrôles `-stressScript`. Bugs reproduits par `-bugScript` puis corrigés (un commit chacun) :
  « Vider » arrêtait la radio ; rien après le dernier titre ; paroles pas ramenées au début par
  « Précédent » ; titre touché resté en pause (AVPlayer signale « en pause » au remplacement de la
  piste). Aussi : titre ajouté après la fin de la file joué ; toucher le titre en cours fini le relance.
- **Étape 10, correctif du PoToken** (30 nov. 2026), après le test iPhone (403 aussi : PoToken
  857 ms, déchiffrement 10 s au 1er titre). Chemin `WEBPAGE_ATTESTATION` d'innertubex ajouté
  (`PoTokenChallenge.WATCH_PAGE`) : toujours 403, de même avec le jeton du visiteur. Puis identité
  WebKit : mobile → `/watch` redirigé vers m.youtube.com ; **Safari de bureau** (page et requêtes
  BotGuard) → **jeton accepté**, avec les deux défis ; la cause était le User-Agent Chrome d'une
  WebView WebKit. Simulateur, `-forceWebClient` : `-chainTracks 3` jusqu'aux « Fin de lecture »
  (enchaînements 35, 66, 32 ms), un titre lu en entier en temps réel, 7 fichiers téléchargés en
  entier avec curl (tout en 206). Premier jeton : Create 0,6 s, page de lecture 1,7-1,9 s → Create
  par défaut. Titre refusé à tous (« Midnight City ») : le client web échoue en 0,7-3 s. Client web
  remis dans la chaîne automatique (`WEB_CLIENT_IN_CHAIN = true`). 9 tests `PoTokenTest` (2 nouveaux).
- **Étape 10, bloquée** (30 nov. 2026) : décisions inscrites plus haut. `shared` : client web
  WEB_REMIX par l'extracteur d'innertubex, après IOS ; PoToken par la page BotGuard de l'app ; 9
  tests communs de plus (`PoTokenTest`, `WebClientTest`, réponse WEB_REMIX enregistrée et
  nettoyée), verts sur la JVM et le simulateur. App : `BotGuardPage` (WKWebView cachée),
  `StreamLog`, réglage Debug. Simulateur, 8 titres : enchaînement complet (page 0,7-1,1 s, défi
  55-77 ms, BotGuard 30-80 ms, jeton d'intégrité valable 720 min, jeton de vidéo 1-15 ms ;
  déchiffrement 9,2 s le 1er titre en Debug, 1 s le 2e, < 10 ms ensuite ; JVM : 2,4 s puis 0,33 s),
  mais **1 048 576 octets puis 403** sur chaque adresse, avec jeton de vidéo, de session ou sans
  jeton, UA Chrome ou WebKit, après 1 min 30, ou BotGuard lancé avec la signature récente.
  Mémoire : +17 à +37 Mo dans l'app au premier déchiffrement, ~19 Mo pour le processus WebKit.
  Client web retiré de la chaîne automatique (`WEB_CLIENT_IN_CHAIN = false`) ; sans réglage, rien
  ne change (`-bugScript` 4/4, `-stressScript` 3/3, `-skipScript` : sauts préparés 329-340 ms contre
  333-359 ms pour la version d'avant l'étape 10 le même jour, 63 tests Swift). Détails et
  pistes : `docs/reference-youtube/potoken.md`.
- **Démarrage et petits bugs** (29 nov. 2026), retour de l'iPhone : premier titre et « Précédent »
  lents. Causes : la radio partait avant l'adresse du son (depuis dcb2c9dcb) et les 3 suivants se
  préparaient au signal « lecture » d'AVPlayer, qui précède la piste prête (`playImmediately`) ;
  « Précédent » n'était jamais préparé. Simulateur, premier titre : 0,7-3,1 s (8,6 s une fois avant
  les 7 commits) → 0,7-1,5 s (le simulateur télécharge tout le fichier) ; « Précédent » : 0,3-1,3 s →
  0,18-0,19 s. `StartupGate`, titre précédent gardé prêt, test `PlayerStartupTests`. Puis un commit
  par bug : pochette par videoId, échec → suivant (3 au plus), « Vider » garde l'historique, radio
  sans doublon de la file. 63 tests Swift ; `-bugScript` 4/4 et `-stressScript` 3/3 (avec
  `-seekDelay 0.8`, qui ne ralentit que les déplacements, pas le chargement).
- **Fluidité** (30 nov. 2026), retours de l'iPhone (écran noir, latence de la barre de recherche,
  une requête par lettre, avertissement d'AVAudioSession). Mesuré d'abord (`Fluidity.swift`) :
  au simulateur, premier écran interactif déjà en 420-550 ms, **autant en Debug qu'en Release**
  (le Kotlin n'y prend que 0,2-5 ms) ; session audio 24-73 ms sur le fil principal ; premier focus
  de la recherche 166-512 ms de fil principal bloqué, dont 130-300 ms pour le système de saisie
  d'iOS (un simple `UITextField` coûte autant). Un commit par correctif : écran de lancement avec
  le logo et `SystemMediaControls` au premier titre ; `AudioSession` hors du fil principal ;
  suggestions (attente, annulation, cache, espace final, Kotlin `nonisolated`, 8 tests) ;
  `KeyboardWarmup`. Après (Release) : création du lecteur 34-45 → 4 ms, premier écran interactif
  403-453 ms, premier focus 54-103 ms bloqués, une requête par pause et aucune pour un texte déjà
  vu. 71 tests Swift ; `-bugScript` 4/4, `-stressScript` 3/3, `-skipScript` sauts préparés
  184-194 ms. Tableau complet : `docs/fluidite.md`. Le clavier logiciel et l'avertissement
  d'AVAudioSession ne se voient pas au simulateur : dans les tests iPhone.
- **Régression « Lecture en cours »** (30 nov. 2026), trouvée sur l'iPhone : plus d'écran verrouillé
  ni de Dynamic Island depuis la ronde fluidité. Cause : 38d841981 activait la session audio sur une
  file à part **sans l'attendre** (AVPlayer partait avant, aussitôt pour une piste préparée), avec
  un « déjà active » gardé de notre côté. Les commandes du système (844469cbb) étaient déjà créées
  au chargement, avant la lecture, mais c'est maintenant explicite. Correctif sans perdre le gain :
  activation toujours hors du fil principal, mais attendue (`SessionFirstStarter`), redemandée à
  chaque lecture (0,1-0,4 ms) ; `playbackState` mis à jour. Simulateur : ordre OK 20/20 (recherche,
  reprise après pause et après interruption simulée, `-bugScript` 4/4, `-stressScript` 3/3), sauts
  préparés 183-202 ms (inchangés), 76 tests Swift. Reste à confirmer sur l'iPhone (tests en attente).
