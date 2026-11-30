// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import AVFoundation
import OSLog

/// Ce que le lecteur demande à la session audio. Un protocole pour que les tests lui passent une
/// fausse session, qu'ils activent quand ils le veulent (CrossTuneTests/SessionFirstTests.swift).
protocol AudioSessionActivating: Sendable {
    /// Règle la catégorie `.playback` (sans attendre).
    func configure()
    /// Active la session et revient **une fois la demande faite à iOS** : vrai si elle est active.
    func activate() async -> Bool
}

/// La session audio de l'app (`AVAudioSession`), réglée **hors du fil principal**.
///
/// Pourquoi : `setCategory` et `setActive` passent par le service audio d'iOS (un autre processus)
/// et peuvent attendre longtemps sa réponse. Sur le fil principal, l'écran ne répondrait plus
/// pendant ce temps ; Xcode le signale (« This method can lead to UI unresponsiveness if called on
/// the main thread »). Mesuré au simulateur : `setCategory` 24 à 73 ms au lancement.
///
/// Tout passe donc par une **file série** à part (`queue`) : les demandes y sont exécutées une par
/// une, dans l'ordre d'arrivée. La catégorie, demandée au lancement, est donc toujours réglée avant
/// la première activation.
///
/// **Règle** (régression trouvée sur l'iPhone, voir `SessionFirstStarter`) : `activate()` est
/// attendue avant chaque `AVPlayer.play()`. iOS ne fait d'une app l'app « Lecture en cours »
/// (écran verrouillé, Dynamic Island, Centre de contrôle) que si sa session `.playback` est active
/// quand le son démarre ; lancer AVPlayer pendant que l'activation est encore en route sur la file
/// ne suffit pas. Et l'activation est redemandée à chaque lecture, sans se fier à un « déjà
/// active » gardé de notre côté : iOS peut désactiver la session sans nous prévenir (app suspendue
/// en pause, par exemple), et un `setActive(true)` sur une session déjà active ne coûte presque rien.
final class AudioSession: AudioSessionActivating, @unchecked Sendable {
    // @unchecked Sendable : aucun état modifiable ; tout passe par `queue`.

    static let shared = AudioSession()

    private let queue = DispatchQueue(label: "dev.accomplished.crosstune.audio-session", qos: .userInitiated)
    private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Player")

    private init() {
        // Rare : le service audio d'iOS a redémarré. La session est à refaire entièrement ; la
        // prochaine lecture la réactivera.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(), queue: nil
        ) { [self] _ in
            log.error("Services audio redémarrés : session reconfigurée")
            configure()
        }
    }

    /// `.playback` : le son joue même avec le bouton silencieux de l'iPhone activé, et, avec
    /// `UIBackgroundModes` = `audio` (project.yml), continue quand l'app passe en arrière-plan ou
    /// que l'iPhone se verrouille. Au lancement, et si iOS relance son service audio.
    func configure() {
        queue.async { [self] in
            let started = ContinuousClock.now
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                log.notice("Session audio : catégorie lecture réglée en \(started.duration(to: .now).preciseMilliseconds, format: .fixed(precision: 1)) ms (hors du fil principal)")
            } catch {
                log.error("Session audio : \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Prévient iOS qu'on va jouer du son (coupe la musique d'une autre app, par exemple). Le
    /// travail se fait sur `queue` ; l'appelant attend (`await`) sans bloquer le fil principal.
    func activate() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let started = ContinuousClock.now
                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                    log.notice("Session audio : active en \(started.duration(to: .now).preciseMilliseconds, format: .fixed(precision: 1)) ms (hors du fil principal)")
                    continuation.resume(returning: true)
                } catch {
                    log.error("Activation de la session audio : \(error.localizedDescription, privacy: .public)")
                    continuation.resume(returning: false)
                }
            }
        }
    }
}
