// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import Shared
import Testing
@testable import CrossTune

// Le démarrage d'un titre (StartupGate.swift) : la radio et la préparation des autres titres
// attendent le premier son. Sans réseau : la radio, l'adresse et les paroles sont de fausses fonctions.

private func song(_ id: String) -> SearchResultItem {
    SearchResultItem(
        videoId: id, title: "Titre \(id)", artists: ["Artiste"], albumName: "",
        durationSeconds: 200, durationText: "3:20", thumbnailUrl: ""
    )
}

/// L'ordre des appels aux fausses fonctions réseau.
@MainActor
private final class CallLog {
    var calls: [String] = []
    func add(_ call: String) { calls.append(call) }
}

/// Un lecteur dont la radio ne répond jamais (elle note seulement qu'on l'a demandée) et dont
/// l'adresse audio est donnée par `stream`.
@MainActor
private func makePlayer(_ log: CallLog, stream: @escaping @MainActor (String) async throws -> AudioStream) -> PlayerController {
    let queue = QueueModel(
        fetchRadio: { id in
            log.add("radio \(id)")
            try await Task.sleep(for: .seconds(3600))
            return RadioPage(items: [], continuation: nil)
        },
        fetchMoreRadio: { _ in RadioPage(items: [], continuation: nil) }
    )
    let lyrics = LyricsModel(fetch: { _ in nil })
    return PlayerController(queue: queue, lyrics: lyrics, fetchStream: stream)
}

@MainActor
struct PlayerStartupTests {
    /// Le bug mesuré : la radio (deux requêtes `next`) partait avant l'adresse du son et lui
    /// disputait le réseau. L'adresse doit être demandée la première, et la radio pas avant le
    /// premier son (ici, il ne vient jamais : l'adresse reste en attente).
    @Test func leDemarrageNAttendPasLaRadio() async throws {
        let log = CallLog()
        let player = makePlayer(log) { id in
            log.add("adresse \(id)")
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        }
        player.playFromSearch(song("a"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(log.calls == ["adresse a"])
        #expect(player.status == .loading)
        // La radio reste due : elle partira au premier son.
        #expect(player.queue.hasRadio)
    }

    /// Si le titre échoue, la radio n'a plus à attendre : elle part (la file pourra continuer).
    @Test func laRadioPartQuandLeTitreEchoue() async throws {
        let log = CallLog()
        struct Refus: Error {}
        let player = makePlayer(log) { id in
            log.add("adresse \(id)")
            throw Refus()
        }
        player.playFromSearch(song("a"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(log.calls == ["adresse a", "radio a"])
        if case .failed = player.status {} else { Issue.record("état \(player.status), échec attendu") }
    }
}

// `#expect` ne peut pas appeler une fonction `mutating` (qui modifie `gate`) : on garde d'abord
// son résultat dans une constante.
struct StartupGateTests {
    @Test func sansTitreQuiDemarreLeTravailPartTouteDeSuite() {
        var gate = StartupGate()
        let r1 = gate.run(.prepare)
        #expect(r1)
        let r2 = gate.run(.refillRadio)
        #expect(r2)
    }

    @Test func pendantLeDemarrageLeTravailAttendPuisPartDansLOrdre() {
        var gate = StartupGate()
        let seed = UUID()
        gate.trackLoading()
        let r3 = gate.run(.radio(seed: seed))
        #expect(!r3)
        let r4 = gate.run(.prepare)
        #expect(!r4)
        let r5 = gate.run(.prepare)
        #expect(!r5)
        let r6 = gate.trackStarted()
        #expect(r6 == [.radio(seed: seed), .prepare])
        let r7 = gate.run(.prepare)
        #expect(r7)
        let r8 = gate.trackStarted()
        #expect(r8.isEmpty)
    }

    @Test func uneNouvelleRadioRemplaceCelleQuiAttend() {
        var gate = StartupGate()
        let first = UUID(), second = UUID()
        gate.trackLoading()
        _ = gate.run(.radio(seed: first))
        _ = gate.run(.refillRadio)
        _ = gate.run(.radio(seed: second))
        let r9 = gate.trackStarted()
        #expect(r9 == [.refillRadio, .radio(seed: second)])
    }

    /// « Suivant » pendant le démarrage du premier titre : la radio demandée reste due.
    @Test func unNouveauChargementGardeLeTravailDu() {
        var gate = StartupGate()
        let seed = UUID()
        gate.trackLoading()
        _ = gate.run(.radio(seed: seed))
        gate.trackLoading()
        let r10 = gate.trackStarted()
        #expect(r10 == [.radio(seed: seed)])
    }

    @Test func uneNouvelleFileOublieLeTravailDeLAncienne() {
        var gate = StartupGate()
        gate.trackLoading()
        _ = gate.run(.prepare)
        gate.forgetWaiting()
        let r11 = gate.trackStarted()
        #expect(r11.isEmpty)
    }
}

@MainActor
struct PlayerFailureTests {
    /// Cinq titres dont aucun ne se lit : la lecture passe seule au 2e puis au 3e, et s'arrête là
    /// (3 échecs de suite), sans boucler.
    @Test func unTitreEnEchecPasseAuSuivantSansBoucler() async throws {
        let log = CallLog()
        struct Refus: Error {}
        let player = makePlayer(log) { _ in throw Refus() }
        player.failureSkipDelay = .milliseconds(20)
        for id in ["a", "b", "c", "d", "e"] { player.addToQueue(song(id)) }
        try await Task.sleep(for: .milliseconds(600))
        #expect(player.current?.videoId == "c")
        if case .failed = player.status {} else { Issue.record("état \(player.status), échec attendu") }
        #expect(player.failureNotice?.contains("lecture arrêtée") == true)
        // Toujours arrêté un peu plus tard.
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.current?.videoId == "c")
    }

    /// « Suivant » touché par l'utilisateur après l'arrêt : un nouvel échec passe de nouveau au suivant.
    @Test func unChoixDeLUtilisateurRemetLeCompteAZero() async throws {
        let log = CallLog()
        struct Refus: Error {}
        let player = makePlayer(log) { _ in throw Refus() }
        player.failureSkipDelay = .milliseconds(20)
        for id in ["a", "b", "c", "d", "e"] { player.addToQueue(song(id)) }
        try await Task.sleep(for: .milliseconds(600))
        player.next()
        try await Task.sleep(for: .milliseconds(400))
        #expect(player.current?.videoId == "e")
    }
}
