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
| essaie le jeton de la vidéo, de la session, puis aucun | jeton de la vidéo seulement (règle d'innertubex, `PoTokenBinding.VIDEO_ID`) | décision 1 : on suit l'extracteur d'innertubex |

## Ce qui reste fragile

- BotGuard change souvent ; la clé `O43z0dpjhgX20SCx4KAo` et la clé d'API sont celles de la page
  web de YouTube à ce jour.
- YouTube peut un jour lier le jeton au `visitorData` plutôt qu'à la vidéo (yt-dlp le fait selon
  un drapeau de la page) : il faudrait alors changer de jeton sur l'adresse.
- `WKWebView` exécute le code de Google sous l'adresse `https://www.youtube.com` (décision 3) ; il
  ne peut rien charger ni envoyer, et rien n'est gardé.

## Mesures

Voir la section « Mesures sur le simulateur » plus bas (complétée après vérification).
