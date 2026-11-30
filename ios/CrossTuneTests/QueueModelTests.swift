// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import Shared
import Testing
// `@testable` : les tests voient aussi ce qui est `internal` dans l'app (QueueModel en fait partie).
@testable import CrossTune

// Les tests de la file d'attente, avec Swift Testing (`@Test`, `#expect`), le cadre de test récent
// d'Apple. Lancés par :
//     xcodebuild test -scheme CrossTune -destination 'platform=iOS Simulator,name=iPhone 17'
// Pas de réseau : la radio reçoit de fausses fonctions de chargement.

/// Une chanson factice : seul l'identifiant compte ici, le titre aide à lire les échecs.
private func song(_ id: String) -> SearchResultItem {
    SearchResultItem(
        videoId: id, title: "Titre \(id)", artists: ["Artiste"], albumName: "",
        durationSeconds: 200, durationText: "3:20", thumbnailUrl: ""
    )
}

/// Une file sans radio réelle (les tests qui en ont besoin passent leurs propres fonctions).
@MainActor
private func makeQueue() -> QueueModel {
    QueueModel(
        fetchRadio: { _ in RadioPage(items: [], continuation: nil) },
        fetchMoreRadio: { _ in RadioPage(items: [], continuation: nil) }
    )
}

/// Les identifiants des titres de la file, dans l'ordre.
@MainActor
private func ids(_ queue: QueueModel) -> [String] { queue.entries.map(\.item.videoId) }

