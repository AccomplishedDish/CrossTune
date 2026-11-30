// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import Testing
@testable import CrossTune

// Les suggestions de la recherche (SearchModel) : attente après la dernière lettre, annulation,
// cache, texte vide. Sans réseau : une fausse fonction de suggestions qui note chaque demande.

/// La fausse fonction Kotlin : répond « <texte> 1 », « <texte> 2 » après `latency`.
private final class FakeSuggestions: @unchecked Sendable {
    // @unchecked Sendable : `requested` est protégé par `lock`.
    private let lock = NSLock()
    private var _requested: [String] = []
    let latency: Duration

    init(latency: Duration = .zero) { self.latency = latency }

    var requested: [String] { lock.withLock { _requested } }

    func fetch(_ text: String) async throws -> [String] {
        lock.withLock { _requested.append(text) }
        if latency > .zero { try await Task.sleep(for: latency) }
        return ["\(text) 1", "\(text) 2"]
    }
}

@MainActor
struct SearchModelTests {
    /// Une attente courte pour des tests rapides ; les pauses des tests en sont des multiples.
    static let delay: Duration = .milliseconds(40)

    private func model(_ fake: FakeSuggestions) -> SearchModel {
        SearchModel(
            fetchSuggestions: { try await fake.fetch($0) },
            fetchSongs: { _ in [] },
            suggestionDelay: Self.delay
        )
    }

    /// Tape `text` lettre par lettre, une toutes les `every`.
    private func type(_ text: String, into model: SearchModel, every: Duration = .milliseconds(5)) async {
        for end in text.indices.dropFirst().map({ $0 }) + [text.endIndex] {
            model.query = String(text[..<end])
            try? await Task.sleep(for: every)
        }
    }

    private func settle() async { try? await Task.sleep(for: Self.delay * 4) }

    @Test func uneSaisieRapideNEnvoieQuUneRequete() async {
        let fake = FakeSuggestions()
        let model = model(fake)
        await type("daft punk", into: model)
        await settle()
        #expect(fake.requested == ["daft punk"])
        #expect(model.suggestions == ["daft punk 1", "daft punk 2"])
    }

    @Test func chaquePauseEnvoieUneRequete() async {
        let fake = FakeSuggestions()
        let model = model(fake)
        await type("daft", into: model)
        await settle()
        await type("daft punk", into: model)
        await settle()
        #expect(fake.requested == ["daft", "daft punk"])
    }

    @Test func unTexteVideNEnvoieRienEtEffaceLesSuggestions() async {
        let fake = FakeSuggestions()
        let model = model(fake)
        await type("abc", into: model)
        await settle()
        model.query = "   "
        await settle()
        model.query = ""
        await settle()
        #expect(fake.requested == ["abc"])
        #expect(model.suggestions.isEmpty)
    }

    @Test func unEspaceALaFinNeRelanceRien() async {
        let fake = FakeSuggestions()
        let model = model(fake)
        await type("daft", into: model)
        await settle()
        model.query = "daft "
        await settle()
        #expect(fake.requested == ["daft"])
        #expect(model.suggestions == ["daft 1", "daft 2"])
    }

    @Test func unEspacePendantLaSaisieRelanceLAttente() async {
        let fake = FakeSuggestions()
        let model = model(fake)
        // « daft », espace, « p » : chaque pas un peu plus court que l'attente, mais « daft » puis
        // « daft␣ » ensemble la dépassent. L'espace doit relancer l'attente : une seule requête.
        model.query = "daft"
        try? await Task.sleep(for: Self.delay * 0.7)
        model.query = "daft "
        try? await Task.sleep(for: Self.delay * 0.7)
        model.query = "daft p"
        await settle()
        #expect(fake.requested == ["daft p"])
    }

    @Test func unTexteDejaVuSertLeCacheSansRequete() async {
        let fake = FakeSuggestions()
        let model = model(fake)
        await type("daft punk", into: model)
        await settle()
        // Effacer deux lettres (texte jamais demandé), puis les retaper (texte déjà vu).
        model.query = "daft pun"
        model.query = "daft pu"
        await settle()
        #expect(fake.requested == ["daft punk", "daft pu"])
        model.query = "daft pun"
        model.query = "daft punk"
        // Aussitôt, sans attendre : le cache répond.
        #expect(model.suggestions == ["daft punk 1", "daft punk 2"])
        await settle()
        #expect(fake.requested == ["daft punk", "daft pu"])
    }

    @Test func uneLettreAnnuleLaRequeteEnCours() async {
        // La réponse met plus longtemps que l'attente : la lettre suivante arrive pendant la requête.
        let fake = FakeSuggestions(latency: Self.delay * 3)
        let model = model(fake)
        model.query = "da"
        try? await Task.sleep(for: Self.delay * 2)
        #expect(fake.requested == ["da"])
        model.query = "daf"
        try? await Task.sleep(for: Self.delay * 8)
        // La réponse de « da », annulée, n'a pas été affichée ni gardée : celle de « daf » l'est.
        #expect(fake.requested == ["da", "daf"])
        #expect(model.suggestions == ["daf 1", "daf 2"])
        model.query = "da"
        await settle()
        #expect(fake.requested == ["da", "daf", "da"])
    }

    @Test func toucherUneSuggestionNeRelancePasLesSuggestions() async {
        let fake = FakeSuggestions()
        let model = model(fake)
        await type("daft p", into: model)
        await settle()
        model.search("daft punk")
        await settle()
        #expect(fake.requested == ["daft p"])
        #expect(model.suggestions.isEmpty)
    }
}
