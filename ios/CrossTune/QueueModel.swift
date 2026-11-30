// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import Observation
import Shared

/// Swift 6 ne laisse passer d'un fil à l'autre que les valeurs `Sendable` (sans risque d'accès
/// concurrents). Il ne peut pas le savoir pour une classe Kotlin : on l'affirme ici
/// (`@unchecked`), car `RadioContinuation` ne contient que des `val` (rien ne change après sa
/// création) et Kotlin/Native partage ses objets entre fils sans difficulté. Sans cela, le passer à
/// `radioMore` (qui ne tourne pas sur le fil principal) serait refusé à la compilation.
extension RadioContinuation: @retroactive @unchecked Sendable {}

/// Une place dans la file. La même chanson peut y être deux fois (ajoutée deux fois, ou proposée
/// aussi par la radio) : chaque place a donc son propre identifiant, que SwiftUI utilise pour
/// suivre les lignes de la liste quand on les déplace ou les retire.
struct QueueEntry: Identifiable, Equatable {
    let id = UUID()
    let item: SearchResultItem
    /// Vrai pour un titre ajouté par la radio (affiché plus discrètement), faux pour un choix.
    var fromRadio = false

    static func == (a: QueueEntry, b: QueueEntry) -> Bool { a.id == b.id }
}

/// La file d'attente : la liste des titres et la place du titre en cours.
///
/// Rien que de la logique, sans AVPlayer : c'est `PlayerController` qui joue ce que la file lui
/// désigne. Ce découpage permet de tester la file seule (CrossTuneTests/QueueModelTests.swift).
///
/// Les titres déjà joués restent dans la liste, avant `currentIndex` : « Précédent » y revient.
/// Comme dans InterTune (playback/queues/), la radio est une source de titres qui remplit la fin
/// de la file page par page.
@MainActor
@Observable
final class QueueModel {
    /// Ce que doit faire « Précédent ».
    enum PreviousAction: Equatable {
        /// Revenir au début du titre en cours.
        case restart
        /// Passer au titre précédent (déjà devenu le titre en cours de la file).
        case play(QueueEntry)
    }

    /// Au-delà de cette position (en secondes), « Précédent » revient au début du titre.
    static let restartThreshold: Double = 3
    /// Quand il reste ce nombre de titres (ou moins) après le titre en cours, on demande la suite
    /// de la radio.
    static let radioRefillThreshold = 3

    private(set) var entries: [QueueEntry] = []
    /// La place du titre en cours dans `entries`, ou nil si la file est vide.
    private(set) var currentIndex: Int?

    /// La suite de la radio, s'il y en a une. `@ObservationIgnored` : rien à afficher.
    @ObservationIgnored private(set) var radioContinuation: RadioContinuation?
    /// Vrai si une radio alimente la file (même quand on attend sa page suivante).
    private(set) var hasRadio = false
    /// Vrai pendant qu'on demande une page de radio.
    private(set) var isLoadingRadio = false
    /// La place de la file dont la radio en cours est partie (nil : radio lancée sans place).
    @ObservationIgnored private(set) var radioSeedID: UUID?
    /// Change à chaque nouvelle radio : la réponse d'une ancienne radio, arrivée en retard, est jetée.
    @ObservationIgnored private var radioGeneration = 0

    /// Les fonctions Kotlin de la radio (shared/…/Radio.kt), remplaçables dans les tests.
    @ObservationIgnored private let fetchRadio: (String) async throws -> RadioPage
    @ObservationIgnored private let fetchMoreRadio: (RadioContinuation) async throws -> RadioPage

    init(
        fetchRadio: @escaping (String) async throws -> RadioPage = { try await radio(videoId: $0) },
        fetchMoreRadio: @escaping (RadioContinuation) async throws -> RadioPage = { try await radioMore(continuation: $0) }
    ) {
        self.fetchRadio = fetchRadio
        self.fetchMoreRadio = fetchMoreRadio
    }

    // MARK: - Lecture seule

    var current: QueueEntry? { currentIndex.map { entries[$0] } }

    /// Les titres après le titre en cours.
    var upcoming: ArraySlice<QueueEntry> {
        guard let currentIndex else { return entries[...] }
        return entries[(currentIndex + 1)...]
    }

