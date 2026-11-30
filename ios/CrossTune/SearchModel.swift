// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Observation
import OSLog
import Shared
import SwiftUI

/// La logique de l'écran de recherche, séparée de son affichage (`SearchView`).
///
/// `@Observable` (framework Observation, iOS 17) : SwiftUI observe tout seul les propriétés lues
/// par une vue et la redessine quand l'une d'elles change. Pas besoin de `@Published` ni
/// d'`ObservableObject` comme avant iOS 17.
///
/// `@MainActor` : tout ce qui touche à l'interface doit se passer sur le fil principal. Swift 6
/// le vérifie à la compilation ; les appels Kotlin (`searchSongs`, `searchSuggestions`) tournent
/// ailleurs (`nonisolated`) et leur résultat revient ici, sur le fil principal, après le `await`.
@MainActor
@Observable
final class SearchModel {
    /// Ce que l'écran affiche. Un seul état à la fois, garanti par l'`enum`.
    enum State {
        /// Rien cherché encore.
        case idle
        case loading
        case results([SearchResultItem])
        /// La recherche a réussi mais n'a rien trouvé.
        case empty
        case failure(String)
    }

    /// Le texte de la barre de recherche (lié à `.searchable`). Chaque changement (une lettre tapée
    /// ou effacée) relance l'attente des suggestions (`queryChanged`).
    var query = "" {
        didSet { if query != oldValue { queryChanged() } }
    }
    private(set) var state: State = .idle
    /// Les suggestions pour le texte en cours de saisie.
    private(set) var suggestions: [String] = []

    /// Le dernier texte recherché. Les suggestions ne sont pas rechargées pour lui : sinon, toucher
    /// une suggestion (qui change `query`) les ferait réapparaître par-dessus les résultats.
    private var lastSearchedText: String?

    /// La recherche en cours, pour l'annuler si une autre commence avant qu'elle finisse.
    private var searchTask: Task<Void, Never>?

    /// Le nombre de requêtes de suggestions parties vers YouTube (journal, mesures et tests).
    @ObservationIgnored private(set) var suggestionRequests = 0
    @ObservationIgnored private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Search")

    // MARK: Suggestions : attente, annulation et cache

    /// L'attente entre la dernière lettre et la requête (le « debounce ») : tant qu'on tape, rien ne
    /// part ; la requête part 250 ms après la dernière lettre.
    @ObservationIgnored private let suggestionDelay: Duration
    /// La fonction Kotlin `searchSuggestions`, remplaçable dans les tests (SearchModelTests.swift).
    @ObservationIgnored private let fetchSuggestions: @Sendable (String) async throws -> [String]
    /// L'attente puis la requête en cours : annulée dès qu'une nouvelle lettre arrive (la requête
    /// réseau aussi : annuler la Task Swift annule la coroutine Kotlin, grâce à SKIE).
    @ObservationIgnored private var suggestionTask: Task<Void, Never>?
    /// Le texte dont les suggestions sont affichées ou attendues : « daft » puis « daft␣ » (même
    /// texte une fois les espaces retirés) ne relance rien.
    @ObservationIgnored private var suggestionText = ""
    /// Les suggestions déjà reçues, par texte : revenir en arrière (effacer une lettre) ou retaper
    /// un texte déjà vu les affiche aussitôt, sans requête. Vidé au-delà de `cacheLimit` textes.
    @ObservationIgnored private var suggestionCache: [String: [String]] = [:]
    static let cacheLimit = 200

    /// La fonction Kotlin `searchSongs`, remplaçable dans les tests.
    @ObservationIgnored private let fetchSongs: @Sendable (String) async throws -> [SearchResultItem]

    /// Les paramètres ne servent qu'aux tests : l'app garde les vraies fonctions Kotlin et 250 ms.
    init(
        fetchSuggestions: @escaping @Sendable (String) async throws -> [String] = SearchModel.requestSuggestions,
        fetchSongs: @escaping @Sendable (String) async throws -> [SearchResultItem] = SearchModel.requestSongs,
        suggestionDelay: Duration = .milliseconds(250)
    ) {
        self.fetchSuggestions = fetchSuggestions
        self.fetchSongs = fetchSongs
        self.suggestionDelay = suggestionDelay
    }

