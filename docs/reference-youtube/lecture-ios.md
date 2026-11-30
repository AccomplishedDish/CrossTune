# Lire un flux YouTube avec AVPlayer (étape 6)

Ce qui a été mesuré le 29 nov. 2026 en mettant en place la lecture de CrossTune, et ce qui en a
été retenu. Le code est dans `shared/src/commonMain/…/shared/Stream.kt` (Kotlin) et
`ios/CrossTune/PlayerController.swift` (Swift).

## La chaîne de clients

Même ordre qu'InterTune (`YTPlayerUtils.kt`, `STREAM_FALLBACK_CLIENTS` et `streamClients()`) :

1. `VISIONOS` (Apple Vision Pro, client 101), exempté du PoToken ;
2. ses deux autres identités, `VISIONOS_1_04` et `VISIONOS_SAFARI` (même client, autre User-Agent) ;
3. *(étape 10 : le client web, avec déchiffrement par QuickJS)* ;
4. `IOS`, en dernier recours : depuis août 2026 il est coupé après environ 1 Mo sans PoToken
   (voir [`403-visionos.md`](403-visionos.md)), donc il ne passera presque jamais la vérification.

`VISIONOS` exige un `visitorData`. S'il n'y en a pas, on en obtient un en demandant la réponse
player au client `ANDROID_VR_NO_AUTH` sans visitorData : sa réponse en porte toujours un neuf
(InterTune, `mintVisitorData`). Si tous les clients échouent avec un ancien visitorData, on
recommence une fois avec un neuf.

Le 29 nov. 2026, `VISIONOS` a répondu du premier coup pour les 4 titres essayés.

## Le format

Seul l'audio **MP4/AAC** est retenu : `AVPlayer` ne lit pas le WebM (donc pas l'Opus 249/250/251).
L'itag **140** (AAC-LC, ~130 kb/s) est choisi s'il a une adresse directe ; sinon le MP4 audio de
plus haut débit (en pratique 139, HE-AAC ~50 kb/s). Un format qui n'a qu'un `signatureCipher` est
ignoré (il faudrait le script du lecteur web : étape 10).

## La vérification de l'adresse : le dernier octet

InterTune vérifie chaque adresse avant de la donner au lecteur. Une requête `HEAD` ne suffit pas :
un client qui doit un PoToken reçoit normalement le début du fichier, et le 403 n'arrive qu'après
~1 Mo. CrossTune demande donc **le dernier octet** (`Range: bytes=<taille-1>-<taille-1>`) : il est
au-delà de la limite pour toute chanson. Réponse 206 → l'adresse ira jusqu'au bout.

## Téléchargements complets avec curl

Adresses obtenues par `streamUrl` (sonde `StreamProbe`, sur la JVM), puis fichier téléchargé en
entier avec `curl -L -H "Range: bytes=0-"` et le User-Agent renvoyé par `streamUrl` :

| videoId | Titre | Client | itag | `contentLength` | Octets reçus | Durée (`afinfo`) |
|---|---|---|---|---|---|---|
| `gAjR4_CbPpQ` | Harder, Better, Faster, Stronger | VISIONOS | 140 | 3 607 779 | 3 607 779 | 222,8 s |
| `Jb6gcoR266U` | Around the World | VISIONOS | 140 | 6 953 417 | 6 953 417 | 429,5 s |
| `4IJI6soiQhI` | Karma Police | VISIONOS | 140 | 4 275 851 | 4 275 851 | 264,1 s |
| `SXoQHp2cQQc` | Alors on danse (Radio Edit) | VISIONOS | 140 | 3 368 936 | 3 368 936 | 208,0 s |

Les quatre fichiers sont complets : **pas de coupure vers 1 Mo**.

Ce qui a été observé en chemin :

- **Redirections.** Certaines adresses répondent `302` vers un autre serveur `googlevideo.com` :
  il faut les suivre (`curl -L` ; `AVPlayer` le fait tout seul).
