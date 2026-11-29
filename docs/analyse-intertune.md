# Analyse d'InterTune pour le portage iOS (CrossTune)

*Rédigé le 29 novembre 2026, à partir du clone de référence `~/Developer/InterTune` (commit `720d7f2c6`, sous-module `innertubex` au commit `b5f8b6f`, tag `v0.10.0`). Rien n'a été compilé ni exécuté : tout vient de la lecture du code.*

**Comment lire ce rapport.** Les chemins cités sont relatifs à la racine d'InterTune. Deux marques reviennent partout :

- ✅ **Vérifié** : je l'ai lu dans le code ou dans un fichier de build.
- 🔶 **Supposé** : ça vient de ma connaissance générale (iOS, Kotlin, bibliothèques) ou d'une déduction, et ça reste à confirmer en pratique.

---

## En bref

1. ✅ **La meilleure nouvelle** : le sous-module `innertubex` (bibliothèque du projet Metrolist) est **déjà en Kotlin Multiplatform, avec des cibles iOS** (`iosArm64`, `iosSimulatorArm64`). Il contient le client YouTube de bas niveau, le déchiffrement des URL (le « cipher ») avec un moteur JavaScript QuickJS qui tourne aussi sur iOS, et le protocole SABR. Voir `innertubex/build.gradle.kts` et `innertubex/README.md`.
2. ✅ **Pour le MVP, pas besoin d'exécuter du JavaScript.** InterTune demande d'abord le flux au client YouTube **VISIONOS**, qui reçoit une URL directement lisible, sans signature à déchiffrer ni jeton PoToken (`app/src/main/java/com/dd3boh/outertune/utils/YTPlayerUtils.kt`, lignes 145 à 160). Sur iOS, `AVPlayer` peut lire cette URL directement.
3. ✅ **NewPipe Extractor ne sert qu'à une chose** : déchiffrer les URL des clients « web ». Il ne fonctionne que sur la JVM, parce qu'il exécute le JS avec **Rhino**, un moteur JavaScript écrit en Java. Il est isolé dans un seul fichier, `innertube/src/main/java/com/zionhuang/innertube/NewPipe.kt`. On peut donc s'en passer sur iOS.
4. ✅ **L'app Android (`app/`) n'est pas portable telle quelle** : 744 fichiers Kotlin, environ 181 000 lignes, fortement liés à Android (Media3/ExoPlayer, Room, Hilt, WebView, services). On la réécrit pour iOS, sans la convertir.
5. **Recommandation** : interface en **SwiftUI**, et un « cœur » partagé en **Kotlin Multiplatform** fait d'`innertubex` et des petits modules (`lrclib`, les parseurs d'`innertube`). Les raisons sont détaillées en section 5.

---

## 1. Architecture : les modules Gradle

✅ D'après `settings.gradle.kts`, le projet Gradle s'appelle encore `OuterTune` et inclut 10 modules. `innertubex` n'y figure pas : c'est un **sous-module git** (`.gitmodules`), dont le module `sabr` lit directement certains fichiers source.

| Module | Rôle | Type (fichier de build) | Dépend de |
|---|---|---|---|
| `app` | L'application Android complète : UI, lecteur, base de données, téléchargements, Cast, Android Auto, widgets, reconnaissance de musique, moteur de recommandations | Android app (`app/build.gradle.kts`) | tous les modules ci-dessous sauf `innertubex` en direct |
| `innertube` | Client de l'API privée de YouTube Music (« InnerTube ») : recherche, albums, artistes, playlists, `player`, `next`, paroles YouTube, et analyse des réponses JSON en « pages » | Kotlin/JVM (`kotlin("jvm")`) | Ktor + moteur OkHttp, kotlinx.serialization, Brotli, **NewPipe Extractor** |
| `sabr` | `SabrFile` : transforme un flux SABR (segments) en un « fichier » lisible octet par octet pour ExoPlayer | Kotlin/JVM | compile **une partie des sources d'`innertubex`** (`sabr/build.gradle.kts`, liste `taken`), Ktor core |
| `kugou` | Paroles depuis KuGou | Kotlin/JVM | Ktor (moteur par défaut), serialization |
| `lrclib` | Paroles synchronisées depuis LRCLIB | Kotlin/JVM | Ktor, serialization |
| `lastfm` | Scrobbling Last.fm | Kotlin/JVM | Ktor + OkHttp, serialization |
| `fingerprint` | Calcule une empreinte audio au format Shazam (FFT, signature) pour la reconnaissance de musique | Kotlin/JVM, aucune dépendance | — |
| `material-color-utilities` | Couleurs Material You calculées depuis une pochette | **Java** (`java-library`) | — |
| `ffMetadataEx` | Lecture des métadonnées des fichiers locaux via FFmpeg (C, NDK) | Bibliothèque Android + C++ | Media3 |
| `taglib` | Lecture et écriture des tags audio (TagLib en C++, via JNI) | Bibliothèque Android + C++ | — |
| `innertubex` *(sous-module)* | Client InnerTube « étendu » : extraction des flux, cipher (EJS/QuickJS), PoToken, SABR/UMP | **Kotlin Multiplatform** : android, jvm(desktop), **iosArm64, iosSimulatorArm64** | Ktor core, kotlinx.serialization, coroutines, `quickjs-kt` 1.0.15 |

✅ Les dépendances de `app` sont listées dans `app/build.gradle.kts` : `project(":fingerprint")`, `":innertube"`, `":sabr"`, `":kugou"`, `":lrclib"`, `":lastfm"`, `":material-color-utilities"`, `":taglib"`, et `":ffMetadataEx"` pour la variante `full` seulement.

### Schéma des liens

