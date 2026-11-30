// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import AVFoundation
import OSLog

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
/// L'activation n'est pas attendue avant `AVPlayer.play()` : si la lecture part avant, AVPlayer
/// active lui-même la session de l'app (avec la catégorie déjà réglée). L'activation explicite
/// reste utile pour reprendre la main après une interruption (appel, Siri), et elle est lancée dès
/// le toucher d'un titre (`PlayerController.load`), pendant que l'adresse se charge : elle est
/// terminée bien avant le premier son.
final class AudioSession: @unchecked Sendable {
    // @unchecked Sendable : `isActive` n'est lu et modifié que sur `queue`.

    static let shared = AudioSession()

    private let queue = DispatchQueue(label: "dev.accomplished.crosstune.audio-session", qos: .userInitiated)
    private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Player")
    /// Vrai une fois la session activée par nous, faux après une interruption (iOS l'a alors
    /// désactivée) : évite de redemander au service audio une activation déjà faite à chaque lecture.
    private var isActive = false

    private init() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        // Début d'une interruption (appel, Siri, alarme) : iOS a désactivé la session. La pause et
        // la reprise, elles, sont l'affaire de SystemMediaControls.
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) { [self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue { markInactive() }
        }
        // Rare : le service audio d'iOS a redémarré. La session est à refaire entièrement.
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil) { [self] _ in
            log.error("Services audio redémarrés : session reconfigurée")
            markInactive()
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

    /// Prévient iOS qu'on va jouer du son (coupe la musique d'une autre app, par exemple). Avant
    /// chaque lecture ; ne fait rien si la session est déjà active.
    func activate() {
        queue.async { [self] in
            guard !isActive else { return }
            let started = ContinuousClock.now
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                isActive = true
                log.notice("Session audio : activée en \(started.duration(to: .now).preciseMilliseconds, format: .fixed(precision: 1)) ms (hors du fil principal)")
            } catch {
                log.error("Activation de la session audio : \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// iOS a désactivé la session (début d'une interruption, service audio relancé) : la prochaine
    /// lecture devra la réactiver.
    func markInactive() {
        queue.async { [self] in isActive = false }
    }
}