- **Sans `Range`, YouTube bride le débit** : 3,4 Mo en 104 s (~32 Ko/s, à peine 2 × le débit de
  la musique), contre 0,3 s avec `Range: bytes=0-`. `AVPlayer` envoie toujours des requêtes avec
  `Range`, donc rien à faire côté iOS (InterTune l'ajoute pour ExoPlayer : `StreamRange.kt`).
- **Le User-Agent compte, au moins sans `Range`.** Sans `Range` et avec le User-Agent d'AVPlayer
  (`AppleCoreMedia/…`), 2 titres sur 4 se sont arrêtés vers 760 Ko (réponse 200 tronquée), alors
  qu'avec le User-Agent VISIONOS ils sont arrivés entiers. Avec `Range`, les deux User-Agent ont
  reçu le fichier entier ce jour-là. Par prudence, l'app envoie le User-Agent du client.

## Les en-têtes dans AVPlayer

`streamUrl` renvoie `headers` (aujourd'hui : `User-Agent` du client). L'app les passe à
`AVURLAsset` par l'option `"AVURLAssetHTTPHeaderFieldsKey"` (clé non documentée par Apple, mais
présente depuis iOS 7 et utilisée par de nombreux lecteurs). **Cela a suffi** :
`AVAssetResourceLoaderDelegate` (qui oblige à fournir soi-même chaque octet au lecteur) n'a pas
été nécessaire. Si un jour YouTube exigeait des en-têtes qu'AVPlayer ne transmet pas après une
redirection, ce serait la voie de repli.

## AVFoundation double la durée des fichiers de YouTube

Premier essai sur le simulateur : déplacé à 10 s de la fin (selon la durée de YouTube), le lecteur
a dépassé la fin sans jamais signaler « fin de lecture ». AVPlayer annonçait **452,82 s** pour une
chanson de 226,41 s, exactement le double.

Les fichiers de YouTube sont des MP4 **fragmentés** (DASH) : un `moov` sans échantillons, un `sidx`,
puis des paires `moof`/`mdat`. Le `moov` écrit pourtant la durée totale dans `mvhd` et `mdhd`
(9 828 352 à 44 100 Hz = 222,865 s pour `gAjR4_CbPpQ`), comme le `sidx`. La norme prévoit plutôt
0 ici (ou une boîte `mehd`). Mesures sur le fichier téléchargé, hors réseau (`AVURLAsset` local) :

- `afinfo` (AudioToolbox) : 222,8 s, 9 598 paquets AAC-LC de 1 024 échantillons : correct ;
- `AVURLAsset.duration` et `AVPlayerItem.duration` : 445,68 s ;
- `AVAssetReader` : les 9 598 paquets sont bien horodatés de 0 à 222,87 s, puis la piste continue
  **vide** jusqu'à 445,73 s.

AVFoundation additionne donc la durée du `moov` et celle des fragments. L'audio est intact : seuls
la durée et la fin sont fausses (une chanson finie serait suivie d'autant de silence).

**Correctif** : `AVPlayerItem.forwardPlaybackEndTime` = `durationMs` renvoyé par `streamUrl` (tiré
d'`approxDurationMs`, égal à `mdhd`). AVPlayer s'arrête à la vraie fin et envoie
`didPlayToEndTime`. La barre de progression utilise la même durée. L'autre voie (réécrire le
`moov` à la volée dans un `AVAssetResourceLoaderDelegate`) serait bien plus lourde.

## Si tous les clients sont refusés

`streamUrl` lance `StreamUnavailableException`, dont le message liste la raison de chaque client
(par exemple `VISIONOS : refusé (LOGIN_REQUIRED, Sign in to confirm you're not a bot)`). L'app
l'affiche dans le lecteur. Les options, par coût croissant :

| Option | Ce qu'il faut | Coût |
|---|---|---|
| Client web + déchiffrement | QuickJS d'`innertubex` (déjà compilé pour iOS) pour la signature et `n` ; étape 10 | moyen : ~1 Mo de binaire, 192 Mio de mémoire au pire, une requête du script du lecteur (~2,6 Mo) |
| PoToken | `WKWebView` + `resources/web/po_token.html` (BotGuard), branché sur `TokenProvider` d'`innertubex` | moyen à élevé : une WebView cachée, jusqu'à 20 s au premier jeton, fragile |
| SABR | protocole des applis officielles (`innertubex/…/sabr/`) et un `AVAssetResourceLoaderDelegate` qui recolle les segments | élevé : c'est le module `sabr` d'InterTune à réécrire pour AVPlayer |

## Le déplacement dans la chanson (diagnostic du 29 nov. 2026)

Sur l'iPhone, déplacer la barre de progression échouait parfois (la lecture ne reprenait pas à la
nouvelle position). Quatre hypothèses ont été mesurées, sans en privilégier une. Chaque déplacement
est maintenant journalisé (`PlayerController.seek`, voir CLAUDE.md pour lire les journaux) et
l'argument Debug `-seekScript` en enchaîne une série sur le simulateur.

| Hypothèse | Mesure | Verdict |
|---|---|---|
| 1. La durée doublée (AVFoundation : 524,5 s pour 262,2 s) fausse la position visée | ~40 déplacements (début, milieu, fin, rapides) : AVPlayer arrive **exactement** à la position demandée (`currentTime` = cible à 0,01 s) en 40 à 55 ms, puis avance. La barre utilise la durée de YouTube, pas celle d'AVFoundation. | **Non** pour la position. **Oui** pour la fin : voir plus bas. |
| 2. YouTube refuse ou bride les `Range` au milieu du fichier (client non connecté) | curl, 2 titres, `Range` au début, à ½, à ¾, aux derniers 64 Ko, au dernier octet et `<milieu>-` (jusqu'au bout), avec le User-Agent VISIONOS et celui d'AVPlayer (`AppleCoreMedia`) : **72 requêtes, toutes 206, toutes complètes**, 25 ms à 2 s, aucune redirection, juste après l'obtention de l'adresse, 5 min et 15 min plus tard. | **Non** (VISIONOS, sans connexion, ce jour-là). |
| 3. L'adresse expire ou redirige | Les adresses valent ~6 h (`expire=` = obtention + 21 600 s). Aucune redirection observée ; AVPlayer suit seul les 302 (étape 6). | **Non** pendant une chanson ; possible après une longue pause (traité à l'étape 7). |
| 4. Un problème d'état dans `PlayerController` | Reproduit, deux fois. | **Oui** : corrigé. |

Ce qui a été reproduit sur le simulateur, et corrigé :

- **Déplacement pendant le chargement perdu.** La barre est active dès le toucher d'un résultat
  (la durée vient de la recherche), mais tant que `streamUrl` n'a pas répondu, AVPlayer n'a pas de
  piste : il ignorait le déplacement et partait de 0. Le déplacement est maintenant gardé
  (`pendingSeek`) et appliqué dès que la piste est prête.
- **Après la fin, un déplacement laissait le lecteur en pause.** Il relance désormais la lecture
  depuis la nouvelle position, même si plusieurs déplacements s'enchaînent aussitôt.
- **Blocage juste avant la fin** (1 fois sur ~17 déplacements à 1 s de la fin) : AVPlayer s'arrête à
  262,1 s en `waitingToMinimizeStalls` (« Lecture bloquée (tampon vide) »), alors que le fichier
  entier est chargé et que l'audio va jusqu'à 262,24 s (`afinfo` : 11 564 992 échantillons à
  44 100 Hz). C'est la fausse durée : AVPlayer croit qu'il reste 262 s de piste et attend les
  données qui les contiendraient. `forwardPlaybackEndTime` ne suffit pas toujours ; filet de
  sécurité : une attente de plus d'1,5 s dans la dernière seconde et demie compte comme la fin.
- La barre ne revient plus brièvement à l'ancienne position pendant un déplacement (`isSeeking`).

**Limite de la mesure** : sur le simulateur, AVPlayer télécharge tout le fichier d'un coup
(~4 Mo à 70 Mb/s) ; il n'a donc jamais eu besoin d'une requête `Range` au milieu.
`preferredForwardBufferDuration` ne change rien pour un fichier MP4 simple. Sur un iPhone en réseau
mobile lent, un déplacement au-delà de ce qui est chargé fera une nouvelle requête : curl dit
qu'elle doit réussir, mais seul le journal de l'iPhone le confirmera.

## Passage au titre suivant (mesures du 29 nov. 2026)

Sur l'iPhone, toucher « Suivant » (ou un titre de la file) mettait un temps perceptible avant le
premier son. Objectif : moins de 500 ms sur une bonne connexion, quand le titre a été préparé.

**Comment c'est mesuré.** `PlayerController` note chaque étape d'un saut de titre, en ms depuis le
toucher : adresse obtenue (avec, côté Kotlin, le temps des requêtes player et de la vérification du
dernier octet, champs `fetchMs` et `checkMs` d'`AudioStream`), `AVPlayerItem` créé et donné à
AVPlayer, `readyToPlay`, lecture lancée (`timeControlStatus` = `playing`, donc rate > 0) et
**premier son**, c'est-à-dire la position qui franchit 0,05 s (`addBoundaryTimeObserver`). Le
chiffre retenu comprend donc ces 50 ms de musique déjà jouée. Une ligne de journal par saut
(« Saut n°… : premier son en X ms… ») et un intervalle « Saut de titre » pour Instruments
(`OSSignposter`). Scénario Debug : `-skipScript "next far near …"` (voir CLAUDE.md), sur le
simulateur iPhone 17 (iOS 26.5), Wi-Fi du Mac, radio de « daft punk ».

- `next` : « Suivant » 4 s après le début d'un titre ;
- `far` : saut au 5e titre plus loin dans la file (jamais préparé, ni avant ni après) ;
- `near` : « Suivant » à 18 s de la fin, une fois le suivant préparé.

**Avant** (préparation du seul titre suivant, à 20 s de la fin) :

| Cas | Premier son | Adresse (requêtes player + vérification) | readyToPlay | rate > 0 |
|---|---|---|---|---|
| `next` (non préparé) | 755, 949, 909 ms | 194, 408, 192 ms (124+52, 135+258, 115+64) | 596, 785, 754 ms | 630, 827, 791 ms |
| `far` (non préparé) | 902, 811, 1 443 ms | 498, 278, 380 ms (93+363, 104+164, 97+272) | 731, 682, 1 295 ms | 781, 690, 1 319 ms |
| `near` (préparé) | 189, 184, 185 ms | 2-3 ms | 64-73 ms | 64-73 ms |

Ce que ça montre : sans préparation, l'adresse coûte 0,2 à 0,5 s (une requête player d'environ
100 ms, puis la vérification du dernier octet, 50 à 360 ms), et AVFoundation met encore 0,35 à
0,9 s à lire l'en-tête du fichier (`readyToPlay`). Une piste préparée (adresse + `AVURLAsset` dont
`isPlayable` et `duration` sont déjà chargés) supprime les deux. Le reste (~120 ms entre rate > 0 et
la position à 0,05 s, dont 50 ms de musique) est le démarrage de la sortie audio.

