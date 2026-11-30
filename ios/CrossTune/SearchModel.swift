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
/// le vérifie à la compilation ; les appels Kotlin (`searchSongs`) tournent ailleurs et leur
/// résultat revient ici, sur le fil principal, après le `await`.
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

    /// Le texte de la barre de recherche (lié à `.searchable`).
    var query = "" {
        didSet { if query.isEmpty { suggestions = [] } }
    }
    private(set) var state: State = .idle
    /// Les suggestions pour le texte en cours de saisie.
    private(set) var suggestions: [String] = []

    /// Le dernier texte recherché. Les suggestions ne sont pas rechargées pour lui : sinon, toucher
    /// une suggestion (qui change `query`) les ferait réapparaître par-dessus les résultats.
    private var lastSearchedText: String?

    /// La recherche en cours, pour l'annuler si une autre commence avant qu'elle finisse.
    private var searchTask: Task<Void, Never>?

    /// Le nombre de requêtes de suggestions parties vers YouTube (journal et mesures de saisie).
    @ObservationIgnored private(set) var suggestionRequests = 0
    @ObservationIgnored private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Search")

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
        searchTask?.cancel()
        state = .loading
        searchTask = Task {
            do {
                // Fonction Kotlin `suspend fun searchSongs(query)` : SKIE en fait un `async throws`.
                let items = try await searchSongs(query: text)
                state = items.isEmpty ? .empty : .results(items)
            } catch is CancellationError {
                // Une recherche plus récente a pris la place de celle-ci : on ne touche à rien.
            } catch {
                state = .failure(error.localizedDescription)
            }
        }
    }

    /// Charge les suggestions pour `text`, après une courte pause.
    ///
    /// Appelée par `.task(id: query)` de la vue : SwiftUI annule la tâche précédente à chaque
    /// lettre tapée. La pause de 250 ms évite donc d'envoyer une requête par lettre : seule la
    /// dernière, après un temps d'arrêt, arrive jusqu'à YouTube.
    func loadSuggestions(for text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != lastSearchedText else {
            suggestions = []
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(250))
            suggestionRequests += 1
            let number = suggestionRequests
            let started = ContinuousClock.now
            log.notice("Suggestions : requête n°\(number) pour « \(text, privacy: .public) »")
            do {
                let found = try await searchSuggestions(query: text)
                log.notice("Suggestions : réponse n°\(number) en \(started.duration(to: .now).milliseconds) ms (\(found.count) suggestions)")
                // Le texte a pu changer pendant l'attente : on n'affiche que des suggestions à jour.
                if query.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                    suggestions = found
                }
            } catch {
                log.notice("Suggestions : requête n°\(number) \(Task.isCancelled ? "annulée" : "en échec", privacy: .public) après \(started.duration(to: .now).milliseconds) ms")
                throw error
            }
        } catch {
            // Annulée ou en échec : les suggestions ne sont qu'une aide, on n'affiche pas d'erreur.
        }
    }
}
