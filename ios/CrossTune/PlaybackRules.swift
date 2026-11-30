// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import AVFoundation

/// Des règles du lecteur, à part pour les tester sans AVPlayer (CrossTuneTests/PlaybackRulesTests.swift).
enum PlaybackRules {
    /// Le nouvel état du lecteur quand AVPlayer signale un changement de `timeControlStatus`, ou
    /// nil s'il ne faut rien changer.
    ///
    /// Le piège mesuré : quand on remplace la piste (nouveau titre), AVPlayer signale « en pause »
    /// même si rien n'a changé pour lui (il était déjà en pause). Pendant le chargement d'un titre
    /// qu'on veut jouer (`intendsToPlay`), ce signal ne doit pas passer l'état à « pause » : sinon
    /// le titre touché restait en pause (bug trouvé sur l'iPhone, reproduit au simulateur avec une
    /// adresse en cache).
    static func status(
        after value: AVPlayer.TimeControlStatus,
        current: PlayerController.Status,
        intendsToPlay: Bool
    ) -> PlayerController.Status? {
        switch value {
        case .playing:
            return current == .playing ? nil : .playing
        case .waitingToPlayAtSpecifiedRate:
            if case .failed = current { return nil }
            return current == .loading ? nil : .loading
        case .paused:
            switch current {
            // AVPlayer s'est arrêté pendant la lecture (par nous, ou par iOS) : on l'affiche.
            case .playing: return .paused
            // Pendant le chargement : seulement si l'utilisateur ne veut plus jouer.
            case .loading: return intendsToPlay ? nil : .paused
            // Fin, échec, pause déjà affichée, rien : on garde.
            default: return nil
            }
        @unknown default:
            return nil
        }
    }
}