**Ce qui a changé** :

1. Les **3 titres suivants** sont préparés (adresse et piste) dès que le titre en cours joue, et
   après chaque changement de la file (ajout, retrait, déplacement, arrivée de la radio). Ceux qui
   sortent des 3 prochains sont oubliés. Une adresse vaut ~6 h ; au moment de jouer, une piste
   préparée dont l'adresse expire dans moins d'une minute est jetée (nouvelle adresse).
2. Côté Kotlin, `streamUrl` **rejoint une demande déjà en cours** pour le même titre au lieu d'en
   lancer une seconde (« Suivant » touché pendant la préparation) : une seule requête player et
   une seule vérification par adresse ; ensuite le cache la sert jusqu'à 10 min avant son
   expiration. La vérification du dernier octet (coupure vers 1 Mo) est gardée, une fois par
   adresse.
3. `playImmediately(atRate: 1)` au lieu de `play()` au démarrage d'un titre : une fois sur dix
   environ, une piste préparée attendait 0,4 s de plus (`AVPlayerWaitingToMinimizeStallsReason`,
   enchaînement mesuré à 587 ms). `automaticallyWaitsToMinimizeStalling` reste actif pour les
   blocages en cours de lecture. `preferredForwardBufferDuration` n'a pas été touché : le temps
   entre `readyToPlay` et rate > 0 était presque toujours de 0 à 50 ms.
