// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import AVFoundation
import MediaPlayer
import OSLog
import Shared
import UIKit

/// Le lien entre le lecteur et le système : l'écran verrouillé, le Centre de contrôle, les
/// boutons des écouteurs, les appels qui coupent la musique et les écouteurs qu'on débranche.
///
/// Trois outils d'Apple :
/// - `MPNowPlayingInfoCenter` : ce que le système **affiche** (titre, artiste, pochette, durée,
///   position). On ne l'envoie pas à chaque seconde : on donne la position et la vitesse (1 en
///   lecture, 0 en pause) et le système fait avancer la barre tout seul. Il suffit donc de le mettre
///   à jour à chaque lecture, pause, déplacement et changement de chanson ;
/// - `MPRemoteCommandCenter` : ce que le système **demande** (lecture, pause, déplacement…) ;
/// - les notifications d'`AVAudioSession` : interruptions (appel, Siri, alarme) et changements de
///   sortie audio (écouteurs débranchés, Bluetooth déconnecté).
@MainActor
final class SystemMediaControls {
    /// Le lecteur à commander. `weak` : c'est le lecteur qui possède cet objet, pas l'inverse
    /// (sinon chacun garderait l'autre en vie pour toujours).
    private weak var player: PlayerController?
    private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "System")
    private var observers: [NSObjectProtocol] = []
    /// La pochette déjà téléchargée, et la vidéo dont elle vient.
    private var artwork: (videoId: String, value: MPMediaItemArtwork)?
    private var artworkTask: Task<Void, Never>?
    /// La vidéo affichée sur l'écran verrouillé. C'est elle, et pas le titre, qui dit à qui va une
    /// pochette arrivée en retard : deux titres peuvent porter le même nom (une reprise, un remix,
    /// la même chanson deux fois dans la file avec deux pochettes d'album).
    private(set) var displayedVideoId: String?
    /// Vrai si une interruption nous a mis en pause pendant une lecture : seul ce cas autorise la
    /// reprise automatique à la fin de l'interruption.
    private var pausedByInterruption = false

    /// `player` est nil dans les tests : les commandes du système n'ont alors rien à commander.
    init(player: PlayerController?) {
        self.player = player
        let started = ContinuousClock.now
        setUpRemoteCommands()
        observeAudioSession()
        log.notice("Commandes du système : enregistrées en \(started.duration(to: .now).preciseMilliseconds, format: .fixed(precision: 1)) ms")
    }

    // MARK: - Ce que le système affiche

    /// Met à jour l'écran verrouillé et le Centre de contrôle. `duration` est la vraie durée, celle
    /// de YouTube (pas celle d'AVFoundation, doublée : voir docs/reference-youtube/lecture-ios.md).
    /// `hasNext` active le bouton « suivant » ; `queueIndex` et `queueCount` disent au système la
    /// place du titre dans la file (« 3 sur 25 », affiché par certains appareils, comme CarPlay).
    func update(
        item: SearchResultItem?, duration: Double, position: Double, isPlaying: Bool,
        hasNext: Bool = false, queueIndex: Int = 0, queueCount: Int = 0
    ) {
        let center = MPNowPlayingInfoCenter.default()
        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = item != nil && hasNext
        commands.previousTrackCommand.isEnabled = item != nil
        guard let item else {
            displayedVideoId = nil
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        displayedVideoId = item.videoId
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artistsText,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: queueIndex,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queueCount,
        ]
        if !item.albumName.isEmpty { info[MPMediaItemPropertyAlbumTitle] = item.albumName }
        if let artwork, artwork.videoId == item.videoId {
            info[MPMediaItemPropertyArtwork] = artwork.value
        } else {
            loadArtwork(item.thumbnailUrl(size: 720), videoId: item.videoId)
        }
        center.nowPlayingInfo = info
        // L'état de lecture, en plus de la vitesse (`PlaybackRate`) : iOS le lit pour choisir
        // l'app « Lecture en cours » et le bouton lecture/pause à afficher.
        center.playbackState = isPlaying ? .playing : .paused
        log.notice("""
            Écran verrouillé : « \(item.title, privacy: .public) », \(item.artistsText, privacy: .public), \
            durée \(duration, format: .fixed(precision: 1)) s, position \(position, format: .fixed(precision: 1)) s, \
            vitesse \(isPlaying ? 1 : 0), titre \(queueIndex + 1) sur \(queueCount), \
            suivant \(hasNext ? "actif" : "grisé", privacy: .public), pochette \(info[MPMediaItemPropertyArtwork] == nil ? "en attente" : "oui", privacy: .public)
            """)
    }

    /// Télécharge la pochette de `videoId`, puis l'ajoute aux informations déjà affichées.
    private func loadArtwork(_ urlString: String, videoId: String) {
        artworkTask?.cancel()
        guard let url = URL(string: urlString) else { return }
        artworkTask = Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data), !Task.isCancelled else { return }
            artworkArrived(Self.makeArtwork(image), for: videoId, size: image.size)
        }
    }

    /// Une pochette téléchargée : gardée pour `videoId`, et affichée seulement si l'écran verrouillé
    /// montre encore cette vidéo (la chanson a pu changer pendant le téléchargement). Renvoie vrai si
    /// elle a été affichée. `internal` pour les tests (SystemMediaControlsTests.swift).
    @discardableResult
    func artworkArrived(_ value: MPMediaItemArtwork, for videoId: String, size: CGSize = .zero) -> Bool {
        artwork = (videoId, value)
        let center = MPNowPlayingInfoCenter.default()
        guard videoId == displayedVideoId, var info = center.nowPlayingInfo else {
            log.notice("Écran verrouillé : pochette de \(videoId, privacy: .public) arrivée trop tard (affiché : \(self.displayedVideoId ?? "-", privacy: .public)), ignorée")
            return false
        }
        info[MPMediaItemPropertyArtwork] = value
        center.nowPlayingInfo = info
        log.notice("Écran verrouillé : pochette ajoutée (\(Int(size.width)) × \(Int(size.height)))")
        return true
    }

    /// `nonisolated` : le système demande l'image depuis un fil quelconque. Si ce code appartenait
    /// au MainActor (comme le reste de la classe), Swift 6 le vérifierait à l'exécution et l'app
    /// s'arrêterait. Ici, la fonction ne capture que l'image, qu'on peut lire depuis n'importe où.
    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }

    // MARK: - Ce que le système demande

    private func setUpRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        // Le système appelle ces fonctions sur le fil principal ; on le dit à Swift avec
        // `assumeIsolated`, comme pour les observateurs d'AVPlayer.
        commands.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.handle("lecture") { $0.resume() } ?? .commandFailed }
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.handle("pause") { $0.pause() } ?? .commandFailed }
        }
        // Le bouton des écouteurs filaires, ou un toucher sur un AirPods.
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.handle("lecture/pause") { $0.togglePlayPause() } ?? .commandFailed }
        }
        // La barre de progression de l'écran verrouillé.
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = event.positionTime
            return MainActor.assumeIsolated {
                self?.handle("déplacement à \(Int(seconds)) s") { $0.seek(to: seconds) } ?? .commandFailed
            }
        }
        // Suivant et précédent (étape 8) : la file d'attente. « Suivant » est grisé en fin de file
        // (voir `update`). Les écouteurs filaires et les AirPods les envoient aussi (double et
        // triple appui).
        commands.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.handle("suivant") { $0.next() } ?? .commandFailed }
        }
        commands.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.handle("précédent") { $0.previous() } ?? .commandFailed }
        }
        commands.nextTrackCommand.isEnabled = false
        commands.previousTrackCommand.isEnabled = false
        // Pas d'avance/recul de 15 s (sinon iOS les afficherait à la place de suivant/précédent).
        commands.skipForwardCommand.isEnabled = false
        commands.skipBackwardCommand.isEnabled = false
    }

    private func handle(
        _ name: String, _ action: (PlayerController) -> Void
    ) -> MPRemoteCommandHandlerStatus {
        guard let player, player.current != nil else { return .noActionableNowPlayingItem }
        log.notice("Commande du système : \(name, privacy: .public)")
        action(player)
        return .success
    }

    // MARK: - Interruptions et sorties audio

    private func observeAudioSession() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        let interruption = center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] notification in
            // On lit les valeurs (de simples nombres) avant de passer au MainActor.
            let info = notification.userInfo
            let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated { self?.interrupted(type, shouldResume: options.contains(.shouldResume)) }
        }
        let route = center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated { self?.routeChanged(reason) }
        }
        // Le redémarrage du service audio d'iOS (rare) est suivi par AudioSession.swift, qui
        // reconfigure la session.
        observers = [interruption, route]
    }

    /// Un appel, Siri, une alarme… : iOS a déjà coupé le son. On se met en pause pour de bon, puis,
    /// à la fin, on reprend seulement si iOS le propose (`shouldResume`) et si on jouait avant.
    /// Après un appel manqué ou refusé, iOS propose de reprendre ; après une autre app de musique
    /// lancée par l'utilisateur, non.
    private func interrupted(_ type: AVAudioSession.InterruptionType?, shouldResume: Bool) {
        guard let player else { return }
        switch type {
        case .began:
            // `intendsToPlay` plutôt que `status` : iOS a peut-être déjà arrêté AVPlayer, et l'état
            // affiché est alors déjà « pause ».
            pausedByInterruption = player.intendsToPlay
            log.notice("Interruption : début (on jouait : \(self.pausedByInterruption))")
            if pausedByInterruption { player.pause() }
        case .ended:
            log.notice("Interruption : fin (reprise proposée : \(shouldResume))")
            if pausedByInterruption, shouldResume { player.resume() }
            pausedByInterruption = false
        default:
            break
        }
    }

    /// Écouteurs débranchés, casque Bluetooth éteint ou hors de portée : `oldDeviceUnavailable`.
    /// La règle d'Apple : se mettre en pause, pour que la musique ne sorte pas soudain du haut-parleur.
    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason?) {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue)
        log.notice("Sortie audio changée (raison \(reason?.rawValue ?? 0)) : \(outputs.joined(separator: ", "), privacy: .public)")
        guard reason == .oldDeviceUnavailable, let player, player.intendsToPlay else { return }
        log.notice("Ancienne sortie débranchée : pause")
        player.pause()
    }
}
