// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import AVFoundation
import Testing
@testable import CrossTune

struct PlaybackRulesTests {
    /// Le bug : en pause, toucher un autre titre. Le remplacement de la piste fait signaler
    /// « en pause » par AVPlayer pendant le chargement ; le titre doit quand même se lancer.
    @Test func unePauseSignaleePendantLeChargementDUnTitreToucheEstIgnoree() {
        #expect(PlaybackRules.status(after: .paused, current: .loading, intendsToPlay: true) == nil)
    }

    @Test func unePauseVoulueAvantLArriveeDeLAdresseEstGardee() {
        #expect(PlaybackRules.status(after: .paused, current: .loading, intendsToPlay: false) == .paused)
    }

    @Test func unArretPendantLaLectureSAffiche() {
        #expect(PlaybackRules.status(after: .paused, current: .playing, intendsToPlay: true) == .paused)
        #expect(PlaybackRules.status(after: .paused, current: .playing, intendsToPlay: false) == .paused)
    }

    @Test func laFinEtLEchecNeSontPasEcrasesParUnePause() {
        #expect(PlaybackRules.status(after: .paused, current: .ended, intendsToPlay: false) == nil)
        #expect(PlaybackRules.status(after: .paused, current: .failed("x"), intendsToPlay: false) == nil)
        #expect(PlaybackRules.status(after: .waitingToPlayAtSpecifiedRate, current: .failed("x"), intendsToPlay: true) == nil)
    }

    @Test func lectureEtAttente() {
        #expect(PlaybackRules.status(after: .playing, current: .loading, intendsToPlay: true) == .playing)
        #expect(PlaybackRules.status(after: .waitingToPlayAtSpecifiedRate, current: .playing, intendsToPlay: true) == .loading)
    }
}