4. Pas d'`AVPlayerItem` créé à l'avance : sa création prend 2 à 4 ms ; ce qui comptait, c'était
   l'en-tête lu par l'`AVURLAsset`, préparé, lui.

**Après** :

| Cas | Premier son | Adresse | readyToPlay | rate > 0 |
|---|---|---|---|---|
| `next` (maintenant préparé) | 183, 185, 200, 203, 209, 186, 190, 188, 195 ms | 3-5 ms (piste préparée) | 61-80 ms | 48-80 ms |
| `far` (non préparé) | 704, 1 862, 566 ms | 227, 235, 336 ms (110+106, 86+138, 121+202) | 579, 1 362, 446 ms | 579, 1 740, 446 ms |
| Enchaînement en fin de titre (`-chainTracks 4`) | 161, 149, 150, 246 ms | 2-7 ms | 34-55 ms | 19-53 ms |

« Suivant » passe de **0,75-0,95 s à ~0,19 s**, même touché juste après le début d'un titre ; un
saut plus loin que les 3 titres préparés reste à 0,6-1,9 s (le réseau : requête player,
vérification, en-tête). Coût : au plus 3 titres préparés à l'avance, soit pour chacun une requête
player, une vérification et la lecture de l'en-tête (quelques Ko) ; un titre préparé puis sauté
(saut lointain, file réordonnée) est une requête perdue.

