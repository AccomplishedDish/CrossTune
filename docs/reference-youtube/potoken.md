# Le PoToken du client web (étape 10)

Le client web de YouTube Music (`WEB_REMIX`) est le plan B de la lecture : il ne sert que si
VISIONOS, ses variantes et IOS n'ont rien donné. Ses adresses demandent deux choses que les
clients « appli » n'ont pas à fournir : un **déchiffrement** (signature `s` et paramètre `n`,
voir `shared/…/WebClient.kt`) et un **PoToken** (« proof of origin token »). Cette note explique
le PoToken : comment InterTune le fabrique, et comment CrossTune le refait sur iOS.

## Pourquoi un jeton

YouTube veut s'assurer qu'une adresse de flux (`googlevideo.com`) est lue par un vrai navigateur.
Une adresse du client web **sans jeton** (ou avec un jeton faux) se comporte ainsi (mesuré le
30 nov. 2026 avec curl, `WebClientProbe`, adresse déchiffrée par innertubex) :

| Adresse | `Range: bytes=0-500000` | Dernier octet |
|---|---|---|
| sans `pot` | 206 (500 001 octets) | **403** |
| `pot=AAAA` (faux) | **403** | **403** |

C'est la limite d'environ 1 Mo décrite dans [`403-visionos.md`](403-visionos.md) : le début du
fichier passe, la suite est refusée. D'où la vérification du **dernier octet** de chaque adresse
(`lastByteStatus`, `Stream.kt`), faite pour le client web comme pour les autres.

Le jeton est produit par **BotGuard**, un programme JavaScript de Google, qui examine le moteur
web dans lequel il tourne. Il doit donc tourner dans un vrai moteur web : sur Android une
`WebView`, sur iOS une `WKWebView`.

## Comment fait InterTune (lu en lecture seule le 30 nov. 2026)

Fichiers : `app/src/main/java/com/dd3boh/outertune/utils/potoken/PoTokenWebView.kt`,
`PoTokenGenerator.kt`, `JavaScriptUtil.kt`, la page `po_token.html` (dans CrossTune :
`resources/web/po_token.html`), et l'usage dans `YTPlayerUtils.kt` (`WEB_FALLBACK_CLIENT`,
`checkTrialAddress`, `potsToTry`) et `WebStreamHeaders.kt`.

1. **Une WebView cachée**, jamais affichée : JavaScript activé, Safe Browsing coupé, User-Agent
   d'un Chrome de bureau, et **`blockNetworkLoads = true`** : la page ne charge rien elle-même.
2. **La page** : `po_token.html` est chargée avec `loadDataWithBaseURL("https://www.youtube.com", …)`.
   Elle est vide ; elle ne contient que trois fonctions : `runBotGuard` (lance la machine
   virtuelle de BotGuard et prend son « instantané »), `obtainPoToken` (fabrique un jeton) et
   `loadBotGuard`/`snapshot` qu'elles utilisent. Le **fabricant de jetons** (`poTokenMinter`) est
   créé une fois par page : le redemander à chaque jeton donnait des jetons de plus en plus longs.
3. **Défi** : l'app (pas la page) envoie `POST https://www.youtube.com/api/jnn/v1/Create` avec le
   corps `["O43z0dpjhgX20SCx4KAo"]` et les en-têtes `Content-Type: application/json+protobuf`,
   `x-goog-api-key: AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw`, `x-user-agent:
   grpc-web-javascript/0.1`. La réponse est un tableau ; quand son 2e élément est une chaîne, le
   défi est « brouillé » (base64, chaque octet diminué de 97). `parseChallengeData` en tire le
   programme, le nom de la machine virtuelle et le code de l'interpréteur.
4. **BotGuard** : `runBotGuard(défi)` dans la page rend une réponse (`botguardResponse`) et garde
   `webPoSignalOutput`.
5. **Jeton d'intégrité** : l'app envoie `POST …/api/jnn/v1/GenerateIT` avec
   `["O43z0dpjhgX20SCx4KAo", "<botguardResponse>"]`. Réponse : le jeton d'intégrité (base64) et
   sa durée de vie en secondes. InterTune retire **10 minutes de marge**.
6. **Jetons** : `obtainPoToken(webPoSignalOutput, integrityToken, identifiant)` rend des octets,
   convertis en base64 « URL ». Un jeton pour la **session** (le `visitorData`), fabriqué une fois
   par page, puis un par **vidéo**.
7. **Cache et pannes** : la page est gardée jusqu'à l'expiration, ou jusqu'au changement de
   `visitorData`. Délai maximal **20 s** pour tout l'ensemble ; une page qui n'a pas répondu à
   temps, ou dont le moteur de rendu est mort, est détruite et la suivante repart de zéro ; un
   jeton qui échoue sur une page ancienne est réessayé une fois sur une page neuve. Destruction :
   `clearHistory`, `clearCache`, `about:blank`, `destroy`. Les jetons ne sont journalisés que par
   leur longueur.