```text
                         ┌───────────────────────── app (Android) ─────────────────────────┐
                         │  UI Compose · MusicService (Media3) · Room · Hilt · WebView      │
                         └──┬──────┬──────┬──────┬──────┬──────┬──────────┬────────┬───────┘
                            │      │      │      │      │      │          │        │
                     innertube   sabr   kugou  lrclib lastfm fingerprint  taglib  ffMetadataEx
                      (JVM)     (JVM)   (JVM)  (JVM)  (JVM)    (JVM)     (Android (Android
                        │         │                                        +C++)    +C++)
              NewPipe Extractor   │ compile des fichiers source de…        material-color-utilities
              (JVM, Rhino JS)     ▼                                         (Java)
                            innertubex  ◄── sous-module git, Kotlin Multiplatform (Android/JVM/iOS)
                                 │
                             quickjs-kt (moteur JS natif, iOS compris)
```

✅ Point important : l'app utilise **deux** clients YouTube côte à côte. `innertube` (le vieux, JVM, d'InnerTune/OuterTune) sert à tout, et `innertubex` ne sert, **pour l'instant**, qu'au SABR. Le commit `23559d88f` le dit ainsi : « InnerTubeX's SABR transport is built from source in a module of its own, not used by the app yet ». Les seuls fichiers de l'app qui importent `com.metrolist` sont `playback/sabr/SabrOver.kt` et `playback/sabr/SabrFailures.kt`.

---

## 2. Chaque module : Kotlin pur, JVM ou Android ?

**Rappel du « pourquoi ».** Kotlin Multiplatform (KMP) compile le même code Kotlin pour plusieurs plateformes. Sur iOS, le code devient du **binaire natif** (Kotlin/Native), sans machine virtuelle Java. Donc tout ce qui vient de `java.*`, `javax.*`, `android.*` ou d'une bibliothèque Java (OkHttp, Rhino, NewPipe) **n'existe pas sur iOS**. Il faut le remplacer par un équivalent multiplateforme (`kotlinx.*`, Ktor, `okio`), ou par une petite fonction écrite deux fois : c'est le mécanisme `expect`/`actual`.

✅ J'ai compté les imports problématiques dans chaque module (`src/main`) :