    /// Le titre qui suivra le titre en cours, s'il y en a un.
    var nextEntry: QueueEntry? { upcoming.first }
    var hasNext: Bool { nextEntry != nil }

    /// Le titre joué juste avant le titre en cours, celui où mène « Précédent » au début d'un titre.
    var previousEntry: QueueEntry? {
        guard let currentIndex, currentIndex > 0 else { return nil }
        return entries[currentIndex - 1]
    }

    // MARK: - Actions

    /// Remplace toute la file par `item` (devenu le titre en cours) et arrête l'ancienne radio.
    /// C'est ce que fait un toucher dans la recherche ; `PlayerController` lance ensuite la radio.
    @discardableResult
    func start(with item: SearchResultItem) -> QueueEntry {
        stopRadio()
        let entry = QueueEntry(item: item)
        entries = [entry]
        currentIndex = 0
        return entry
    }

    /// « Lire maintenant » : place `item` juste après le titre en cours et en fait le titre en
    /// cours. Le reste de la file est gardé, à la suite.
    @discardableResult
    func playNow(_ item: SearchResultItem) -> QueueEntry {
        let entry = QueueEntry(item: item)
        let index = (currentIndex ?? -1) + 1
        entries.insert(entry, at: index)
        currentIndex = index
        return entry
    }

    /// « Lire ensuite » : place `item` juste après le titre en cours. File vide : il devient le
    /// titre en cours (à lancer par l'appelant).
    @discardableResult
    func playNext(_ item: SearchResultItem) -> QueueEntry {
        let entry = QueueEntry(item: item)
        guard let currentIndex else {
            entries.append(entry)
            self.currentIndex = entries.count - 1
            return entry
        }
        // Après les autres « Lire ensuite » déjà en attente ? Non : comme Apple Music et InterTune,
        // le dernier choisi passe en premier.
        entries.insert(entry, at: currentIndex + 1)
        return entry
    }

    /// « Ajouter à la file » : à la fin des titres choisis, avant ceux de la radio (sinon il
    /// faudrait écouter toute la radio pour l'atteindre). File vide : il devient le titre en cours.
    @discardableResult
    func append(_ item: SearchResultItem) -> QueueEntry {
        let entry = QueueEntry(item: item)
        guard let currentIndex else {
            entries.append(entry)
            self.currentIndex = entries.count - 1
            return entry
        }
        let firstRadio = entries.indices.dropFirst(currentIndex + 1).first { entries[$0].fromRadio }
        entries.insert(entry, at: firstRadio ?? entries.endIndex)
        return entry
    }

    /// Retire des titres. Le titre en cours ne peut pas être retiré (l'écran de la file ne le
    /// propose pas) : il est ignoré s'il est demandé.
    func remove(atOffsets offsets: IndexSet) {
        let currentID = current?.id
        let removable = offsets.filter { $0 < entries.count && entries[$0].id != currentID }
        entries.remove(atOffsets: IndexSet(removable))
        restoreCurrent(currentID)
    }

    /// Retire une place précise (par son identifiant).
    func remove(_ entry: QueueEntry) {
        guard let index = entries.firstIndex(of: entry) else { return }
        remove(atOffsets: [index])
    }

