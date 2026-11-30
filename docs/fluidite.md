# Fluidité : lancement, barre de recherche, saisie

Ronde « fluidité » avant la distribution (étape 11), le 30 nov. 2026, après des retours de
l'iPhone : écran noir au lancement, petite latence au toucher de la barre de recherche, une requête
de suggestions par lettre, et l'avertissement d'Xcode « AVAudioSession_iOS.mm:978 This method can
lead to UI unresponsiveness if called on the main thread ».

Méthode : mesurer d'abord, au simulateur (iPhone 17, iOS 26.5, Mac Apple Silicon), en **Debug et en
Release**, puis corriger, un commit par correctif, et mesurer de nouveau.

## Comment mesurer

Le journal (catégorie `Launch`, et `Search` pour les suggestions) et les signposts (« Points of
Interest » dans Instruments) viennent de `ios/CrossTune/Fluidity.swift`. Les temps du lancement
partent du **début du processus** (donné par le noyau), pas de `main`.

```
xcrun simctl spawn booted log stream --level info \
  --predicate 'subsystem == "dev.accomplished.crosstune" AND (category == "Launch" OR category == "Search")'
```

Arguments de lancement (Debug ; en Release seulement si l'app est compilée avec `MEASURE`) :

- `-watchMainThread YES` : chien de garde du fil principal, qui signale chaque blocage de plus de
  50 ms (`-watchThreshold 16` : chaque image manquée) avec la phase en cours ;
- `-focusSearch 3` : donne le focus à la barre de recherche 3 fois (comme un toucher) et mesure
  `becomeFirstResponder` et les blocages ; `-focusPlainFieldFirst YES` mesure d'abord un simple
  `UITextField` de UIKit ;
- `-typeScript "daft punk|daft p|daft punk"` et `-typeInterval 120` : tape ces textes lettre par
  lettre et compte les requêtes de suggestions ;
- `-noKeyboardWarmup YES` : sans la préparation du clavier, pour comparer.

Release avec les mesures (le `.ipa` distribué, lui, ne contient pas les scénarios) :

```
cd ios
xcodebuild -scheme CrossTune -configuration Release -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath build/DerivedDataRelease SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) MEASURE' build
```

Limite : le clavier logiciel ne s'affiche pas au simulateur (clavier du Mac branché), donc
« clavier affiché » n'est pas mesurable ici ; on mesure le travail du fil principal au focus. Le
clavier lui-même est dans les tests iPhone.

## Ce que les mesures ont montré

- **Le lancement était déjà court au simulateur** : 420 à 550 ms jusqu'au premier écran interactif,
  **autant en Debug qu'en Release**. Le Kotlin n'y est presque pour rien : le premier appel
  (`installBotGuardPage`, qui démarre l'environnement Kotlin) prend 0,2 à 0,6 ms (5 ms au tout
  premier lancement). Aucun QuickJS, WebView ni radio avant le premier écran : ils naissaient déjà
  à la demande. Le temps se répartit ainsi : ~200 ms avant `main` (chargement du processus par
  iOS), ~35-45 ms de création du lecteur (dont la catégorie de la session audio, **24 à 73 ms sur
  le fil principal**, et les commandes du système, 6 à 20 ms), puis ~130 ms de SwiftUI et UIKit
  jusqu'à la première vue.
- **L'écran noir de l'iPhone** venait de l'écran de lancement vide (généré par Xcode, noir en mode
  sombre) et de la durée du lancement en Debug depuis Xcode (débogueur attaché, code non optimisé).
- **Le premier focus de la barre de recherche** bloque le fil principal 166 à 510 ms ; les suivants
  25 à 40 ms. Un simple `UITextField` coûte autant au premier focus (132 à 302 ms) : c'est **iOS qui
  charge son système de saisie** la première fois, sur le fil principal ; SwiftUI n'ajoute que
  50 à 80 ms.
- **Les suggestions attendaient déjà 250 ms**, mais dans `.task(id:)` de la vue. À 120 ou 200 ms par
  lettre : une requête par pause. À 280 ms par lettre (un doigt lent) : chaque intervalle dépasse
  250 ms, donc une requête par lettre, annulée 20 à 40 ms plus tard par la lettre suivante. Un
  espace en fin de mot (« daft » puis « daft␣ ») relançait une requête identique, et revenir en
  arrière redemandait des textes déjà vus.

## Correctifs

| Commit | Correctif |
|---|---|
| `feat(ios): écran de lancement…` | `UILaunchScreen` : logo (tiré de l'icône, `scripts/make-launch-logo.swift`) sur le fond de l'app ; `SystemMediaControls` créé au premier titre |
| `fix(ios): session audio…` | `AudioSession.swift` : `setCategory`/`setActive` sur une file série à part ; activation dès le chargement d'un titre, refaite seulement après une interruption ou un redémarrage du service audio |
| `fix(ios): suggestions…` | attente de 250 ms dans `SearchModel`, annulation, cache, rien pour un texte vide, espace final sans requête ; appels Kotlin de la recherche `nonisolated` (hors du fil principal) |
| `perf(ios): système de saisie…` | `KeyboardWarmup.swift` : le système de saisie chargé juste après le premier écran interactif |

## Avant / après (simulateur)

Lancements à chaud (le 1er lancement après installation est plus lent : ~1 s avant, ~0,6 s après).

| Mesure | Debug avant | Debug après | Release avant | Release après |
|---|---|---|---|---|
| Début de `main` | 196-204 ms | 196-204 ms | 186-259 ms | 199-218 ms |
| Création du lecteur (fil principal) | 34-42 ms | 4 ms | 34-45 ms | 4-5 ms |
| Première vue | 362-379 ms | 338-364 ms | 356-470 ms | 338-383 ms |
| **Premier écran interactif** | **426-469 ms** | **405-434 ms** | **418-548 ms** | **403-453 ms** |
| Écran pendant le lancement | vide (noir en mode sombre) | logo | vide | logo |
| Session audio sur le fil principal | 24-73 ms | 0 | 24-36 ms | 0 |
| Préparation du clavier (après l'écran interactif) | — | 126-147 ms | — | 125-147 ms |
| 1er focus de la recherche : `becomeFirstResponder` | — | — | 138-355 ms | 55-80 ms |
| 1er focus : fil principal bloqué (> 50 ms) | — | — | 166-512 ms | 54-103 ms |
| Focus suivants | — | — | 23-40 ms | 10-30 ms |
| Requêtes, « daft punk » à 120 ms/lettre | 1 | 1 | 1 | 1 |
| Requêtes, retour à « daft p » puis « daft punk » | 1 + 1 | 1 + 0 | 1 + 1 | 1 + 0 |
| Requêtes, « daft punk » à 280 ms/lettre | 9 | 8 | 9 | 8 |

Pendant la saisie, le fil principal n'est retenu qu'à la première lettre (12 à 33 ms, l'arrivée
des suggestions à l'écran), avant comme après ; rien au-delà de 50 ms.

Le premier écran interactif était déjà sous 1 s au simulateur ; le gain sur l'iPhone, plus lent, et
surtout l'écran de lancement, se vérifient sur le téléphone (CLAUDE.md, « Tests iPhone en attente »).

À 280 ms par lettre, chaque intervalle est une « pause » au sens des 250 ms demandés : la requête
part, puis la lettre suivante l'annule (20 à 40 ms après, avant toute réponse ; rien ne s'affiche).
Une attente plus longue (350 ms) réduirait ces requêtes, au prix de suggestions plus tardives.
