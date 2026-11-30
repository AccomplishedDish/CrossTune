// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation

/// Les règles des déplacements dans un titre (barre de progression, écran verrouillé, paroles,
/// « Précédent »), sans AVPlayer, pour les tester seules (CrossTuneTests/SeekTrackerTests.swift).
///
/// `PlayerController` lui demande quoi faire, puis fait le travail avec AVPlayer :
/// 1. **un seul déplacement actif à la fois** : le dernier demandé gagne, les précédents sont
///    annulés (leur fin, quand AVPlayer la signale, ne touche plus à rien) ;
/// 2. **pendant le glissement**, la position affichée est celle du doigt, pas celle de la lecture ;
/// 3. **un déplacement vise un titre** (une place de la file, `entryID`) : il ne s'applique jamais à
///    un autre. Changer de titre annule le déplacement en cours et le glissement ;
/// 4. un déplacement demandé avant que la piste soit prête attend (`isWaitingForTrack`), puis part
///    dès qu'elle l'est, s'il vise toujours ce titre.
struct SeekTracker {
    struct Request: Equatable {
        /// Numéro croissant, pour suivre chaque déplacement dans le journal.
        let number: Int
        let entryID: UUID
        let target: Double
    }

    /// Le glissement en cours : le titre sous le doigt et la position du doigt.
    struct Scrub: Equatable {
        let entryID: UUID
        var position: Double
    }

    /// Ce que dit la fin d'un déplacement signalée par AVPlayer.
    enum Completion: Equatable {
        /// C'est le déplacement actif : il est terminé, la lecture reprend la main sur la position.
        case current(Request)
        /// Un déplacement remplacé ou annulé entre-temps : on l'ignore.
        case stale
    }

    private(set) var lastNumber = 0
    /// Le déplacement actif : en attente de la piste, ou envoyé à AVPlayer.
    private(set) var active: Request?
    /// Vrai tant que `active` attend que la piste soit prête (pas encore envoyé à AVPlayer).
    private(set) var isWaitingForTrack = false
    private(set) var scrub: Scrub?

    /// La position de lecture peut-elle s'afficher ? Non pendant un glissement (règle 2), ni pendant
    /// un déplacement (AVPlayer donne encore l'ancienne position : la barre sauterait en arrière).
    var acceptsPlaybackPosition: Bool { active == nil && scrub == nil }

    // MARK: - Déplacements

    /// Un nouveau déplacement vers `target` sur le titre `entryID`. `trackReady` : la piste de ce
    /// titre peut recevoir un déplacement tout de suite. Renvoie le nouveau déplacement et celui
    /// qu'il annule, s'il y en avait un.
    mutating func request(_ target: Double, entryID: UUID, trackReady: Bool) -> (request: Request, cancelled: Request?) {
        let cancelled = active
        lastNumber += 1
        let request = Request(number: lastNumber, entryID: entryID, target: target)
        active = request
        isWaitingForTrack = !trackReady
        return (request, cancelled)
    }

    /// La piste du titre `entryID` vient d'être prête : le déplacement en attente à envoyer
    /// maintenant, s'il vise ce titre.
    mutating func trackBecameReady(entryID: UUID) -> Request? {
        guard let active, isWaitingForTrack, active.entryID == entryID else { return nil }
        isWaitingForTrack = false
        return active
    }

    /// AVPlayer signale la fin du déplacement `number`.
    mutating func finished(_ number: Int) -> Completion {
        guard let active, active.number == number, !isWaitingForTrack else { return .stale }
        self.active = nil
        return .current(active)
    }

    /// Le titre en cours devient `entryID` (ou aucun) : ce qui visait un autre titre est annulé.
    /// Renvoie le déplacement annulé et dit si un glissement l'a été.
    mutating func trackChanged(to entryID: UUID?) -> (cancelled: Request?, cancelledScrub: Bool) {
        var cancelled: Request?
        if let active, active.entryID != entryID {
            cancelled = active
            self.active = nil
            isWaitingForTrack = false
        }
        var cancelledScrub = false
        if let scrub, scrub.entryID != entryID {
            self.scrub = nil
            cancelledScrub = true
        }
        return (cancelled, cancelledScrub)
    }

    /// Oublie le déplacement actif (une nouvelle piste remplace l'ancienne : relance après un
    /// échec, par exemple), et le glissement sauf si `keepingScrub`.
    mutating func reset(keepingScrub: Bool = false) {
        active = nil
        isWaitingForTrack = false
        if !keepingScrub { scrub = nil }
    }

    // MARK: - Glissement

    /// Le doigt se pose sur la barre, à `position`, pendant que joue le titre `entryID`.
    mutating func beginScrub(entryID: UUID, at position: Double) {
        scrub = Scrub(entryID: entryID, position: position)
    }

    /// Le doigt bouge. Sans effet si le glissement a été annulé (le titre a changé).
    mutating func moveScrub(to position: Double) {
        scrub?.position = position
    }

    /// Le doigt se lève : la position où se déplacer, ou nil si le glissement a été annulé ou ne
    /// visait plus le titre en cours.
    mutating func endScrub(currentEntryID: UUID?) -> Double? {
        defer { scrub = nil }
        guard let scrub, scrub.entryID == currentEntryID else { return nil }
        return scrub.position
    }
}
