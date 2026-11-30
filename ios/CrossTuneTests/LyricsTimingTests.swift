// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import Shared
import Testing
@testable import CrossTune

// La ligne de paroles en cours (LyricsTiming) et le chargement des paroles (LyricsModel), sans
// réseau : de fausses paroles, et une fausse fonction de chargement.

private func song(_ id: String) -> SearchResultItem {
    SearchResultItem(
        videoId: id, title: "Titre \(id)", artists: ["Artiste"], albumName: "",
        durationSeconds: 200, durationText: "3:20", thumbnailUrl: ""
    )
}

private func synced(_ starts: [Int64]) -> Lyrics {
    Lyrics(
        lines: starts.enumerated().map { LyricsLine(startMs: $1, text: "Ligne \($0 + 1)") },
        isSynced: true, isInstrumental: false, source: "essai"
    )
}

struct LyricsTimingTests {
    let starts: [Int64] = [12_400, 15_900, 19_050, 24_000, 31_200]

    private func index(_ positionMs: Int64) -> Int? {
        LyricsTiming.currentLineIndex(startsMs: starts, positionMs: positionMs)
    }

    @Test func avantLaPremiereLigneIlNYAPasDeLigneEnCours() {
        #expect(index(0) == nil)
        #expect(index(12_399) == nil)
    }

    @Test func uneLigneCommencePileASonTemps() {
        #expect(index(12_400) == 0)
        #expect(index(15_899) == 0)
        #expect(index(15_900) == 1)
    }

    @Test func entreDeuxLignesCestLaPrecedente() {
        #expect(index(20_000) == 2)
        #expect(index(30_000) == 3)
    }

    @Test func apresLaDerniereLigneElleResteEnCours() {
        #expect(index(31_200) == 4)
        #expect(index(600_000) == 4)
    }

    @Test func sansLignesRienNEstEnCours() {
        #expect(LyricsTiming.currentLineIndex(startsMs: [], positionMs: 5_000) == nil)
    }

    @Test func deuxLignesAuMemeTempsLaSecondeEstEnCours() {
        #expect(LyricsTiming.currentLineIndex(startsMs: [1_000, 5_000, 5_000, 9_000], positionMs: 5_000) == 2)
    }

    @Test func memeResultatQuUnParcoursSimple() {
        // La dichotomie comparée à la recherche la plus simple, sur toutes les positions.
        for position in stride(from: Int64(0), through: 40_000, by: 50) {
            let simple = starts.lastIndex { $0 <= position }
            #expect(index(position) == simple, "position \(position)")
        }
    }
}

@MainActor
struct LyricsModelTests {
    @Test func laLigneEnCoursSuitLaPosition() async throws {
        let model = LyricsModel(fetch: { _ in synced([1_000, 4_000, 8_000]) })
        model.load(for: song("a"))
        try await waitUntil { model.state != .loading }
        #expect(model.currentLineIndex == nil)
        model.update(positionSeconds: 1.05)
        #expect(model.currentLineIndex == 0)
        model.update(positionSeconds: 4.0)
        #expect(model.currentLineIndex == 1)
        // Un déplacement en arrière.
        model.update(positionSeconds: 0.5)
        #expect(model.currentLineIndex == nil)
    }

    /// « Précédent » qui revient au début : la vue des paroles doit revenir tout en haut et se
    /// recentrer, même si la ligne en cours devient « aucune ».
    @Test func unRetourAuDebutRameneLesParolesEnHaut() async throws {
        let model = LyricsModel(fetch: { _ in synced([1_000, 4_000, 8_000]) })
        model.load(for: song("a"))
        try await waitUntil { model.state != .loading }
        model.update(positionSeconds: 9)
        #expect(model.followTarget == .line(2))
        let before = model.resyncCount
        model.seeked(to: 0)
        #expect(model.followTarget == .start)
        #expect(model.resyncCount == before + 1)
        // Même ligne qu'avant (aucune) : un nouveau retour au début recentre quand même.
        model.seeked(to: 0)
        #expect(model.resyncCount == before + 2)
    }

    @Test func lesParolesSontGardeesPourLaSession() async throws {
        var asked: [String] = []
        let model = LyricsModel(fetch: { item in
            asked.append(item.videoId)
            return item.videoId == "b" ? nil : synced([1_000])
        })
        model.load(for: song("a"))
        try await waitUntil { model.state != .loading }
        model.load(for: song("b"))
        try await waitUntil { model.state != .loading }
        #expect(model.state == .notFound)
        model.load(for: song("a"))
        model.load(for: song("b"))
        // Revenir à un titre déjà vu ne redemande rien, même quand il n'avait pas de paroles.
        #expect(asked == ["a", "b"])
        #expect(model.state == .notFound)
    }

    @Test func lesParolesDUnTitreQuittéSontJetees() async throws {
        let model = LyricsModel(fetch: { item in
            if item.videoId == "lent" { try await Task.sleep(for: .milliseconds(200)) }
            return synced([1_000])
        })
        model.load(for: song("lent"))
        model.load(for: song("rapide"))
        try await waitUntil { model.state != .loading }
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.fetchCount == 2)
        if case .synced(let lyrics) = model.state { #expect(lyrics.lines.count == 1) } else { Issue.record("attendu : synchronisées") }
    }

    @Test func uneErreurPermetDeReessayer() async throws {
        var fails = true
        let model = LyricsModel(fetch: { _ in
            if fails { throw URLError(.notConnectedToInternet) }
            return synced([1_000])
        })
        model.load(for: song("a"))
        try await waitUntil { model.state != .loading }
        guard case .failed = model.state else {
            Issue.record("attendu : échec, reçu \(model.state)")
            return
        }
        fails = false
        model.retry()
        try await waitUntil { model.state != .loading }
        #expect(model.state == .synced(synced([1_000])))
    }

    @Test func instrumentalEtSimples() async throws {
        let model = LyricsModel(fetch: { item in
            item.videoId == "i"
                ? Lyrics(lines: [], isSynced: false, isInstrumental: true, source: "essai")
                : Lyrics(lines: [LyricsLine(startMs: 0, text: "Texte")], isSynced: false, isInstrumental: false, source: "essai")
        })
        model.load(for: song("i"))
        try await waitUntil { model.state != .loading }
        #expect(model.state == .instrumental)
        model.load(for: song("p"))
        try await waitUntil { model.state != .loading }
        guard case .plain = model.state else {
            Issue.record("attendu : simples")
            return
        }
        // Pas de ligne en cours pour des paroles simples.
        model.update(positionSeconds: 10)
        #expect(model.currentLineIndex == nil)
    }
}

/// Attend (2 s au plus) que `condition` soit vraie.
@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<200 where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
}
