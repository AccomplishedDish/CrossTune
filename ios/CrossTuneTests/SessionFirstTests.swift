// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import Shared
import Testing
@testable import CrossTune

// La règle « session audio active d'abord, AVPlayer ensuite » (SessionFirstStarter.swift).
// Régression du 30 nov. 2026 : la session s'activait sur une file à part sans être attendue, AVPlayer
// partait avant elle, et l'iPhone ne montrait plus CrossTune sur l'écran verrouillé ni dans la
// Dynamic Island. Ici, une fausse session ne s'active que quand le test le décide.

/// Une session audio dont l'activation reste en attente jusqu'à `finishActivation()`.
@MainActor
private final class FakeSession: AudioSessionActivating {
    private(set) var activations = 0
    private(set) var isActive = false
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    nonisolated func configure() {}

    func activate() async -> Bool {
        activations += 1
        return await withCheckedContinuation { waiting.append($0) }
    }

    func finishActivation() {
        isActive = true
        waiting.forEach { $0.resume(returning: true) }
        waiting = []
    }
}

/// Attend (au plus `timeout`) que `condition` devienne vraie.
@MainActor
private func waitUntil(_ timeout: Duration = .seconds(2), _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
}

@MainActor
struct SessionFirstStarterTests {
    @Test func laLectureAttendLaSessionActive() async throws {
        let session = FakeSession()
        let starter = SessionFirstStarter(session: session)
        var played: [Bool] = []
        starter.start(stillWanted: { true }, play: { active in
            // Au moment où la lecture part, la session doit déjà être active.
            #expect(session.isActive)
            played.append(active)
        })
        try await waitUntil { session.activations == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(played.isEmpty, "la lecture est partie avant la session")
        session.finishActivation()
        try await waitUntil { !played.isEmpty }
        #expect(played == [true])
    }

    /// Pause (ou titre changé) pendant l'activation : rien ne part.
    @Test func uneDemandeAnnuleeNeLancePasLaLecture() async throws {
        let session = FakeSession()
        let starter = SessionFirstStarter(session: session)
        var played = 0
        starter.start(stillWanted: { true }, play: { _ in played += 1 })
        try await waitUntil { session.activations == 1 }
        starter.cancel()
        session.finishActivation()
        try await Task.sleep(for: .milliseconds(100))
        #expect(played == 0)
    }

    /// Deux demandes de suite (« Suivant » deux fois) : seule la dernière lance la lecture.
    @Test func seuleLaDerniereDemandeJoue() async throws {
        let session = FakeSession()
        let starter = SessionFirstStarter(session: session)
        var played: [String] = []
        starter.start(stillWanted: { true }, play: { _ in played.append("première") })
        starter.start(stillWanted: { true }, play: { _ in played.append("seconde") })
        try await waitUntil { session.activations == 2 }
        session.finishActivation()
        try await waitUntil { !played.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(played == ["seconde"])
    }

    /// L'intention de jouer a changé pendant l'activation : rien ne part.
    @Test func plusVouluePlusLancee() async throws {
        let session = FakeSession()
        let starter = SessionFirstStarter(session: session)
        var wanted = true
        var played = 0
        starter.start(stillWanted: { wanted }, play: { _ in played += 1 })
        try await waitUntil { session.activations == 1 }
        wanted = false
        session.finishActivation()
        try await Task.sleep(for: .milliseconds(100))
        #expect(played == 0)
    }
}

@MainActor
struct PlayerSessionFirstTests {
    /// Le vrai lecteur : l'adresse arrive, la piste est donnée à AVPlayer, mais tant que la session
    /// n'est pas active, AVPlayer reste à l'arrêt (vitesse 0). Avant le correctif, `playImmediately`
    /// partait aussitôt, sans attendre l'activation.
    @Test func leLecteurNeDemarrePasAvantLaSession() async throws {
        let session = FakeSession()
        let player = PlayerController(
            queue: QueueModel(
                fetchRadio: { _ in
                    try await Task.sleep(for: .seconds(3600))
                    return RadioPage(items: [], continuation: nil)
                },
                fetchMoreRadio: { _ in RadioPage(items: [], continuation: nil) }
            ),
            lyrics: LyricsModel(fetch: { _ in nil }),
            fetchStream: { id in
                // Une adresse locale où rien ne répond : la piste ne jouera jamais vraiment, mais
                // AVPlayer passe bien en vitesse 1 dès qu'on lui demande de jouer.
                AudioStream(
                    videoId: id, url: "http://127.0.0.1:9/\(id).m4a", headers: [:], itag: 140,
                    mimeType: "audio/mp4", bitrate: 128_000, contentLength: 1_000_000,
                    durationMs: 200_000, expiresAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000,
                    clientName: "TEST", fromCache: false, fetchMs: 0, checkMs: 0, tokenMs: 0,
                    decipherMs: 0, steps: [], attempts: []
                )
            },
            audioSession: session
        )
        player.playFromSearch(SearchResultItem(
            videoId: "a", title: "Titre a", artists: ["Artiste"], albumName: "",
            durationSeconds: 200, durationText: "3:20", thumbnailUrl: ""
        ))
        // La piste est prête à partir : la lecture a été demandée, la session est en cours d'activation.
        try await waitUntil { session.activations >= 1 }
        #expect(session.activations == 1)
        try await Task.sleep(for: .milliseconds(200))
        #expect(player.playerRate == 0, "AVPlayer joue avant que la session soit active")
        #expect(!session.isActive)
        session.finishActivation()
        // Une fois la session active, la lecture part (si la piste n'a pas déjà échoué entre-temps,
        // ce qui ne dépend pas de la règle testée).
        try await waitUntil(.milliseconds(500)) { player.playerRate > 0 }
        if player.playerRate > 0 { #expect(session.isActive) }
        player.pause()
    }
}