    /// Déplace des titres, avec les mêmes paramètres que `.onMove` de SwiftUI : `destination` est
    /// la place *avant* le déplacement où les titres doivent atterrir. Le titre en cours reste le
    /// titre en cours, même s'il change de place.
    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let currentID = current?.id
        entries.move(fromOffsets: source, toOffset: destination)
        restoreCurrent(currentID)
    }

    /// Vide la file : retire les titres à venir. Le titre en cours (le son ne s'arrête pas) et les
    /// titres déjà joués restent, pour que « Précédent » y revienne encore. La radio, elle,
    /// continue : sa page suivante viendra remplir la file vidée (`needsMoreRadio`), et une page
    /// déjà en route s'ajoute normalement.
    func clear() {
        guard let currentIndex else {
            entries = []
            return
        }
        entries.removeSubrange((currentIndex + 1)...)
    }

    /// Passe au titre suivant. Renvoie nil en fin de file (le titre en cours ne change pas).
    func advance() -> QueueEntry? {
        guard let currentIndex, currentIndex + 1 < entries.count else { return nil }
        self.currentIndex = currentIndex + 1
        return entries[currentIndex + 1]
    }

    /// « Précédent », selon la position dans le titre en cours (en secondes).
    func previous(position: Double) -> PreviousAction {
        guard let currentIndex, position <= Self.restartThreshold, currentIndex > 0 else {
            return .restart
        }
        self.currentIndex = currentIndex - 1
        return .play(entries[currentIndex - 1])
    }

    /// Fait d'une place de la file le titre en cours (toucher une ligne de l'écran de la file).
    func jump(to entry: QueueEntry) -> QueueEntry? {
        guard let index = entries.firstIndex(of: entry) else { return nil }
        currentIndex = index
        return entry
    }

    /// Après un changement de `entries`, retrouve la place du titre en cours par son identifiant.
    private func restoreCurrent(_ id: UUID?) {
        currentIndex = id.flatMap { id in entries.firstIndex { $0.id == id } }
    }

    // MARK: - Radio

    /// Lance la radio de `item` : ses titres s'ajoutent à la fin de la file. Renvoie le nombre de
    /// titres ajoutés (0 si une autre radio l'a remplacée entre-temps).
    @discardableResult
    func startRadio(for item: SearchResultItem, seed: UUID? = nil) async throws -> Int {
        stopRadio()
        hasRadio = true
        radioSeedID = seed
        let generation = radioGeneration
        return try await loadRadio(generation) { try await self.fetchRadio(item.videoId) }
    }

    /// Demande la page suivante de la radio quand il reste peu de titres. Renvoie le nombre de
    /// titres ajoutés.
    @discardableResult
    func loadMoreRadioIfNeeded() async throws -> Int {
        guard needsMoreRadio, let continuation = radioContinuation else { return 0 }
        return try await loadRadio(radioGeneration) { try await self.fetchMoreRadio(continuation) }
    }

    /// Vrai quand la radio doit donner sa page suivante : peu de titres restants, une suite
    /// existe, et aucune demande en cours.
    var needsMoreRadio: Bool {
        radioContinuation != nil && !isLoadingRadio && upcoming.count <= Self.radioRefillThreshold
    }

    /// Note tout de suite qu'une radio part de `seed` (avant que `startRadio`, lancé dans une
    /// Task, ne commence) : `needsRadioForCurrent` ne doit pas en réclamer une deuxième.
    func willStartRadio(seed: UUID) {
        radioSeedID = seed
        hasRadio = true
    }

    /// Vrai quand la file va s'arrêter faute de titres : rien après le titre en cours, et aucune
    /// radio pour en ajouter (pas de page suivante, aucune demande en cours). Il faut alors lancer
    /// la radio du titre en cours, sauf si elle en est déjà partie (elle n'a plus rien à donner).
    var needsRadioForCurrent: Bool {
        guard let current, upcoming.isEmpty, radioContinuation == nil, !isLoadingRadio else { return false }
        return radioSeedID != current.id
    }

    private func loadRadio(_ generation: Int, _ fetch: () async throws -> RadioPage) async throws -> Int {
        isLoadingRadio = true
        defer { if generation == radioGeneration { isLoadingRadio = false } }
        let page = try await fetch()
        // Pendant l'attente, la file a pu être remplacée ou vidée : cette page ne la concerne plus.
        guard generation == radioGeneration else { return 0 }
        radioContinuation = page.continuation
        // Pas de titre déjà dans la file (choisi à la main, déjà joué, ou donné par une page
        // précédente) : la radio de Kotlin n'écarte que ses propres doublons, pas ceux de la file.
        var known = Set(entries.map(\.item.videoId))
        let added = page.items
            .filter { known.insert($0.videoId).inserted }
            .map { QueueEntry(item: $0, fromRadio: true) }
        entries.append(contentsOf: added)
        return added.count
    }

    #if DEBUG
    func debugStopRadio() { stopRadio() }
    #endif

    private func stopRadio() {
        radioGeneration += 1
        radioContinuation = nil
        hasRadio = false
        isLoadingRadio = false
    }
}