8. **Usage du jeton** (client web) : la requête player part **sans** jeton (comme la page web de
   YouTube Music, version `1.20260707.12.00`) ; l'adresse reçoit le jeton **de la vidéo** encodé
   (`&pot=`), un `cpn` (16 caractères tirés au hasard, le même pour toute la lecture), et elle est
   lue avec les en-têtes de la page : User-Agent du navigateur, `Origin` et `Referer`
   `https://music.youtube.com`. InterTune essaie ensuite le jeton de la session, puis aucun, et
   retient celui qui a marché. Il note aussi qu'une adresse peut être refusée tant que durerait la
   publicité annoncée dans la réponse, et réessaie après.

Résultat chez InterTune : avec ce jeton, le client web a joué des titres entiers sur un téléphone
(10 oct. 2026) ; il est dans sa chaîne depuis la 0.11.5, après VISIONOS.

## Ce que fait CrossTune

Même enchaînement, réparti autrement :

- **Kotlin** (`shared/…/PoToken.kt`, `WebPoTokenProvider`) : les deux requêtes (Create,
  GenerateIT), la lecture des réponses (`parseChallengeData`, repris d'InterTune ;
  `parseIntegrityTokenData`, `stringToU8`, `u8ToBase64` d'innertubex), le **cache** (jeton
  d'intégrité et jeton du visiteur jusqu'à l'expiration moins 10 min, ou au changement de
  visiteur), le **délai de 20 s** et la destruction de la page après un échec. Il implémente
  l'interface `TokenProvider` d'innertubex : c'est l'extracteur d'innertubex qui met le jeton de la
  vidéo sur l'adresse (`pot`), ajoute le `cpn` et les en-têtes de music.youtube.com. Testé sans
  réseau (`PoTokenTest`).
- **Swift** (`ios/CrossTune/BotGuardPage.swift`) : la `WKWebView` cachée qui charge
  `po_token.html` et exécute du JavaScript (`callAsyncJavaScript`), rien d'autre.

Ce qui change par rapport à InterTune, et pourquoi :