| Module | Taille | Ce qui bloque KMP (✅ vérifié) | Remplacement | Effort |
|---|---|---|---|---|
| `lrclib` | 2 fichiers, 164 lignes | Rien : seulement Ktor et serialization, moteur Ktor par défaut | Ajouter le moteur Ktor **Darwin** pour iOS 🔶 | **Faible** |
| `kugou` | 5 fichiers, 265 lignes | Un seul `java.lang.Integer` | Fonction Kotlin standard | **Faible** |
| `lastfm` | 2 fichiers, 280 lignes | `java.security.MessageDigest` (MD5 de la signature d'API), `HttpClient(OkHttp)` (`lastfm/src/main/java/com/dd3boh/lastfm/LastFm.kt:201`) | MD5 en `expect/actual` ou bibliothèque KMP (🔶 p. ex. `korlibs-crypto`), moteur Darwin | **Faible** |
| `fingerprint` | 3 fichiers, 620 lignes | `java.nio.ByteBuffer`/`ByteOrder`, `java.util.Base64`, `java.util.zip` (CRC32) | `kotlin.io.encoding.Base64` (stdlib), écriture manuelle des octets, CRC32 réécrit (une vingtaine de lignes) | **Faible à moyen** (pas utile au MVP) |
| `innertube` | 89 fichiers, 5 990 lignes | **NewPipe Extractor** (7 imports, tous dans `NewPipe.kt`), **OkHttp** (cache, DNS, proxy dans `InnerTube.kt`), `java.net.Proxy`/`InetAddress`, `java.io.File`, `MessageDigest` (SHA-1 du SAPISID pour la connexion) | Retirer `NewPipe.kt` du code commun (le cipher vient d'`innertubex`) ; moteur Ktor choisi par plateforme ; SHA-1 en `expect/actual` (`innertubex` en a déjà un : `utils/Sha1.native.kt`) | **Moyen** : les modèles et les 20 parseurs de `pages/` (`SearchPage.kt`, `AlbumPage.kt`, `NextPage.kt`…) sont du Kotlin pur et passent tels quels ; c'est `InnerTube.kt` (626 lignes) et `YouTube.kt` (1 108 lignes) qu'il faut adapter |
| `sabr` | 1 fichier, 691 lignes | `java.util.concurrent.*` (verrous, `ConcurrentSkipListMap`), `java.io.*`, `java.net.*`, `javax.net.ssl` | Coroutines/`Mutex`, `okio`… Mais surtout, il est fait pour l'interface `DataSource` d'ExoPlayer, qui n'existe pas sur iOS | **Élevé**, et **inutile au MVP** (voir section 3) |
| `innertubex` | 82 fichiers communs | **Déjà KMP avec iOS** (`innertubex/build.gradle.kts` : `iosArm64()`, `iosSimulatorArm64()`, `nativeMain`, test natif `src/nativeTest/.../NativeRuntimeTest.kt`) | — | **Nul à faible** : il faut seulement le compiler pour iOS (🔶 jamais fait ici) |
| `material-color-utilities` | Java | Écrit en Java | iOS : dominante de couleur via Core Image, ou portage | **Moyen**, cosmétique, hors MVP |
| `taglib`, `ffMetadataEx` | C++ + JNI Android | JNI, NDK, Media3 | iOS : `AVAsset` lit les métadonnées ; TagLib compile pour iOS 🔶 | **Élevé**, uniquement pour les fichiers locaux, hors MVP |
| `app` | 744 fichiers | Media3, Room, Hilt, DataStore, WorkManager, Glance, Cast, Car App, WebView, `Context` partout | Réécriture iOS | **Élevé** (voir section 5) |

**Les bibliothèques citées dans la question :**

- **OkHttp** ✅ (Java/JVM). Il est utilisé comme *moteur* de Ktor (`ktor-client-okhttp`) et directement dans `NewPipe.kt` et `YTPlayerUtils.kt`. Ktor est multiplateforme : on garde le code Ktor et on change seulement le moteur (OkHttp sur Android, Darwin sur iOS, qui s'appuie sur `URLSession`). 🔶
- **NewPipe Extractor** ✅ v0.26.3 (`gradle/libs.versions.toml`). Son POM (dans le cache Gradle local) déclare `rhino`, `rhino-engine`, `jsoup`, `nanojson` et `protobuf-javalite` : tout est Java, donc **impossible sur iOS**. À remplacer par le cipher d'`innertubex`.
- **Room** ✅ 2.8.3 (base de données, `app/src/main/java/com/dd3boh/outertune/db/`). 🔶 Room existe en version KMP depuis 2.7, mais la base d'InterTune (37 entités, de nombreux fichiers SQL à la main) est très liée à l'app. Pour iOS, on démarrera plus simplement (SwiftData ou SQLite/GRDB) et on n'en a pas besoin au MVP.
- **Media3/ExoPlayer** ✅ 1.8.0. Uniquement Android. Sur iOS, on utilise `AVPlayer`/`AVQueuePlayer` (AVFoundation) et MediaPlayer pour l'écran verrouillé.
- **Hilt** ✅ (injection de dépendances). Uniquement Android : on n'en a pas besoin en SwiftUI.

---

## 3. Le décodage des flux : comment InterTune obtient une URL lisible

### 3.1 Le problème, en simple

Pour lire une chanson, on appelle l'endpoint `player` de YouTube avec un **videoId**. La réponse contient une liste de *formats* (itag 140 = AAC/MP4, 251 = Opus/WebM, etc.). Chaque format a soit :

- une **`url`** directement lisible : c'est le cas des clients « applis » comme VISIONOS, IOS ou ANDROID_VR ;
- soit un **`signatureCipher`** : une URL accompagnée d'une signature brouillée (`s`), qu'il faut passer dans une fonction cachée du **script du lecteur YouTube** (`base.js`, environ 2,6 Mo) avant de l'ajouter à l'URL. C'est le cas des clients « web ».

Il y a aussi le paramètre **`n`** : s'il n'est pas transformé par une autre fonction du même script, YouTube ralentit ou refuse le flux. Et depuis août 2026, certains clients exigent en plus un **PoToken** (proof-of-origin), un jeton produit par BotGuard, le script anti-robot de Google, qui tourne dans un navigateur.

✅ Tout ceci est expliqué en commentaire dans `app/src/main/java/com/dd3boh/outertune/utils/cipher/StreamCipher.kt` (en-tête de l'objet `StreamCipher`) et dans `YTPlayerUtils.kt`, lignes 145 à 160.

### 3.2 La « chaîne de clients » d'InterTune ✅

Dans `app/src/main/java/com/dd3boh/outertune/utils/YTPlayerUtils.kt` :

1. `MAIN_CLIENT = ANDROID_VR_NO_AUTH` (ligne 140) sert surtout à obtenir des métadonnées et un `visitorData`.
2. `STREAM_FALLBACK_CLIENTS` commence par **`VISIONOS`** (lignes 145 à 156). Le commentaire explique que YouTube exige un PoToken d'ANDROID_VR et IOS depuis août 2026 (sans lui, environ 1 Mo est servi puis tout finit en erreur 403), alors que **VISIONOS en est exempté** et lit un morceau jusqu'au bout. Les clients WEB_REMIX, ANDROID et TVHTML5 y sont commentés (« Could not parse deobfuscation function »).
3. `streamClients()` (ligne 823) construit l'ordre : VISIONOS, ses autres « identités » (`VISIONOS_1_04`, `VISIONOS_SAFARI` dans `innertube/.../models/YouTubeClient.kt`, lignes 68 à 100), éventuellement le **client web** (`WEB_FALLBACK_CLIENT`, ligne 559, seulement si le solveur JS est présent), puis IOS, puis le compte connecté (`AUTH_CLIENT = ANDROID`, ligne 463).
4. Chaque URL est **vérifiée** (requête HEAD, `StreamCheck`) avant d'être donnée au lecteur.
5. En dernier recours, la **« marche » SABR** : si tout a échoué, la chanson est diffusée en SABR à partir de la réponse VISIONOS (lignes 1168 à 1175, `sabrRung`, ligne 1208).
6. L'URL retenue est gardée environ 6 heures (`playback/StreamAddresses.kt`).

Le point d'entrée est `YTPlayerUtils.playerResponseForPlayback(...)` (ligne 1114), appelé par le lecteur dans `playback/MusicService.kt` (ligne 629), à l'intérieur d'un `ResolvingDataSource` d'ExoPlayer (ligne 2958 et suivantes). Autrement dit, l'URL est résolue au moment où le lecteur demande les octets.

### 3.3 Où intervient NewPipe Extractor ✅

Uniquement dans `innertube/src/main/java/com/zionhuang/innertube/NewPipe.kt` (`object NewPipeUtils`) :

- `getStreamUrl(format, videoId)` : si le format n'a pas d'`url`, il lit le `signatureCipher`, appelle `YoutubeJavaScriptPlayerManager.deobfuscateSignature(...)`, puis `getUrlWithThrottlingParameterDeobfuscated(...)` pour le `n` ;
- `getSignatureTimestamp(videoId)` : un nombre tiré du script, à renvoyer dans la requête `player` pour les clients web ;
- `warm(...)` et `clearAfterFailure(...)` : préchargement et vidage des caches du script.

NewPipe télécharge lui-même le script du lecteur, via un `Downloader` basé sur OkHttp défini dans le même fichier. 🔶 D'après ce que je sais de NewPipe, il en extrait les fonctions de signature et de `n` avec des expressions régulières, puis les exécute dans **Rhino**. Le fichier et le POM confirment l'usage de NewPipe et la présence de Rhino, mais pas le détail interne.

### 3.4 Ce que l'app fait en plus, sans NewPipe ✅

- **Solveur EJS de yt-dlp dans une WebView** : `app/src/main/java/com/dd3boh/outertune/utils/cipher/WebViewChallengeSolver.kt`. Il charge `app/src/main/assets/solver/yt.solver.lib.js` puis `yt.solver.core.js` (lignes 146 et 147), et appelle la fonction globale `jsc(input)` sur le script du lecteur. La page n'a pas accès au réseau. Licence des scripts : Unlicense, avec un parseur ISC et un « printer » MIT (`app/src/main/assets/solver/LICENSE`, en-tête du fichier Kotlin).
- **PoToken** : `utils/potoken/PoTokenWebView.kt` charge `assets/po_token.html` dans une WebView placée à l'adresse de youtube.com pour exécuter BotGuard. `PoTokenGenerator.kt` prévoit un délai maximum de 20 s.

### 3.5 Ce que fournit `innertubex` (et qui marche déjà sur iOS) ✅

Dans `innertubex/src/commonMain/kotlin/com/metrolist/innertubex/` :

- `cipher/QuickJsEngine.kt` : enveloppe de **QuickJS** (bibliothèque `io.github.dokar3:quickjs-kt`). Elle impose des limites : 30 s par évaluation et 192 Mio de mémoire, car le script du lecteur en a besoin.
- `cipher/EjsChallengeSolver.kt` : le **même solveur EJS de yt-dlp**, dont les scripts sont dans `src/commonMain/resources/yt_ejs/*.min.js`. Sur iOS, ils sont **intégrés au binaire en Base64** par la tâche Gradle `generateYtEjsNativeScripts` (`innertubex/build.gradle.kts`).
- `cipher/ZemerCipherSolver.kt` : une autre méthode. Il modifie le script du lecteur pour exposer `_nTransformFunc`, puis l'exécute dans QuickJS.
- `cipher/YouTubeCipherService.kt` : orchestre les méthodes (configuration distante, script analysé, cache).
- `extraction/InnerTubeExtractor.kt` et `extraction/strategy/*` : choix du client et des formats. La méthode `TokenProvider.getPoToken(...)` (`extraction/TokenProvider.kt`) est une **interface** : c'est l'application hôte qui fournit le jeton.
- `nativeMain/.../cipher/QuickJsThread.native.kt` : sur iOS, QuickJS tourne sur un thread dédié avec une pile de 16 Mio, parce que les 512 Kio par défaut débordaient. `CHANGELOG.md`, ligne 13 : « EJS signature and n-challenge solving works on iOS ». Le CHANGELOG, ligne 259, mentionne aussi une sélection stricte de l'audio MP4 pour les lecteurs natifs.

### 3.6 Ce que fait `sabr` ✅

**SABR** est le protocole de streaming des applis officielles de YouTube. Au lieu d'une URL de fichier, le client envoie des requêtes POST et reçoit des segments emballés dans un format binaire, l'UMP, qui contient du protobuf. `innertubex/.../sabr/` contient l'encodeur protobuf (`ProtoWire.kt`, `SabrProtoCodec.kt`), le lecteur UMP (`UmpReader.kt`, `SabrUmpProcessor.kt`) et le flux audio (`SabrAudioStream.kt`) : tout est en Kotlin commun.

Le module `sabr` d'InterTune (`sabr/src/main/kotlin/com/dd3boh/outertune/sabr/SabrFile.kt`) recolle ces segments pour qu'ExoPlayer croie lire un fichier normal, avec des sauts à n'importe quel octet. Voir le long commentaire en tête du fichier : « what a DataSource hands to the player ». L'app l'utilise dans `playback/sabr/SabrSource.kt`, avec des adresses inventées de la forme `sabr://<videoId>?itag=…`.

### 3.7 Comment faire pareil sur iOS

| Besoin | Android (InterTune) | iOS proposé | Pour le MVP ? |
|---|---|---|---|
| URL directe | client VISIONOS → `url` | Même appel `player` VISIONOS via `innertubex`, puis `AVPlayer(url:)` | **Oui**, c'est la voie principale |
| Signature + `n` (clients web) | NewPipe/Rhino, ou EJS dans une WebView | **QuickJS d'`innertubex`** (déjà testé en natif). Alternative : **JavaScriptCore** (`JSContext`, intégré à iOS) pour exécuter les mêmes `yt.solver.*.js` | Non, ça vient en secours, à l'étape 9 |
| PoToken (BotGuard) | `PoTokenWebView` + `po_token.html` | **`WKWebView`** avec le même `po_token.html`, exposé à Kotlin via l'interface `TokenProvider` | Non |
| SABR | `SabrFile` + `DataSource` ExoPlayer | `AVAssetResourceLoaderDelegate` avec un schéma inventé (`sabr://`) qui fournit les octets à `AVPlayer` 🔶 | Non (effort élevé) |

**Pourquoi JavaScriptCore n'est pas obligatoire.** 🔶 JavaScriptCore est gratuit (inclus dans iOS) et rapide, mais il faudrait réécrire en Swift la logique qui l'appelle. `innertubex` a déjà fait ce travail avec QuickJS, et il est testé (`NativeRuntimeTest.kt`). Le coût est d'environ 1 Mo de binaire en plus. On garde JavaScriptCore en plan B, par exemple si QuickJS consomme trop de mémoire sur un iPhone ancien (limite fixée à 192 Mio dans `QuickJsEngine.kt`).

**Format audio.** 🔶 `AVPlayer` ne lit pas le conteneur **WebM**, donc pas l'Opus itag 251 ni 249. Il faut choisir l'**itag 140 (AAC dans du MP4)**, ce qui correspond à la « strict MP4 audio selection for native players » d'`innertubex`. ✅ Côté réseau, InterTune ajoute `Range: bytes=0-` pour éviter un démarrage lent (`utils/StreamRange.kt`). 🔶 `AVPlayer` envoie déjà des requêtes avec `Range`, donc ce problème ne devrait pas se poser.

---

## 4. Le parcours du MVP

| Fonction | Fichiers clés côté Android (✅ vérifiés) | Équivalent iOS probable (🔶) |
|---|---|---|
| **Recherche** | UI : `app/.../ui/screens/search/OnlineSearchScreen.kt`, `OnlineSearchResult.kt`, `SearchFilters.kt`. Logique : `app/.../viewmodels/OnlineSearchViewModel.kt` (appelle `YouTube.searchSummary`, `YouTube.search`, `YouTube.searchContinuation`) et `OnlineSearchSuggestionViewModel.kt` (`YouTube.searchSuggestions`). API : `innertube/.../YouTube.kt` (lignes 132, 146, 222, 248), `InnerTube.kt`, parseurs `innertube/.../pages/SearchPage.kt`, `SearchSummaryPage.kt`, `SearchSuggestionPage.kt` | Vue SwiftUI avec `.searchable` et une `List`, plus un `@Observable` qui appelle une fonction Kotlin partagée `search(query)`. Requête via `innertubex.InnerTube.search(...)` et analyse avec les parseurs `pages/` portés en KMP |
| **Lecture** | `app/.../playback/MusicService.kt` (classe à la ligne 346, `ExoPlayer.Builder` à la ligne 1103, `ResolvingDataSource` à la ligne 2958) ; `utils/YTPlayerUtils.kt` (`playerResponseForPlayback`, ligne 1114) ; `playback/StreamAddresses.kt` ; `playback/PlayerConnection.kt` (lien UI ↔ service) ; UI `ui/player/Player.kt`, `MiniPlayer.kt` | `AVPlayer` dans une classe Swift `PlayerController`. Fonction partagée `streamUrl(videoId)` → client VISIONOS → itag 140. Mini-lecteur et lecteur plein écran en SwiftUI |
| **File d'attente** | Interface `playback/queues/Queue.kt` (`getInitialStatus`, `hasNextPage`, `nextPage`), `ListQueue.kt`, `YouTubeQueue.kt` (radio via `YouTube.next`, `innertube/.../YouTube.kt:929`, parseur `pages/NextPage.kt`), `playback/AddToQueue.kt` ; UI `ui/player/Queue.kt`, `QueueRows.kt` ; sauvegarde `db/daos/QueueDao.kt` | File gérée par un modèle Swift (tableau + index) qui alimente `AVPlayer`. On résout l'URL du morceau suivant un peu avant la fin, car les URL expirent. Radio « à la suite » : `next` partagé. Pas de sauvegarde au MVP |
| **Lecture en arrière-plan** | `MusicService` est un `MediaLibraryService` (Media3) déclaré dans `app/src/main/AndroidManifest.xml` (lignes 300 à 303, `foregroundServiceType="mediaPlayback"`) ; `MediaLibrarySessionCallback.kt` ; `MediaControlButtons.kt` | Pas de « service » sur iOS. On ajoute `UIBackgroundModes = audio` dans Info.plist, la catégorie `.playback` pour `AVAudioSession`, `MPNowPlayingInfoCenter` (titre et pochette sur l'écran verrouillé) et `MPRemoteCommandCenter` (lecture/pause/suivant). Il faut aussi gérer les interruptions (appel) et les changements de sortie (écouteurs débranchés) |
| **Paroles** | `app/.../lyrics/LyricsHelper.kt` (choix des sources), `LrcLibLyricsProvider.kt` → module `lrclib` (`lrclib/.../LrcLib.kt`), `KuGouLyricsProvider.kt` → `kugou`, `YouTubeLyricsProvider.kt` → `YouTube.next` + `YouTube.lyrics` ; analyse LRC : `app/src/main/java/org/akanework/gramophone/logic/utils/LrcUtils.kt`, `SemanticLyrics.kt` (code tiers de Gramophone, voir `docs/Modules.md`) ; UI `ui/component/Lyrics.kt` | `lrclib` en KMP, avec une analyse LRC simple (temps → ligne), partagée ou en Swift. UI : `ScrollViewReader`, avec la ligne courante pilotée par `addPeriodicTimeObserver` d'`AVPlayer` |

---

## 5. SwiftUI ou Compose Multiplatform pour l'UI ?

### Ce que dit le code ✅

L'UI d'InterTune, c'est 234 fichiers et environ 76 000 lignes dans `app/.../ui/`. J'ai compté combien de fichiers utilisent des éléments propres à Android :

| Élément propre à Android | Fichiers concernés (sur 234) |
|---|---|
| Ressources `R.string` (textes traduits, 52 langues `values-*`) | 152 |
| `LocalContext` (le `Context` Android) | 91 |
| Navigation `androidx.navigation` | 88 |
| Imports `android.*` | 80 |
| Entités de la base Room (`outertune.db.`) | 45 |
| Hilt | 42 |
| Media3 | 24 |
| `com.kyant.backdrop` (effet verre) | 9 |

### Comparaison appliquée à CrossTune

| Critère | SwiftUI | Compose Multiplatform (CMP) |
|---|---|---|
| **Réutilisation de l'UI d'InterTune** | Aucune : tout est réécrit en Swift | Faible en pratique. Même avec CMP, environ 2 fichiers sur 3 touchent à `R.string`, au `Context`, à la navigation, à Room ou à Hilt. Il faudrait les réécrire en grande partie. On garde la *façon de penser* (Compose), mais peu de code |
| **Intégration lecteur et système** | Directe : `AVPlayer`, `MPNowPlayingInfoCenter`, AirPlay, partage, tout se fait en Swift | Il faudra quand même du Swift ou de l'interop Objective-C pour l'audio, l'écran verrouillé et la WebView du PoToken. Les deux langages restent donc nécessaires |
| **Aspect « natif »** | Les composants iOS natifs (listes, recherche, feuilles, Liquid Glass d'iOS 26) | Material 3 par défaut, qui fait « Android » sur iPhone sauf gros travail. 🔶 CMP iOS est stable depuis 2025, mais avec moins de ressources pour débuter |
| **Difficulté pour un débutant** | Un langage pour l'UI (Swift), énormément de tutoriels, aperçus Xcode | Un seul langage (Kotlin), mais une chaîne plus complexe (Gradle + Xcode + Kotlin/Native), des erreurs plus difficiles à comprendre, et de la documentation surtout pensée pour Android |
| **Fusion future avec InterTune** | 🔶 Si InterTune passe à KMP, il le fera très probablement pour son **cœur** (innertube, innertubex, paroles), pas pour son UI. CrossTune peut alors partager ce cœur. Ce qui compte, c'est que le code partagé suive celui d'InterTune | Partager l'UI supposerait qu'InterTune réécrive la sienne sans `R.string`, Hilt ni `Context`. Ce chantier serait le leur, pas le tien, et rien ne garantit qu'il arrive |

### Recommandation : SwiftUI pour l'UI, Kotlin Multiplatform pour le cœur

1. **Le code vraiment réutilisable n'est pas dans l'UI.** Il est dans `innertubex` (déjà iOS), les parseurs `innertube/pages/` (Kotlin pur) et `lrclib`/`kugou`/`lastfm` (presque purs). C'est là que KMP rapporte le plus, et c'est aussi ce qui casse quand YouTube change quelque chose. Le partager permet de **profiter des correctifs** d'InterTune et de Metrolist.
2. **CMP ne ferait pas gagner beaucoup de code d'UI**, comme le montrent les comptages ci-dessus. Et il n'évite pas Swift pour le lecteur.
3. **Pour apprendre**, SwiftUI donne des résultats visibles vite, avec des outils (aperçus, Instruments) et une documentation pensés pour l'iPhone.
4. **Pour la fusion**, la frontière « cœur KMP / UI native » est celle qu'InterTune adopterait le plus probablement. Garder les mêmes modules et paquets (`com.zionhuang.innertube`, `com.metrolist.innertubex`) facilitera les fusions git.

🔶 **Interop Kotlin → Swift.** Un module KMP est livré à Xcode sous forme de **framework** (`.xcframework`). Les fonctions `suspend` de Kotlin y apparaissent comme des fonctions avec *completion handler*, que Swift sait appeler avec `await`. L'outil **SKIE** (Touchlab) rend ça plus agréable (vraies `async`, `Flow` → `AsyncSequence`). C'est une option à décider à l'étape 3.

**Plan B (100 % Swift).** Réécrire en Swift l'appel `player` VISIONOS et l'analyse de la recherche est faisable en quelques jours pour un MVP. Mais CrossTune se couperait alors de tous les correctifs du cipher, du SABR et du PoToken d'`innertubex`. Je ne le recommande qu'en prototype jetable, si KMP bloque trop longtemps.

---

## 6. Garder ou supprimer dans CrossTune

✅ État actuel de CrossTune (commit `4217ddbd2`) : nouveau README, `applicationId` passé à `dev.accomplished.crosstune`, `app_name` passé à « CrossTune », `services.properties` supprimé. Les sous-modules `innertubex` (v0.10.0), `taglib` et `ffMetadataEx` sont initialisés.

### À garder

| Élément | Pourquoi |
|---|---|
| `LICENSE` (GPL-3.0) | Obligatoire : `docs/FORKS.md`, règle 5 |
| Les en-têtes de copyright et `SPDX-License-Identifier` de chaque fichier porté | Obligatoire (règle 5), et exigé par la GPL |
| `innertubex/` (sous-module) | Le cœur du portage ; licence GPL-3.0 (`innertubex/LICENSE`) |
| `innertube/`, `lrclib/`, `kugou/`, `lastfm/` | À convertir en KMP |
| `fingerprint/` | Facultatif, pour une reconnaissance de musique plus tard |
| `docs/FORKS.md` | Les règles imposées par InterTune ; utile comme rappel des obligations |
| `docs/Modules.md`, `docs/licenses/` | Liste du code tiers et licences (ICU, Gramophone…) à reprendre si ce code est porté |
| `app/src/main/assets/solver/LICENSE` et `po_token.html` | Si on réutilise les scripts du solveur ou la page BotGuard dans l'app iOS, leur licence doit suivre |
| `README.md` (déjà réécrit) | Il cite déjà InterTune, OuterTune et InnerTune (règle 5) et renvoie aux Issues de CrossTune (règle 4) |

### À supprimer (en une étape dédiée, voir section 8)

| Élément | Pourquoi |
|---|---|
| `app/` (toute l'app Android) | Non portable. Le clone InterTune reste la référence de lecture. Le garder obligerait à avoir le SDK Android pour la moindre synchronisation Gradle, et ses services (`UpdateChecker.kt`, `Announcements.kt`, `ReportRelay.kt`, `Donors.kt`…) appartiennent à InterTune (règle 3) |
| `taglib/`, `ffMetadataEx/` (sous-modules Android + C++) | Uniquement pour les fichiers locaux Android ; retirer aussi leurs entrées de `.gitmodules` |
| `material-color-utilities/` | Java, cosmétique ; à réintroduire plus tard si besoin |
| `sabr/` | Lié à ExoPlayer ; la partie utile est déjà dans `innertubex` |
| `fastlane/`, `wiki/`, `assets/` (captures d'InterTune), `lint.xml`, `config/` (si propre à Android) | Fiches Play Store et F-Droid, wiki et images d'InterTune |
| `docs/release-notes-*`, `docs/announcement*`, `docs/polls`, `docs/fdroid*`, `docs/weblate.md`, `docs/CHANGES.md`, `docs/FEATURES.md`, `docs/403.md`, `docs/research`, `docs/hrtf` | Historique et services d'InterTune. 🔶 `docs/research` et `docs/403.md` peuvent contenir des notes utiles sur YouTube : à relire avant de supprimer |
| `build/` | Résultats de compilation (🔶 probablement ignorés par git, à vérifier) |

### À ajouter

- Un fichier `CREDITS.md` (ou une section du README) qui liste : InterTune, OuterTune, InnerTune, **InnerTubeX/Metrolist** (GPL-3.0), **yt-dlp/ejs** (Unlicense, ISC, MIT), **QuickJS / quickjs-kt** (🔶 MIT/Apache), Ktor, et Gramophone si le parseur LRC est porté.
- Un **bundle identifier** iOS propre, par exemple `dev.accomplished.crosstune`. C'est l'équivalent iOS de la règle 2.
- Dans l'app iOS : **aucun** des services d'InterTune (règle 3), et un lien vers les sources et la licence dans un écran « À propos » (la GPL demande d'informer l'utilisateur).

---

## 7. Risques et questions ouvertes

### Risques

1. **YouTube change souvent.** L'exemption de VISIONOS (`YTPlayerUtils.kt`, lignes 145 à 156) peut disparaître du jour au lendemain. ✅ Le code d'InterTune est plein de dates d'incidents (20 oct., 8 oct. 2026…). Ça justifie de partager le cœur avec InterTune et Metrolist plutôt que de le réécrire.
2. **En-têtes HTTP des URL VISIONOS.** 🔶 Le serveur pourrait exiger le même User-Agent que celui de la requête `player`. `AVPlayer` ne permet pas officiellement de choisir les en-têtes. La clé `AVURLAssetHTTPHeaderFieldsKey` existe mais n'est pas documentée. Le contournement est de passer par `AVAssetResourceLoaderDelegate`. À tester dès l'étape 6.
3. **Format audio.** 🔶 Il faut un format MP4/AAC (itag 140). Si YouTube ne le proposait plus pour certains titres, il faudrait un décodeur Opus/WebM : effort élevé.
4. **QuickJS sur iPhone.** La limite de 192 Mio (`QuickJsEngine.kt`) et la pile de 16 Mio (`QuickJsThread.native.kt`) peuvent poser problème sur d'anciens appareils. 🔶 C'est seulement pour le secours (clients web).
5. **Chaîne de compilation KMP + Xcode** pour un débutant : erreurs Gradle et Kotlin/Native, temps de compilation, gestion de l'`.xcframework`. 🔶 C'est probablement la principale source de frustration.
6. **`innertubex` jamais compilé pour iOS dans ce dépôt.** Le build le déclare et un test natif existe, mais je ne l'ai pas lancé (consigne : aucun build). 🔶
7. **Sideloading.** 🔶 Avec un identifiant Apple gratuit, une app installée via AltStore ou SideStore expire après 7 jours et se limite à 3 apps. GPL et App Store sont réputés incompatibles, ce qui est cohérent avec le choix du README.
8. **Règles d'Apple sur l'arrière-plan.** 🔶 L'audio en arrière-plan est accepté, mais si la lecture s'arrête (erreur réseau), iOS suspend l'app. Il faut donc préparer le morceau suivant **avant** la fin du précédent.
9. **Conditions d'utilisation de YouTube.** Comme InterTune, CrossTune utilise une API privée. C'est un risque juridique et de blocage, pas technique.
10. **Divergence avec InterTune.** Si CrossTune modifie lourdement `innertube` pendant qu'InterTune le fait évoluer, les fusions seront pénibles. Il vaut mieux des changements petits et isolés (`expect`/`actual`) que des réécritures.

### Questions ouvertes (à trancher)

1. **Version d'iOS minimale ?** iOS 17 donne le framework `Observation` (`@Observable`) ; iOS 26 donne Liquid Glass.
2. **Compte Apple gratuit ou payant** (99 $/an) ? Ça change l'expiration des installations et l'accès à TestFlight.
3. **Connexion au compte YouTube dans le MVP ?** Ça implique cookies, SAPISID et `WKWebView` de connexion. Je propose : pas au MVP.
4. **`innertubex` en sous-module ou en dépendance publiée ?** 🔶 JitPack (`innertubex/jitpack.yml`) ne publie probablement que les artefacts JVM/Android. Le sous-module semble nécessaire pour iOS.
5. **Garder ou non le paquet `com.zionhuang.innertube`** et la structure d'InterTune pour faciliter une fusion future ? Je recommande de les garder.
6. **SKIE ou interop Kotlin brute** ?
7. **Faut-il garder l'app Android dans CrossTune**, par exemple pour tester le cœur KMP ? Je recommande non : le clone InterTune suffit.

---

## 8. Plan d'étapes proposé

Chaque étape se termine par **un commit qui fonctionne** et une **vérification** concrète. Les commandes Gradle s'exécutent dans CrossTune, jamais dans InterTune.

| # | Étape | Commit | Comment vérifier |
|---|---|---|---|
| 0 | **Préparer l'outillage** : Xcode, JDK 21, `xcodebuild -version`, un simulateur iPhone | *(aucun)* | `xcrun simctl list devices` affiche un iPhone ; `java -version` affiche 21 |
| 1 | **Nettoyer le dépôt** (section 6) : supprimer `app/`, `taglib/`, `ffMetadataEx/`, `material-color-utilities/`, `sabr/`, les docs d'InterTune ; alléger `settings.gradle.kts` et `gradle/libs.versions.toml` ; ajouter `CREDITS.md` | `chore: retirer l'app Android et garder les modules à porter` | `./gradlew :lrclib:test :kugou:test :lastfm:test :innertube:compileKotlin` réussit ; `git grep -i intertune.*services` ne trouve plus de service |
| 2 | **Premier module KMP : `lrclib`** (`kotlin("multiplatform")`, cibles `jvm`, `iosArm64`, `iosSimulatorArm64`, moteur Ktor Darwin dans `iosMain`). C'est le plus petit : on apprend KMP sans risque | `build: lrclib en Kotlin Multiplatform` | `./gradlew :lrclib:allTests` (tests JVM et simulateur iOS) |
| 3 | **Module `shared`** (KMP) qui dépend d'`innertubex` et de `lrclib`, avec une petite API (`ping()` qui renvoie un texte), et qui produit `Shared.xcframework` | `build: module shared et framework iOS` | `./gradlew :shared:assembleSharedXCFramework` crée le framework ; `./gradlew :innertubex:iosSimulatorArm64Test` passe (preuve que QuickJS fonctionne) |
| 4 | **App SwiftUI minimale** `ios/CrossTune.xcodeproj` (bundle id `dev.accomplished.crosstune`) qui intègre le framework et affiche le texte de `ping()` | `feat(ios): squelette SwiftUI relié au code Kotlin` | `xcodebuild -scheme CrossTune -destination 'platform=iOS Simulator,name=iPhone 17' build` ; l'écran affiche le texte |
| 5 | **Recherche** : porter les modèles et `pages/` d'`innertube` dans `shared` (ou passer `innertube` en KMP sans `NewPipe.kt`) ; écran de recherche SwiftUI avec pochettes (`AsyncImage`) | `feat(ios): recherche de chansons` | Taper « daft punk » dans le simulateur affiche des titres, des artistes et des pochettes ; tests JVM des parseurs avec une réponse JSON enregistrée |
| 6 | **Lecture** : `streamUrl(videoId)` dans `shared` (client VISIONOS via `innertubex`, sélection itag 140) ; `PlayerController` Swift avec `AVPlayer` ; mini-lecteur | `feat(ios): lecture d'une chanson` | Un titre se lance et **joue jusqu'à la fin** (pas d'arrêt vers 1 Mo, symptôme du 403) ; la barre de progression avance ; avance rapide OK |
| 7 | **Arrière-plan et écran verrouillé** : `UIBackgroundModes audio`, `AVAudioSession .playback`, `MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`, interruptions | `feat(ios): lecture en arrière-plan et commandes système` | Sur un iPhone réel : verrouiller l'écran, la musique continue ; pause/suivant depuis l'écran verrouillé et les écouteurs |
| 8 | **File d'attente** : modèle de file Swift, « lire ensuite » et « ajouter à la file », radio via `next` partagé, URL du suivant résolue à l'avance | `feat(ios): file d'attente et radio` | Ajouter 3 titres, les réordonner, enchaîner sans silence notable ; la radio ajoute des titres en fin de file |
| 9 | **Paroles** : `lrclib` (déjà KMP) + analyse LRC + vue synchronisée | `feat(ios): paroles synchronisées` | Sur un titre connu, la ligne en surbrillance suit la musique ; message propre quand il n'y a pas de paroles |
| 10 | **Secours** : client web avec le cipher d'`innertubex` (QuickJS) et `TokenProvider` iOS basé sur `WKWebView` + `po_token.html` | `feat(ios): clients de secours avec déchiffrement` | Un réglage développeur « forcer le client web » permet quand même de lire un titre |
| 11 | **Distribution** : workflow GitHub Actions (macOS) qui produit un `.ipa` non signé dans les Releases | `ci: construire un ipa non signé` | Le `.ipa` s'installe avec AltStore ou SideStore sur un iPhone |

Hors MVP, plus tard : bibliothèque et favoris (SwiftData), téléchargements, connexion au compte, Last.fm (`lastfm` en KMP), SABR via `AVAssetResourceLoaderDelegate`, reconnaissance de musique (`fingerprint`).

---

## Annexe : ce qui a été vérifié, et comment

- ✅ Lus : `settings.gradle.kts`, `.gitmodules`, les `build.gradle.kts` de chaque module, `gradle/libs.versions.toml`, `innertubex/README.md`, `innertubex/CHANGELOG.md`, `innertube/.../NewPipe.kt`, des extraits de `YTPlayerUtils.kt`, `StreamCipher.kt`, `ChallengeSolver.kt`, `WebViewChallengeSolver.kt`, `PoTokenGenerator.kt`, `StreamAddresses.kt`, `StreamRange.kt`, `SabrFile.kt`, `SabrSource.kt`, `QuickJsEngine.kt`, `ZemerCipherSolver.kt`, `QuickJsThread.native.kt`, `NativeRuntimeTest.kt`, `docs/FORKS.md`, `docs/Modules.md`, `README.md` de CrossTune.
- ✅ Comptés à la ligne de commande : les fichiers et lignes de chaque module, les imports `java.*`/`android.*`/`okhttp3`/`org.schabi` par module, les usages Android dans `app/.../ui/`.
- ✅ Dépendances de NewPipe Extractor : POM dans le cache Gradle local (`~/.gradle/caches/modules-2/...`), lu sans rien télécharger.
- 🔶 Non fait, conformément à la consigne : aucune compilation (ni Gradle ni Xcode), aucun test exécuté, aucune requête vers YouTube. Les affirmations sur iOS (AVPlayer, JavaScriptCore, SKIE, sideloading, formats) viennent de ma connaissance générale et sont à confirmer pendant les étapes 3 à 7.