À confirmer sur l'iPhone, en 4G : ces chiffres viennent du Wi-Fi du Mac, et le simulateur
télécharge tout le fichier d'un coup.

## Démarrage depuis la recherche et « Précédent » (mesures du 29 nov. 2026)

Retour de l'iPhone : lancer un premier titre depuis la recherche prenait plusieurs secondes, et
« Précédent » vers le titre d'avant aussi ; « Suivant » restait rapide. Mesuré au simulateur avec
`-skipScript "prev next prev"` (le premier titre est maintenant mesuré, « Saut n°1 (Recherche…) »),
recherches « daft punk », « justice », « air », « phoenix ».

**La cause.** Deux choses disputaient le réseau au premier son :

1. **La radio passait avant l'adresse du son** depuis dcb2c9dcb (la radio est lancée avant
   `load`, pour noter tout de suite d'où elle part) : ses deux requêtes `next` partaient les
   premières.
2. **Les 3 titres suivants étaient préparés trop tôt** (défaut plus ancien) : au signal « lecture »
   d'AVPlayer, qui, avec `playImmediately`, arrive *avant* que la piste soit prête. Six requêtes
   player, trois vérifications et trois en-têtes de fichier partaient donc pendant que le titre
   cherchait encore son début. Au simulateur, qui télécharge tout le fichier avant de jouer, le
   premier son montait parfois à 3 s, et une fois à 8,6 s (débit observé tombé à 3 Mb/s).

Et « Précédent » n'était jamais préparé : l'adresse venait du cache de Kotlin, mais AVFoundation
relisait l'en-tête du fichier (0,3 à 1,3 s).

`-seekDelay` ne sert pas ici : il ne retarde que la fin des déplacements, pas le chargement d'un
titre. Le simulateur n'a pas de réglage de débit sans contrôle de l'ordinateur ; le test
`PlayerStartupTests` prouve l'ordre des requêtes sans réseau.

| Version | Premier titre (Recherche) | « Précédent » |
|---|---|---|
| Avant les 7 commits (5aeeeb86c) | 1 044, 1 842, 8 632 ms | 345, 366, 547, 880, 630, 479 ms |
| 89cfff603 | 3 120, 711, 1 169 ms | 933, 1 345, 386, 538, 318, 292 ms |
| Après | 872, 815, 712, 1 510 ms | 182 à 192 ms (8 mesures) |

**Ce qui a changé** (`StartupGate.swift`, testé par `StartupTests.swift`) :

1. Du chargement d'un titre à son **premier son** (ou à son échec), la radio et la préparation des
   autres titres sont **mises de côté**, puis lancées dans l'ordre. Pendant le démarrage, seules
   l'adresse du titre et ses paroles (une petite requête LRCLIB) passent. Filet : 5 s après
   `readyToPlay` sans son, le travail part quand même ; en pause pendant le chargement, il part à
   `readyToPlay`.
2. Le **titre précédent reste prêt** : en quittant un titre, son adresse et sa piste rejoignent
   les titres préparés ; s'il n'y est pas (après un saut dans la file), il est préparé comme les
   3 suivants, en dernier. « Précédent » joue alors aussi vite que « Suivant » (~0,19 s).

Le reste du premier titre (0,7 à 1,5 s au simulateur) est l'adresse (0,25 à 0,5 s : requête player
et vérification) puis le fichier entier que le simulateur télécharge avant de jouer ; l'iPhone,
lui, démarre dès les premiers octets. À confirmer sur l'iPhone, en 4G.
