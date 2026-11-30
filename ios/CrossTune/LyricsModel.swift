// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import Observation
import OSLog
import Shared

/// Comme pour `RadioContinuation` (QueueModel.swift) : les paroles reçues de Kotlin ne changent
/// plus après leur création (que des `val`), on peut donc les passer d'un fil à l'autre. Même
/// raison pour un titre (`SearchResultItem`), envoyé à la fonction Kotlin `lyrics`.
extension Lyrics: @retroactive @unchecked Sendable {}
extension SearchResultItem: @retroactive @unchecked Sendable {}

/// Le calcul de la ligne en cours, à part pour être testé seul (CrossTuneTests/LyricsTimingTests.swift).
enum LyricsTiming {
    /// La place de la ligne en cours à `positionMs` : la dernière dont le début est passé, ou nil
    /// avant la première. `startsMs` est trié (c'est ce que donne `parseLrc` côté Kotlin).
    ///
    /// Recherche « par dichotomie » : on coupe la liste en deux à chaque étape, au lieu de la
    /// parcourir en entier dix fois par seconde.
    static func currentLineIndex(startsMs: [Int64], positionMs: Int64) -> Int? {
        var low = 0
        var high = startsMs.count
        // Invariant : toutes les lignes avant `low` ont commencé ; aucune à partir de `high`.
        while low < high {
            let middle = (low + high) / 2
            if startsMs[middle] <= positionMs { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }
}

/// Les paroles du titre en cours : leur chargement (fonction Kotlin `lyrics`, Lyrics.kt) et la ligne
/// en cours, recalculée à chaque position donnée par `PlayerController` (toutes les 100 ms).
///
/// Les paroles sont gardées en mémoire pour toute la session, par videoId : revenir à un titre
/// (« Précédent », file réordonnée) ne refait pas la recherche.
@MainActor
@Observable
final class LyricsModel {
    enum State: Equatable {
        /// Aucun titre.
        case idle
        case loading
        /// Des lignes avec leurs temps de début.
        case synced(Lyrics)
        /// Des paroles sans temps : un simple texte qui défile.
        case plain(Lyrics)
        /// LRCLIB range ce titre parmi les instrumentaux.
        case instrumental
        /// Personne n'a de paroles pour ce titre.
        case notFound
        /// Pas de réseau, LRCLIB en panne… : on peut réessayer.
        case failed(String)
    }

    private(set) var state: State = .idle
    /// La place de la ligne en cours dans les lignes synchronisées, ou nil.
    private(set) var currentLineIndex: Int?
    /// Change à chaque déplacement dans le titre (barre, « Précédent », toucher d'une ligne,
    /// écran verrouillé) : la vue des paroles se recentre alors tout de suite, même si l'utilisateur
    /// les faisait défiler, ou si la ligne en cours n'a pas changé.
    private(set) var resyncCount = 0

    /// Où la vue des paroles doit se placer.
    enum FollowTarget: Equatable {
        /// Le haut des paroles : on est avant la première ligne (début du titre).
        case start
        case line(Int)
    }

    var followTarget: FollowTarget { currentLineIndex.map { .line($0) } ?? .start }

    @ObservationIgnored private var videoId: String?
    @ObservationIgnored private var item: SearchResultItem?
    /// Les débuts des lignes, en ms (synchronisées seulement).
    @ObservationIgnored private var starts: [Int64] = []
    /// Ce qu'on sait déjà de chaque titre : ses paroles, ou nil quand il n'y en a pas.
    @ObservationIgnored private var cache: [String: Lyrics?] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let fetch: (SearchResultItem) async throws -> Lyrics?
    private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Lyrics")

    /// `fetch` : la fonction Kotlin par défaut ; les tests en passent une fausse.
    init(fetch: @escaping (SearchResultItem) async throws -> Lyrics? = { item in
        try await lyrics(
            videoId: item.videoId, title: item.title, artists: item.artists,
            album: item.albumName, durationSeconds: item.durationSeconds
        )
    }) {
        self.fetch = fetch
    }

    /// Le nombre de demandes faites à Kotlin (pour les tests du cache).
    @ObservationIgnored private(set) var fetchCount = 0

    /// Charge les paroles de `item` (au début de chaque titre). Déjà connues : tout de suite.
    func load(for item: SearchResultItem) {
        guard item.videoId != videoId else { return }
        task?.cancel()
        videoId = item.videoId
        self.item = item
        if let known = cache[item.videoId] {
            show(known, for: item)
            return
        }
        state = .loading
        setLines([])
        fetchCount += 1
        let started = ContinuousClock.now
        task = Task {
            do {
                let found = try await fetch(item)
                try Task.checkCancellation()
                guard videoId == item.videoId else { return }
                cache[item.videoId] = .some(found)
                let ms = (ContinuousClock.now - started) / .milliseconds(1)
                log.notice("Paroles de « \(item.title, privacy: .public) » en \(ms, format: .fixed(precision: 0)) ms : \(Self.describe(found), privacy: .public)")
                show(found, for: item)
            } catch is CancellationError {
                // Un autre titre a été lancé.
            } catch {
                guard videoId == item.videoId else { return }
                log.error("Paroles de « \(item.title, privacy: .public) » : \(error.localizedDescription, privacy: .public)")
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// Après un échec : recommence la recherche du titre en cours.
    func retry() {
        guard let item else { return }
        videoId = nil
        load(for: item)
    }

    /// Recalcule la ligne en cours. Appelée par `PlayerController` à chaque position.
    func update(positionSeconds: Double) {
        guard !starts.isEmpty, positionSeconds.isFinite else { return }
        let positionMs = Int64((positionSeconds * 1000).rounded())
        let index = LyricsTiming.currentLineIndex(startsMs: starts, positionMs: positionMs)
        guard index != currentLineIndex else { return }
        currentLineIndex = index
        // Le journal de vérification : la ligne doit changer juste après son temps de début (au plus
        // 100 ms après, l'intervalle de l'observateur de position), sauf après un déplacement.
        if let index {
            let late = positionMs - starts[index]
            log.info("Paroles : ligne \(index + 1)/\(self.starts.count) (début \(Double(self.starts[index]) / 1000, format: .fixed(precision: 2)) s) à la position \(positionSeconds, format: .fixed(precision: 2)) s, écart \(late) ms")
        } else {
            log.info("Paroles : avant la première ligne (position \(positionSeconds, format: .fixed(precision: 2)) s)")
        }
    }

    /// Un déplacement à `positionSeconds` : la ligne en cours suit, et la vue se recentre.
    func seeked(to positionSeconds: Double) {
        update(positionSeconds: positionSeconds)
        resyncCount += 1
    }

    private func show(_ found: Lyrics?, for item: SearchResultItem) {
        guard let found else {
            state = .notFound
            setLines([])
            return
        }
        if found.isInstrumental {
            state = .instrumental
            setLines([])
        } else if found.isSynced {
            state = .synced(found)
            setLines(found.lines.map(\.startMs))
            // Les temps, pour comparer avec les changements de ligne du journal (pas le texte).
            log.info("Paroles synchronisées : \(found.lines.count) lignes, débuts (s) : \(self.starts.prefix(40).map { String(format: "%.2f", Double($0) / 1000) }.joined(separator: " "), privacy: .public)")
        } else {
            state = .plain(found)
            setLines([])
        }
    }

    private func setLines(_ newStarts: [Int64]) {
        starts = newStarts
        currentLineIndex = nil
    }

    private static func describe(_ found: Lyrics?) -> String {
        guard let found else { return "aucune" }
        if found.isInstrumental { return "instrumental (\(found.source))" }
        return "\(found.lines.count) lignes \(found.isSynced ? "synchronisées" : "simples") (\(found.source))"
    }
}