@MainActor
struct QueueModelTests {
    @Test func uneNouvelleFileCommenceParLeTitreChoisi() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        #expect(ids(queue) == ["a"])
        #expect(queue.currentIndex == 0)
        #expect(!queue.hasNext)
    }

    @Test func ajouterMetLeTitreEnFin() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        queue.append(song("b"))
        queue.append(song("c"))
        #expect(ids(queue) == ["a", "b", "c"])
        #expect(queue.current?.item.videoId == "a")
        #expect(queue.nextEntry?.item.videoId == "b")
    }

    @Test func ajouterAUneFileVideEnFaitLeTitreEnCours() {
        let queue = makeQueue()
        queue.append(song("a"))
        #expect(queue.current?.item.videoId == "a")
        let other = makeQueue()
        other.playNext(song("b"))
        #expect(other.current?.item.videoId == "b")
    }

    @Test func lireEnsuitePlaceLeTitreJusteApresLeTitreEnCours() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        queue.append(song("b"))
        queue.append(song("c"))
        queue.playNext(song("x"))
        #expect(ids(queue) == ["a", "x", "b", "c"])
        // Le dernier « Lire ensuite » passe devant le précédent.
        queue.playNext(song("y"))
        #expect(ids(queue) == ["a", "y", "x", "b", "c"])
        #expect(queue.current?.item.videoId == "a")
    }

    @Test func lireMaintenantChangeLeTitreEnCoursSansPerdreLaSuite() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        queue.append(song("b"))
        queue.playNow(song("x"))
        #expect(ids(queue) == ["a", "x", "b"])
        #expect(queue.current?.item.videoId == "x")
    }

    @Test func ajouterPasseAvantLesTitresDeLaRadio() async throws {
        let queue = QueueModel(
            fetchRadio: { _ in RadioPage(items: [song("r1"), song("r2")], continuation: nil) },
            fetchMoreRadio: { _ in RadioPage(items: [], continuation: nil) }
        )
        queue.start(with: song("a"))
        try await queue.startRadio(for: song("a"))
        queue.append(song("b"))
        #expect(ids(queue) == ["a", "b", "r1", "r2"])
        #expect(queue.entries.map(\.fromRadio) == [false, false, true, true])
    }

    @Test func retirerEnleveLesTitresChoisisMaisPasLeTitreEnCours() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        ["b", "c", "d"].forEach { queue.append(song($0)) }
        queue.remove(atOffsets: [1, 3])
        #expect(ids(queue) == ["a", "c"])
        // Le titre en cours (place 0) est ignoré.
        queue.remove(atOffsets: [0])
        #expect(ids(queue) == ["a", "c"])
        #expect(queue.current?.item.videoId == "a")
    }

    @Test func retirerUnTitreDejaJoueGardeLeTitreEnCours() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        ["b", "c"].forEach { queue.append(song($0)) }
        _ = queue.advance()
        queue.remove(atOffsets: [0])
        #expect(ids(queue) == ["b", "c"])
        #expect(queue.current?.item.videoId == "b")
        #expect(queue.currentIndex == 0)
    }

    @Test func reordonnerSuitLaConventionDeSwiftUI() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        ["b", "c", "d"].forEach { queue.append(song($0)) }
        // « d » (place 3) remonte juste après le titre en cours : destination 1.
        queue.move(fromOffsets: [3], toOffset: 1)
        #expect(ids(queue) == ["a", "d", "b", "c"])
        // « d » (place 1) descend en dernier : destination = nombre de titres.
        queue.move(fromOffsets: [1], toOffset: 4)
        #expect(ids(queue) == ["a", "b", "c", "d"])
    }

    @Test func reordonnerGardeLeTitreEnCoursMemeSIlChangeDePlace() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        ["b", "c"].forEach { queue.append(song($0)) }
        queue.move(fromOffsets: [0], toOffset: 3)
        #expect(ids(queue) == ["b", "c", "a"])
        #expect(queue.current?.item.videoId == "a")
        #expect(queue.currentIndex == 2)
        #expect(!queue.hasNext)
    }

    @Test func troisTitresReordonnesSEnchainentDansLeNouvelOrdre() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        ["b", "c", "d"].forEach { queue.append(song($0)) }
        queue.move(fromOffsets: [3], toOffset: 1)
        var played = [queue.current!.item.videoId]
        while let next = queue.advance() { played.append(next.item.videoId) }
        #expect(played == ["a", "d", "b", "c"])
    }

    @Test func precedentApres3sRevientAuDebutDuTitre() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        queue.append(song("b"))
        _ = queue.advance()
        #expect(queue.previous(position: 3.5) == .restart)
        #expect(queue.current?.item.videoId == "b")
    }

    @Test func precedentAvant3sRevientAuTitrePrecedent() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        queue.append(song("b"))
        _ = queue.advance()
        guard case .play(let entry) = queue.previous(position: 2.9) else {
            Issue.record("« Précédent » aurait dû revenir au titre précédent")
            return
        }
        #expect(entry.item.videoId == "a")
        #expect(queue.current?.item.videoId == "a")
        // Juste à 3 s, c'est encore le titre précédent (la règle : « dépassé 3 s »).
        _ = queue.advance()
        #expect(queue.previous(position: 3) != .restart)
    }

    @Test func precedentAuPremierTitreRevientAuDebut() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        #expect(queue.previous(position: 1) == .restart)
        #expect(queue.currentIndex == 0)
    }

    @Test func finDeFile() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        queue.append(song("b"))
        #expect(queue.advance()?.item.videoId == "b")
        // Plus rien après « b » : advance() rend nil et « b » reste le titre en cours.
        #expect(queue.advance() == nil)
        #expect(queue.current?.item.videoId == "b")
        #expect(!queue.hasNext)
        // Une file vide n'avance pas non plus.
        #expect(makeQueue().advance() == nil)
    }

    /// « Vider » retire les titres à venir, mais garde le titre en cours et ceux déjà joués :
    /// « Précédent » doit encore y revenir.
    @Test func viderGardeLHistoriquePourPrecedent() {
        let queue = makeQueue()
        queue.start(with: song("a"))
        ["b", "c", "d"].forEach { queue.append(song($0)) }
        _ = queue.advance()
        _ = queue.advance()
        queue.clear()
        #expect(ids(queue) == ["a", "b", "c"])
        #expect(queue.current?.item.videoId == "c")
        #expect(!queue.hasNext)
        #expect(queue.previous(position: 0) == .play(queue.entries[1]))
        #expect(queue.current?.item.videoId == "b")
    }

    @Test func viderGardeLaRadioQuiRemplitDeNouveauLaFile() async throws {
        // La page de la radio attend que le test la libère : « Vider » arrive pendant qu'elle est en route.
        let (gate, open) = AsyncStream<Void>.makeStream()
        let queue = QueueModel(
            fetchRadio: { _ in
                for await _ in gate { break }
                return RadioPage(items: [song("r1"), song("r2")], continuation: nil)
            },
            fetchMoreRadio: { _ in RadioPage(items: [], continuation: nil) }
        )
        queue.start(with: song("a"))
        ["b", "c"].forEach { queue.append(song($0)) }
        let radio = Task { try await queue.startRadio(for: song("a")) }
        while !queue.isLoadingRadio { await Task.yield() }
        queue.clear()
        #expect(ids(queue) == ["a"])
        // La radio n'est pas arrêtée : sa page arrive et remplit la file vidée.
        #expect(queue.hasRadio)
        open.yield()
        #expect(try await radio.value == 2)
        #expect(ids(queue) == ["a", "r1", "r2"])
    }

    /// La radio ne propose pas un titre déjà dans la file : ni un titre choisi à la main, ni un titre
    /// déjà joué, ni deux fois le même dans sa page.
    @Test func laRadioNeProposePasUnTitreDejaDansLaFile() async throws {
        let queue = QueueModel(
            fetchRadio: { _ in RadioPage(items: [song("b"), song("r1"), song("a"), song("r1"), song("r2")], continuation: nil) },
            fetchMoreRadio: { _ in RadioPage(items: [], continuation: nil) }
        )
        queue.start(with: song("a"))
        queue.append(song("b"))
        let added = try await queue.startRadio(for: song("a"))
        #expect(added == 2)
        #expect(ids(queue) == ["a", "b", "r1", "r2"])
    }

    @Test func auDernierTitreSansRadioLaRadioDeCeTitreEstDemandee() async throws {
        var asked: [String] = []
        let queue = QueueModel(
            fetchRadio: { id in
                asked.append(id)
                return RadioPage(items: [song("radio-de-\(id)")], continuation: nil)
            },
            fetchMoreRadio: { _ in RadioPage(items: [], continuation: nil) }
        )
        // Une file faite à la main, sans radio : rien après « b ».
        let first = queue.start(with: song("a"))
        queue.willStartRadio(seed: first.id)
        queue.append(song("b"))
        #expect(!queue.needsRadioForCurrent)
        let last = try #require(queue.advance())
        #expect(queue.needsRadioForCurrent)
        // La radio du dernier titre joué remplit la file : la lecture peut continuer.
        queue.willStartRadio(seed: last.id)
        #expect(!queue.needsRadioForCurrent)
        try await queue.startRadio(for: last.item, seed: last.id)
        #expect(asked == ["b"])
        #expect(queue.nextEntry?.item.videoId == "radio-de-b")
        // Au bout de cette radio, c'est la radio du nouveau dernier titre qui sera demandée.
        _ = queue.advance()
        #expect(queue.needsRadioForCurrent)
    }

    @Test func laRadioRemplitLaFinDeFileEtSArreteSansJetonDeSuite() async throws {
        var morePages = 0
        let queue = QueueModel(
            fetchRadio: { _ in
                RadioPage(items: (1...5).map { song("r\($0)") }, continuation: nil)
            },
            fetchMoreRadio: { _ in
                morePages += 1
                return RadioPage(items: [song("s1")], continuation: nil)
            }
        )
        queue.start(with: song("a"))
        #expect(try await queue.startRadio(for: song("a")) == 5)
        #expect(ids(queue) == ["a", "r1", "r2", "r3", "r4", "r5"])
        #expect(queue.hasRadio)
        // Sans jeton de suite, il n'y a rien à demander.
        #expect(!queue.needsMoreRadio)
        #expect(try await queue.loadMoreRadioIfNeeded() == 0)
        #expect(morePages == 0)
    }

    @Test func uneRadioArriveeApresUnNouveauChoixEstJetee() async throws {
        // Une « barrière » : la réponse de la radio de « a » attend que le test la libère.
        let (gate, open) = AsyncStream<Void>.makeStream()
        let queue = QueueModel(
            fetchRadio: { id in
                if id == "a" { for await _ in gate { break } }
                return RadioPage(items: [song("radio-de-\(id)")], continuation: nil)
            },
            fetchMoreRadio: { _ in RadioPage(items: [], continuation: nil) }
        )
        queue.start(with: song("a"))
        let late = Task { try await queue.startRadio(for: song("a")) }
        while !queue.isLoadingRadio { await Task.yield() }
        // La radio de « a » est en route, mais « b » est choisi avant qu'elle n'arrive.
        queue.start(with: song("b"))
        open.yield()
        #expect(try await late.value == 0)
        try await queue.startRadio(for: song("b"))
        #expect(ids(queue) == ["b", "radio-de-b"])
    }
}