    /// Les requêtes Kotlin. `nonisolated` : elles ne tournent pas sur le fil principal (une
    /// fonction `async` hors de tout acteur s'exécute sur les fils d'arrière-plan de Swift) ; la
    /// préparation de la requête et la lecture de la réponse par Kotlin (bien plus lentes en Debug)
    /// ne retardent donc ni la saisie ni l'affichage.
    nonisolated static func requestSuggestions(_ text: String) async throws -> [String] {
        try await searchSuggestions(query: text)
    }

    nonisolated static func requestSongs(_ text: String) async throws -> [SearchResultItem] {
        // Fonction Kotlin `suspend fun searchSongs(query)` : SKIE en fait un `async throws`.
        try await searchSongs(query: text)
    }

    /// Remplit la barre avec `text` (une suggestion touchée) et lance sa recherche.
    func search(_ text: String) {
        query = text
        search()
    }

    /// Lance la recherche de `query` (touche « Rechercher » du clavier ou suggestion choisie).
    func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastSearchedText = text
        suggestions = []
        suggestionTask?.cancel()
        isWaitingForPause = false
        suggestionText = text
        searchTask?.cancel()
        state = .loading
        searchTask = Task {
            do {
                let items = try await fetchSongs(text)
                state = items.isEmpty ? .empty : .results(items)
            } catch is CancellationError {
                // Une recherche plus récente a pris la place de celle-ci : on ne touche à rien.
            } catch {
                state = .failure(error.localizedDescription)
            }
        }
    }

    /// Le texte a changé : on recommence à attendre la fin de la saisie.
    ///
    /// - texte vide : plus de suggestions, aucune requête ;
    /// - texte déjà connu (cache) : ses suggestions tout de suite, aucune requête ;
    /// - sinon : la requête part après `suggestionDelay` sans nouvelle lettre. Chaque lettre annule
    ///   l'attente (ou la requête) précédente : au plus une requête par pause de la saisie.
    private func queryChanged() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Un espace ajouté ou retiré à la fin : rien de nouveau à demander, mais on tape encore :
        // l'attente en cours repart de zéro (« daft », espace, « p » : une seule requête).
        if text == suggestionText {
            if isWaitingForPause { startWaiting(for: text) }
            return
        }
        suggestionTask?.cancel()
        suggestionTask = nil
        isWaitingForPause = false
        suggestionText = text
        // Le texte qu'on vient de chercher (une suggestion touchée) : pas de suggestions par-dessus
        // les résultats.
        guard !text.isEmpty, text != lastSearchedText else {
            suggestions = []
            return
        }
        if let cached = suggestionCache[text] {
            suggestions = cached
            return
        }
        // Les suggestions affichées restent en place pendant l'attente (pas de clignotement).
        startWaiting(for: text)
    }

    /// Vrai pendant l'attente de la fin de la saisie (avant que la requête ne parte).
    @ObservationIgnored private var isWaitingForPause = false

    private func startWaiting(for text: String) {
        suggestionTask?.cancel()
        isWaitingForPause = true
        suggestionTask = Task { [weak self, suggestionDelay] in
            do {
                try await Task.sleep(for: suggestionDelay)
            } catch {
                return  // une autre lettre est arrivée pendant l'attente
            }
            await self?.requestSuggestions(for: text)
        }
    }

    private func requestSuggestions(for text: String) async {
        isWaitingForPause = false
        suggestionRequests += 1
        let number = suggestionRequests
        let started = ContinuousClock.now
        log.notice("Suggestions : requête n°\(number) pour « \(text, privacy: .public) »")
        do {
            let found = try await fetchSuggestions(text)
            log.notice("Suggestions : réponse n°\(number) en \(started.duration(to: .now).milliseconds) ms (\(found.count) suggestions)")
            if suggestionCache.count >= Self.cacheLimit { suggestionCache.removeAll() }
            suggestionCache[text] = found
            // Le texte a pu changer pendant la requête : on n'affiche que des suggestions à jour.
            guard !Task.isCancelled, suggestionText == text else { return }
            suggestions = found
        } catch {
            // Annulée ou en échec : les suggestions ne sont qu'une aide, on n'affiche pas d'erreur.
            log.notice("Suggestions : requête n°\(number) \(Task.isCancelled ? "annulée" : "en échec", privacy: .public) après \(started.duration(to: .now).milliseconds) ms")
        }
    }
}