| InterTune | CrossTune | Pourquoi |
|---|---|---|
| `blockNetworkLoads = true` | règle de contenu `WKContentRuleList` qui bloque toute requête de la page, et navigation refusée après le premier chargement | équivalent sur WebKit |
| WebView par défaut | `WKWebsiteDataStore.nonPersistent()` | rien d'écrit sur l'iPhone : ni cookie, ni cache, ni stockage local |
| requêtes OkHttp | requêtes Ktor/NSURLSession **sans cookie** (session éphémère) | aucun cookie de compte, ni reçu ni envoyé |
| WebView gardée tant qu'elle sert | détruite après **5 min sans jeton demandé**, ou à la première erreur | la mémoire d'une WebView, pour un plan B rarement utilisé ; le jeton d'intégrité est perdu avec elle |
| ponts `@JavascriptInterface` | `callAsyncJavaScript`, qui attend les promesses JavaScript | plus simple, pas de pont à sécuriser |
| User-Agent d'un **Chrome** de bureau | User-Agent d'un **Safari** de bureau, pour la page **et** les requêtes BotGuard | la WKWebView est WebKit : déguisée en Chrome, son jeton est refusé (voir plus bas) |
| défi de `jnn/v1/Create` seulement | `Create` par défaut, ou le défi de la page de lecture (chemin d'innertubex, `-poTokenChallenge WATCH_PAGE`) | les deux marchent ; le second est un secours si `Create` change |
| essaie le jeton de la vidéo, de la session, puis aucun | jeton de la vidéo seulement (règle d'innertubex, `PoTokenBinding.VIDEO_ID`) | décision 1 : on suit l'extracteur d'innertubex |

## Ce qui reste fragile

- BotGuard change souvent ; la clé `O43z0dpjhgX20SCx4KAo` et la clé d'API sont celles de la page
  web de YouTube à ce jour.
- YouTube peut un jour lier le jeton au `visitorData` plutôt qu'à la vidéo (yt-dlp le fait selon
  un drapeau de la page) : il faudrait alors changer de jeton sur l'adresse.
- `WKWebView` exécute le code de Google sous l'adresse `https://www.youtube.com` (décision 3) ; il
  ne peut rien charger ni envoyer, et rien n'est gardé.
- Le User-Agent Safari de bureau doit rester plausible : une version de Safari trop ancienne, ou
  un jour une vérification plus fine du moteur, pourraient refaire refuser le jeton.
- Le premier déchiffrement est long (9 à 10 s en Debug, simulateur et iPhone) : c'est le coût du
  premier titre servi par le client web.

## Premier essai (30 nov. 2026) : le jeton est refusé

Simulateur iPhone 17 (iOS 26.5), Wi-Fi du Mac, build Debug, `-forceWebClient YES`, recherche
« daft punk harder better », puis la radio : 8 titres différents (`JhulBGMA7G4`, `ARfJ55bUAw0`,
`MR3uP7IYz44`, `NxxjLD2pmlk`, `hRvrj_diWYQ`, `Mnu5-meFyfI`, `xI9NfAetZyk`, `b72gdhV_rXM`…).

**Tout l'enchaînement marche, jusqu'à l'adresse** : page chargée, défi (Create) et jeton
d'intégrité (GenerateIT) acceptés par YouTube (valable 720 min), BotGuard exécuté, jetons
fabriqués (visiteur : 708 caractères, vidéo : 104 à 124), réponse player WEB_REMIX `OK`, signature
et `n` déchiffrés par innertubex, adresse itag 140 avec `pot`, `cpn` et les en-têtes de
music.youtube.com.

**Mais le serveur de flux refuse le jeton.** Chaque adresse, téléchargée avec curl et les mêmes
en-têtes (`-dumpStreams`, vérification désactivée le temps de l'essai) :

| Requête | Réponse |
|---|---|
| `Range: bytes=0-500000` | 206 |
| milieu du fichier (≈ 1,7 à 3,5 Mo) | **403** |
| dernier octet | **403** |

Téléchargées en entier par tranches de 512 Kio (3 titres, `JhulBGMA7G4`, `ARfJ55bUAw0`,
`hRvrj_diWYQ`, de 3,7 à 4,2 Mo) : les deux premières tranches arrivent, **1 048 576 octets** (1 Mio)
en tout, puis 403 dès l'octet 1 048 576, pour chaque tranche suivante. Sans `Range`, 403 tout de
suite. Exactement comme **sans** jeton : le `pot` n'est pas reconnu, et le fichier ne peut pas être
lu en entier. AVPlayer échoue aussitôt (« unknown error »). Aucun des 8 titres n'a joué.

**Ce qui a été essayé, sans changer le résultat** (403 au milieu et à la fin à chaque fois) :

1. le jeton de la vidéo sur l'adresse (règle d'innertubex) ;
2. le jeton du visiteur (`visitorData`) à sa place, puis aucun jeton (les trois choix d'InterTune) ;
3. le même essai 1 min 30 plus tard (InterTune note qu'une adresse peut être refusée tant que
   durerait la publicité) ;
4. la WebView avec son propre User-Agent (Safari iOS) au lieu de celui de Chrome : sur iOS, la
   WebView est WebKit, pas Chromium, et BotGuard pourrait voir l'incohérence ;
5. la machine virtuelle de BotGuard lancée avec la signature plus récente qu'utilise le banc
   d'essai d'innertubex (`vm.a` avec 9 arguments au lieu de 6).

**Ce qui bloque, précisément** : le PoToken fabriqué par BotGuard dans une `WKWebView` (défi de
`jnn/v1/Create`) n'est pas accepté par `googlevideo.com` pour WEB_REMIX. Le jeton d'intégrité,
lui, est délivré. Deux indices : BotGuard répond en 30 à 80 ms (ce qui paraît très court), et le
seul chemin qu'innertubex a validé en lecture (« Passed normal… playback », catalogue
`PlaybackClientCatalog`) est l'autre : **`WEBPAGE_ATTESTATION`**, où le défi est lu dans la page de
lecture (`ytAtN`), l'interpréteur téléchargé depuis www.google.com, et BotGuard exécuté dans un vrai
Chromium sur la page `https://www.youtube.com/robots.txt` (banc d'essai `HarnessTokenProvider`).

**Pistes pour plus tard** (non essayées : elles s'éloignent d'InterTune) :

- refaire le chemin `WEBPAGE_ATTESTATION` d'innertubex dans la WKWebView (fonctions publiques
  `parseWebPageAttestationContext`, `parseAttestationChallengeData`, `createPoTokenMinter`) ;
- charger la page à une vraie adresse de youtube.com plutôt qu'un document local ;
- essayer sur un iPhone réel (WebKit d'iOS, pas celui du simulateur sur macOS).

Le client web a d'abord été retiré de la chaîne automatique. L'iPhone a donné le même résultat
(403, PoToken 857 ms, déchiffrement 10 s au 1er titre) : le blocage n'était pas propre au
simulateur.

## Deuxième essai (30 nov. 2026) : la cause était le User-Agent

Essais au simulateur, dans l'ordre, avec les adresses exportées (`-dumpStreams`) et curl :

| Essai | Défi | Identité (page et requêtes BotGuard) | Milieu et fin du fichier |
|---|---|---|---|
| 1. chemin d'innertubex | page de lecture (`WATCH_PAGE`) | Chrome/Windows | **403** |
| 2. jeton du visiteur sur l'adresse | page de lecture | Chrome/Windows | **403** |
| 3. identité WebKit mobile | page de lecture | Safari iOS | échec : `/watch` redirigé (302) vers m.youtube.com |
| 4. identité WebKit de bureau, page à `…/robots.txt` | page de lecture | Safari macOS | **206** (jeton de la vidéo) ; 403 avec celui du visiteur |
| 5. même chose, page à la racine youtube.com | page de lecture | Safari macOS | **206** |
| 6. défi d'InterTune | `Create` | Safari macOS | **206** |

**La cause** : la WKWebView est WebKit, mais elle se présentait (comme dans InterTune, où c'est
vrai) en Chrome sous Windows, et les requêtes Create/GenerateIT aussi. BotGuard voit le vrai
moteur ; le jeton qu'il signe ne correspond pas à l'identité annoncée, et googlevideo.com le traite
comme absent. Au premier essai, l'identité WebKit mobile de la page n'était pas reprise par les
requêtes BotGuard (restées Chrome) : toujours incohérent. Avec **un Safari de bureau partout**,
le jeton est accepté, avec l'un ou l'autre défi. Le jeton **de la vidéo** est le bon (règle
d'innertubex) ; celui du visiteur reste refusé. L'adresse `robots.txt` du banc d'essai n'est pas
nécessaire.

**Vérifié** (simulateur, `-forceWebClient`, défi Create) :

- `-chainTracks 3` : trois titres du client web joués jusqu'à « Fin de lecture » (226,4 s,
  241,5 s, 222,6 s), chacun enchaîné au suivant en 35, 66 et 32 ms ;
- un titre lu en entier en temps réel (voir le journal de l'étape dans CLAUDE.md) ;
- 7 fichiers téléchargés **en entier** avec curl et les mêmes en-têtes (3,5 à 5,2 Mo) : `Range:
  bytes=0-` en 206 avec la taille exacte, et chaque tranche de 512 Kio en 206, aucun 403 ;
- vérification du dernier octet par l'app : HTTP 206 sur chaque titre.

**Choix du défi par défaut** (2 sessions neuves chacun) : `Create` fabrique le premier jeton en
597 et 607 ms ; la page de lecture en 1 742 et 1 936 ms (elle télécharge ~1 Mo de HTML puis
l'interpréteur). `Create` reste donc par défaut ; la page de lecture sert de secours
(`-poTokenChallenge WATCH_PAGE`).

**Retour dans la chaîne automatique** (`WEB_CLIENT_IN_CHAIN = true`), décidé sur mesures : le
client web ne coûte rien tant qu'un autre client sert (ni WebView, ni QuickJS, ni requête). Quand
tous ont échoué, il ajoute ~12 s au premier titre (build Debug), ~1,5 s au deuxième, ~0,3 s
ensuite ; sur un titre que YouTube refuse aussi au client web (« Midnight City », `LOGIN_REQUIRED`
pour tous les clients), il échoue en 0,7 à 3 s, sans déchiffrement. Sans lui, ces titres ne jouent
pas du tout le jour où VISIONOS est refusé.

## Mesures (simulateur, build Debug, premier essai ; le second donne les mêmes ordres de grandeur)

Temps ajouté par le client web, du début de la demande à l'adresse vérifiée :

| | PoToken | Déchiffrement | Total |
|---|---|---|---|
| 1er titre (rien en mémoire) | 983 ms (page 781, défi 77, BotGuard 70, intégrité 52, jetons 3) | 9 171 ms | 11,9 s |
| 2e titre (script déjà là) | 15 ms | 1 008 ms | 1,4 s |
| titres suivants | 4 à 15 ms (jeton de la vidéo seul) | 7 à 9 ms | 0,2 à 0,4 s |

Le premier déchiffrement comprend le téléchargement de `base.js` (2,7 Mo) et le démarrage du
solveur EJS dans QuickJS. Sur la JVM (`WebClientProbe`), il prend 2,4 s, puis 0,33 s : le Kotlin/Native
de la configuration Debug n'est pas optimisé, une build Release devrait être plus proche de la JVM.

Mémoire (`footprint`) : l'app passe de 55 Mo à 92 Mo au plus fort du premier déchiffrement, puis
79 Mo (à comparer à 75 Mo pour la même recherche jouée par VISIONOS, avec AVPlayer et 3 titres
préparés) ; la WebView a son propre processus WebKit, ~19 Mo. Elle est détruite après 5 min sans
jeton.
