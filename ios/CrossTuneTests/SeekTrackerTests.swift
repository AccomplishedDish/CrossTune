// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import Testing
@testable import CrossTune

// Les règles des déplacements dans un titre (SeekTracker.swift), sans AVPlayer.

struct SeekTrackerTests {
    let a = UUID()
    let b = UUID()

    // Règle 1 : un seul déplacement actif, le dernier gagne.

    @Test func leDernierDeplacementGagneEtAnnuleLePrecedent() {
        var seeks = SeekTracker()
        let first = seeks.request(30, entryID: a, trackReady: true)
        let second = seeks.request(90, entryID: a, trackReady: true)
        #expect(first.cancelled == nil)
        #expect(second.cancelled == first.request)
        #expect(seeks.active == second.request)
        // AVPlayer signale la fin du premier (interrompu) : elle ne touche à rien.
        #expect(seeks.finished(first.request.number) == .stale)
        #expect(seeks.active == second.request)
        #expect(!seeks.acceptsPlaybackPosition)
        #expect(seeks.finished(second.request.number) == .current(second.request))
        #expect(seeks.active == nil)
        #expect(seeks.acceptsPlaybackPosition)
    }

    @Test func vingtDeplacementsRapidesNeLaissentQueLeDernier() {
        var seeks = SeekTracker()
        var requests: [SeekTracker.Request] = []
        for i in 0..<20 { requests.append(seeks.request(Double(i * 5), entryID: a, trackReady: true).request) }
        // Les fins arrivent dans le désordre : seule celle du dernier compte.
        for request in requests.shuffled() where request != requests.last {
            #expect(seeks.finished(request.number) == .stale)
        }
        #expect(seeks.finished(requests[19].number) == .current(requests[19]))
        #expect(seeks.active == nil)
    }

    @Test func uneFinEnDoubleEstIgnoree() {
        var seeks = SeekTracker()
        let request = seeks.request(30, entryID: a, trackReady: true).request
        #expect(seeks.finished(request.number) == .current(request))
        #expect(seeks.finished(request.number) == .stale)
    }

    // Règle 2 : pendant le glissement, la lecture ne fait pas bouger la position affichée.

    @Test func pendantLeGlissementLaLectureNeBougePasLaPosition() {
        var seeks = SeekTracker()
        #expect(seeks.acceptsPlaybackPosition)
        seeks.beginScrub(entryID: a, at: 12)
        #expect(!seeks.acceptsPlaybackPosition)
        seeks.moveScrub(to: 40)
        seeks.moveScrub(to: 75)
        #expect(seeks.scrub?.position == 75)
        // Un seul déplacement, vers la position du doigt, quand il se lève.
        #expect(seeks.endScrub(currentEntryID: a) == 75)
        #expect(seeks.scrub == nil)
        #expect(seeks.acceptsPlaybackPosition)
    }

    @Test func leverLeDoigtSansGlissementNeDeplaceRien() {
        var seeks = SeekTracker()
        #expect(seeks.endScrub(currentEntryID: a) == nil)
        seeks.moveScrub(to: 50)
        #expect(seeks.scrub == nil)
    }

    // Règle 3 : un déplacement ne s'applique jamais à un autre titre.

    @Test func changerDeTitreAnnuleLeDeplacementEnCours() {
        var seeks = SeekTracker()
        let request = seeks.request(120, entryID: a, trackReady: true).request
        let change = seeks.trackChanged(to: b)
        #expect(change.cancelled == request)
        #expect(seeks.active == nil)
        // La fin du déplacement, arrivée après le changement de titre, est ignorée.
        #expect(seeks.finished(request.number) == .stale)
    }

    @Test func unDeplacementEnAttenteNePartPasSurUnAutreTitre() {
        var seeks = SeekTracker()
        _ = seeks.request(80, entryID: a, trackReady: false)
        #expect(seeks.isWaitingForTrack)
        // La piste d'un autre titre devient prête : rien à envoyer.
        #expect(seeks.trackBecameReady(entryID: b) == nil)
        _ = seeks.trackChanged(to: b)
        #expect(seeks.active == nil)
        #expect(seeks.trackBecameReady(entryID: b) == nil)
    }

    @Test func unGlissementCommenceSurUnTitreNeDeplacePasLeSuivant() {
        var seeks = SeekTracker()
        seeks.beginScrub(entryID: a, at: 10)
        seeks.moveScrub(to: 100)
        let change = seeks.trackChanged(to: b)
        #expect(change.cancelledScrub)
        // Le doigt continue de bouger puis se lève : rien ne part.
        seeks.moveScrub(to: 120)
        #expect(seeks.endScrub(currentEntryID: b) == nil)
    }

    @Test func unGlissementTermineSurUnAutreTitreNeDeplaceRien() {
        var seeks = SeekTracker()
        seeks.beginScrub(entryID: a, at: 10)
        seeks.moveScrub(to: 100)
        // Le titre a changé sans que `trackChanged` ait été appelé (par prudence).
        #expect(seeks.endScrub(currentEntryID: b) == nil)
    }

    @Test func leMemeTitreGardeSonDeplacement() {
        var seeks = SeekTracker()
        let request = seeks.request(50, entryID: a, trackReady: true).request
        #expect(seeks.trackChanged(to: a).cancelled == nil)
        #expect(seeks.active == request)
    }

    // Règle 4 : un déplacement demandé pendant le chargement part dès que la piste est prête.

    @Test func unDeplacementPendantLeChargementPartQuandLaPisteEstPrete() {
        var seeks = SeekTracker()
        _ = seeks.request(20, entryID: a, trackReady: false)
        let last = seeks.request(60, entryID: a, trackReady: false).request
        // Pas encore envoyé : une fin signalée maintenant ne peut pas être la sienne.
        #expect(seeks.finished(last.number) == .stale)
        #expect(seeks.trackBecameReady(entryID: a) == last)
        // Une seule fois.
        #expect(seeks.trackBecameReady(entryID: a) == nil)
        #expect(seeks.finished(last.number) == .current(last))
    }

    @Test func lesNumerosCroissentDUnTitreALAutre() {
        var seeks = SeekTracker()
        let first = seeks.request(10, entryID: a, trackReady: true).request
        _ = seeks.trackChanged(to: b)
        let second = seeks.request(10, entryID: b, trackReady: true).request
        #expect(second.number > first.number)
        #expect(seeks.finished(first.number) == .stale)
    }
}
