// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import AVFoundation
import Observation
import OSLog
import Shared

/// Le lecteur de musique de l'app, autour d'`AVPlayer` (le lecteur audio/vidéo d'Apple).
///
/// Une seule instance pour toute l'app, créée par `CrossTuneApp` et partagée par l'environnement
/// SwiftUI : l'écran de recherche lance les chansons, le mini-lecteur et le lecteur plein écran
/// affichent l'état et envoient les commandes.
///
/// Le chemin d'une chanson : `play(_:)` demande au code Kotlin l'adresse audio (`streamUrl`), en
/// fait un `AVURLAsset` avec les en-têtes HTTP du client YouTube, puis le donne à `AVPlayer`.
@MainActor
@Observable
final class PlayerController {
    /// Où en est la lecture.
    enum Status: Equatable {
        /// Aucune chanson.
        case idle
        /// On cherche l'adresse, ou AVPlayer remplit sa mémoire tampon.
        case loading
        case playing
        case paused
        /// La chanson est allée jusqu'au bout.
        case ended
        case failed(String)
    }

    /// La chanson en cours (affichée par le mini-lecteur), ou nil.
    private(set) var current: SearchResultItem?
    private(set) var status: Status = .idle
    /// La position de lecture, en secondes.
    private(set) var position: Double = 0
    /// La durée de la chanson, en secondes (0 tant qu'elle est inconnue).
    private(set) var duration: Double = 0
    /// Le client YouTube qui a fourni l'adresse (« VISIONOS »…), pour le diagnostic.
    private(set) var clientName: String?

    /// Vrai pendant que l'utilisateur fait glisser la barre de progression : la position affichée
    /// suit alors son doigt, pas le lecteur.
    var isScrubbing = false

    /// En lecture ou en train de charger pour lire : sert au bouton lecture/pause.
    var isPlayingOrLoading: Bool { status == .playing || status == .loading }

    // `@ObservationIgnored` : ces propriétés ne concernent pas l'affichage ; SwiftUI n'a pas à les
    // observer.
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var playerObserver: NSKeyValueObservation?
    @ObservationIgnored private var itemObservers: [NSKeyValueObservation] = []
    @ObservationIgnored private var endObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastLoggedSecond = -1
    /// Numéro du dernier déplacement, pour suivre chacun dans le journal.
    @ObservationIgnored private var seekCount = 0
    /// Un déplacement demandé avant que la piste soit prête, à faire dès qu'elle l'est.
    @ObservationIgnored private var pendingSeek: Double?
    /// Vrai entre la demande d'un déplacement et sa fin : AVPlayer donne encore l'ancienne
    /// position pendant ce temps, qu'on ne doit pas afficher (la barre sauterait en arrière).
    @ObservationIgnored private var isSeeking = false
    /// La chanson était finie quand on a déplacé la barre : relancer la lecture une fois arrivé.
    @ObservationIgnored private var resumeAfterSeek = false

    /// Le journal de l'app (visible dans Console.app ou avec `log stream`, voir CLAUDE.md).
    /// Niveau `.notice` (et `.error`) plutôt que `.info` : iOS garde ces messages un moment sur
    /// l'iPhone, on peut donc les récupérer après coup ; les `.info` ne sont gardés que si
    /// Console.app les recevait déjà au moment où ça s'est passé.
    private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Player")

    init() {
        configureAudioSession()
        observePlayer()
    }

    // MARK: - Commandes

    /// Lance la chanson `item` depuis le début.
    func play(_ item: SearchResultItem) {
        loadTask?.cancel()
        detachItem()
        current = item
        position = 0
        duration = Double(item.durationSeconds)
        clientName = nil
        status = .loading
        log.notice("Chargement de \(item.videoId, privacy: .public) « \(item.title, privacy: .public) »")

        loadTask = Task {
            do {
                // Fonction Kotlin `suspend fun streamUrl(videoId)` (shared/…/Stream.kt).
                let stream = try await streamUrl(videoId: item.videoId)
                try Task.checkCancellation()
                start(stream, for: item)
            } catch is CancellationError {
                // Une autre chanson a été lancée entre-temps.
            } catch {
                fail("Impossible d'obtenir le flux : \(error.localizedDescription)")
            }
        }
    }

    /// Lecture ↔ pause. Après la fin, repart du début.
    func togglePlayPause() {
        switch status {
        case .playing, .loading:
            player.pause()
            status = .paused
        case .paused:
            activateAudioSession()
            player.play()
        case .ended:
            // `seek` relance la lecture quand la chanson était finie.
            seek(to: 0)
        case .failed:
            if let current { play(current) }
        case .idle:
            break
        }
    }

    /// Se déplace à `seconds` dans la piste.
    func seek(to seconds: Double) {
        let target = max(0, min(seconds, duration))
        position = target
        // Après la fin, déplacer la barre relance la lecture depuis là (sinon AVPlayer reste en
        // pause : c'est le « déplacement qui ne reprend pas » mesuré pendant le diagnostic).
        // L'intention est gardée (`resumeAfterSeek`) jusqu'à la fin du dernier déplacement : si un
        // second suit aussitôt, il interrompt le premier mais doit relancer la lecture à sa place.
        if status == .ended {
            resumeAfterSeek = true
            status = .loading
        }
        seekCount += 1
        let number = seekCount
        let item = player.currentItem
        // Journal de diagnostic (voir CLAUDE.md, « Récupérer les journaux de l'iPhone ») : tout ce
        // qu'il faut pour comprendre un déplacement qui échoue.
        log.notice("""
            Déplacement n°\(number) : demandé \(seconds, format: .fixed(precision: 1)) s, \
            visé \(target, format: .fixed(precision: 1)) s, durée YouTube \(self.duration, format: .fixed(precision: 1)) s, \
            durée AVFoundation \(item?.duration.seconds ?? .nan, format: .fixed(precision: 1)) s, \
            état \(String(describing: self.status), privacy: .public), \
            item \(Self.describe(item?.status), privacy: .public), \
            timeControl \(self.player.timeControlStatus.rawValue), \
            position AVPlayer \(self.player.currentTime().seconds, format: .fixed(precision: 1)) s, \
            tampon \(Self.describe(item?.loadedTimeRanges), privacy: .public), \
            déplaçable \(Self.describe(item?.seekableTimeRanges), privacy: .public)
            """)
        // Pendant le chargement (adresse demandée à YouTube, ou piste pas encore prête), AVPlayer
        // ignorerait le déplacement et partirait de 0 : on le garde pour l'appliquer dès que la
        // piste est prête (`itemStatusChanged`).
        guard let item, item.status == .readyToPlay else {
            pendingSeek = target
            log.notice("Déplacement n°\(number) mis de côté jusqu'à ce que la piste soit prête")
            return
        }
        pendingSeek = nil
        isSeeking = true
        let started = Date()
        // Tolérance nulle : on veut arriver exactement là, pas à l'image clé la plus proche.
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] finished in
            // Le rappel arrive sur un fil quelconque : on repasse sur le fil principal.
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Seul le dernier déplacement compte : un ancien, interrompu, ne touche à rien.
                if number == self.seekCount {
                    self.isSeeking = false
                    if self.resumeAfterSeek, finished {
                        self.resumeAfterSeek = false
                        self.activateAudioSession()
                        self.player.play()
                    }
                }
                self.seekFinished(number, finished: finished, target: target, item: item, since: started)
            }
        }
    }

    /// Journalise la fin d'un déplacement, puis, 3 s plus tard, vérifie que la lecture a repris.
    private func seekFinished(_ number: Int, finished: Bool, target: Double, item: AVPlayerItem, since started: Date) {
        let elapsed = Date().timeIntervalSince(started) * 1000
        log.notice("""
            Déplacement n°\(number) \(finished ? "terminé" : "interrompu (un autre l'a remplacé)", privacy: .public) \
            en \(elapsed, format: .fixed(precision: 0)) ms : position AVPlayer \
            \(self.player.currentTime().seconds, format: .fixed(precision: 2)) s, item \(Self.describe(item.status), privacy: .public), \
            timeControl \(self.player.timeControlStatus.rawValue), \
            attente \(self.player.reasonForWaitingToPlay?.rawValue ?? "-", privacy: .public)
            """)
        guard finished else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.player.currentItem === item, number == self.seekCount else { return }
            let now = self.player.currentTime().seconds
            let moved = now - target
            // En lecture, la position doit avoir avancé d'environ 3 s.
            if self.player.timeControlStatus == .playing, moved > 1 {
                self.log.notice("Déplacement n°\(number) : la lecture a repris (\(now, format: .fixed(precision: 1)) s)")
            } else {
                self.log.error("""
                    Déplacement n°\(number) : 3 s après, position \(now, format: .fixed(precision: 1)) s \
                    (visé \(target, format: .fixed(precision: 1)) s), état \(String(describing: self.status), privacy: .public), \
                    timeControl \(self.player.timeControlStatus.rawValue), \
                    attente \(self.player.reasonForWaitingToPlay?.rawValue ?? "-", privacy: .public), \
                    erreur \(item.error?.localizedDescription ?? "-", privacy: .public)
                    """)
            }
        }
    }

    // MARK: - Aides au diagnostic

    private static func describe(_ status: AVPlayerItem.Status?) -> String {
        switch status {
        case .readyToPlay: "prêt"
        case .failed: "échec"
        case .unknown: "inconnu"
        case nil: "aucun"
        @unknown default: "?"
        }
    }

    /// [0-12.5, 30-40] : des intervalles de temps, en secondes.
    private static func describe(_ ranges: [NSValue]?) -> String {
        guard let ranges else { return "-" }
        let parts = ranges.map { value in
            let range = value.timeRangeValue
            return String(format: "%.1f-%.1f", range.start.seconds, range.end.seconds)
        }
        return "[" + parts.joined(separator: ", ") + "]"
    }

    // MARK: - Chargement

    /// Donne l'adresse obtenue par Kotlin à AVPlayer.
    private func start(_ stream: AudioStream, for item: SearchResultItem) {
        guard let url = URL(string: stream.url) else {
            fail("Adresse invalide")
            return
        }
        clientName = stream.clientName
        if stream.durationMs > 0 { duration = Double(stream.durationMs) / 1000 }
        log.notice("""
            Flux \(stream.clientName, privacy: .public), itag \(stream.itag), \
            \(stream.contentLength) octets, \(stream.durationMs) ms
            """)

        // Les en-têtes HTTP (le User-Agent du client YouTube) passent par l'option
        // « AVURLAssetHTTPHeaderFieldsKey ». Elle existe depuis iOS 7 mais Apple ne la documente
        // pas (pas de constante publique, d'où la chaîne écrite en toutes lettres). Elle suffit :
        // pas besoin d'AVAssetResourceLoaderDelegate (voir docs/reference-youtube/lecture-ios.md).
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
        let playerItem = AVPlayerItem(asset: asset)
        // Les fichiers de YouTube sont des MP4 « fragmentés » qui écrivent la durée totale dans leur
        // en-tête (`mvhd`, `mdhd`) en plus des fragments. AVFoundation additionne les deux : il croit
        // la piste deux fois plus longue et, après la vraie fin, joue du silence aussi longtemps que
        // la chanson. On lui dit donc où s'arrêter : à la durée annoncée par YouTube (exacte, c'est
        // celle de `mdhd`). Arrivé là, AVPlayer s'arrête et prévient (`didPlayToEndTime`).
        // Détails : docs/reference-youtube/lecture-ios.md.
        if stream.durationMs > 0 {
            playerItem.forwardPlaybackEndTime = CMTime(value: stream.durationMs, timescale: 1000)
        }
        observe(playerItem, videoId: item.videoId)
        player.replaceCurrentItem(with: playerItem)
        // Si l'utilisateur a mis en pause pendant qu'on cherchait l'adresse, on n'impose pas la lecture.
        guard status == .loading else { return }
        activateAudioSession()
        player.play()
    }

    private func fail(_ message: String) {
        log.error("Échec : \(message, privacy: .public)")
        status = .failed(message)
        // L'adresse gardée en cache est peut-être morte : on la redemandera au prochain essai.
        if let current { forgetStreamUrl(videoId: current.videoId) }
    }

    // MARK: - Session audio

    /// `.playback` : le son joue même avec le bouton silencieux de l'iPhone activé, et c'est la
    /// catégorie qui permettra la lecture en arrière-plan (étape 7, avec `UIBackgroundModes`).
    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        } catch {
            log.error("Session audio : \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Prévient iOS qu'on va jouer du son (coupe la musique d'une autre app, par exemple).
    private func activateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    // MARK: - Observation d'AVPlayer

    /// Ce qui vaut pour toutes les chansons : la position et l'état « lecture / attente / pause ».
    private func observePlayer() {
        // Toutes les demi-secondes, sur le fil principal (`queue: .main`), d'où `assumeIsolated` :
        // Swift 6 ne peut pas le deviner tout seul, on lui affirme qu'on est bien sur le MainActor.
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.timeChanged(time.seconds) }
        }

        // KVO (« Key-Value Observing ») : AVPlayer prévient quand `timeControlStatus` change. Le
        // rappel peut arriver sur n'importe quel fil : on ne garde que la valeur (un simple enum)
        // et on repasse sur le fil principal avec une Task.
        playerObserver = player.observe(\.timeControlStatus, options: [.new]) { player, _ in
            let value = player.timeControlStatus
            Task { @MainActor [weak self] in self?.timeControlChanged(value) }
        }
    }

    /// Ce qui est propre à une chanson : son état (prête, en échec) et sa fin.
    private func observe(_ item: AVPlayerItem, videoId: String) {
        let statusObserver = item.observe(\.status, options: [.new]) { item, _ in
            let value = item.status
            let message = item.error?.localizedDescription
            let seconds = item.duration.seconds
            Task { @MainActor [weak self] in self?.itemStatusChanged(value, error: message, duration: seconds) }
        }
        itemObservers = [statusObserver]

        let center = NotificationCenter.default
        let ended = center.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.playedToEnd() }
        }
        let failed = center.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let message = error?.localizedDescription ?? "erreur inconnue"
            MainActor.assumeIsolated { self?.fail("Lecture interrompue : \(message)") }
        }
        // Les erreurs réseau qu'AVPlayer surmonte seul (il réessaie) : utiles au diagnostic.
        let errorLog = center.addObserver(
            forName: AVPlayerItem.newErrorLogEntryNotification, object: item, queue: .main
        ) { [weak self] notification in
            let event = (notification.object as? AVPlayerItem)?.errorLog()?.events.last
            let text = "code \(event?.errorStatusCode ?? 0) \(event?.errorDomain ?? "") \(event?.errorComment ?? "")"
            MainActor.assumeIsolated { self?.log.error("Journal d'erreurs d'AVPlayer : \(text, privacy: .public)") }
        }
        // Le journal d'accès : une entrée par connexion au serveur (adresse, octets, coupures).
        let accessLog = center.addObserver(
            forName: AVPlayerItem.newAccessLogEntryNotification, object: item, queue: .main
        ) { [weak self] notification in
            guard let event = (notification.object as? AVPlayerItem)?.accessLog()?.events.last else { return }
            let host = event.uri.flatMap { URL(string: $0)?.host } ?? "?"
            let text = """
                serveur \(host), changements de serveur \(event.numberOfServerAddressChanges), \
                \(event.numberOfBytesTransferred) octets, \(event.numberOfStalls) blocages, \
                débit observé \(Int(event.observedBitrate)) b/s
                """
            MainActor.assumeIsolated { self?.log.notice("Journal d'accès d'AVPlayer : \(text, privacy: .public)") }
        }
        let stalled = center.addObserver(
            forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.log.error("Lecture bloquée (tampon vide) à \(self.player.currentTime().seconds, format: .fixed(precision: 1)) s")
            }
        }
        endObservers = [ended, failed, errorLog, accessLog, stalled]
    }

    /// Oublie la chanson précédente et ses observateurs.
    private func detachItem() {
        itemObservers = []
        endObservers.forEach(NotificationCenter.default.removeObserver)
        endObservers = []
        player.replaceCurrentItem(with: nil)
        lastLoggedSecond = -1
        pendingSeek = nil
        isSeeking = false
        resumeAfterSeek = false
    }

    private func timeChanged(_ seconds: Double) {
        guard seconds.isFinite, current != nil, !isScrubbing, !isSeeking, pendingSeek == nil, status != .ended else { return }
        position = seconds
        // Une ligne de journal toutes les 5 secondes : de quoi vérifier que la lecture avance.
        let second = Int(seconds)
        if status == .playing, second % 5 == 0, second != lastLoggedSecond {
            lastLoggedSecond = second
            log.notice("Position \(second) s / \(Int(self.duration)) s")
        }
    }

    private func timeControlChanged(_ value: AVPlayer.TimeControlStatus) {
        guard current != nil else { return }
        log.notice("""
            timeControlStatus = \(value.rawValue) à \(self.player.currentTime().seconds, format: .fixed(precision: 1)) s \
            (attente : \(self.player.reasonForWaitingToPlay?.rawValue ?? "-", privacy: .public))
            """)
        switch value {
        case .playing:
            status = .playing
        case .waitingToPlayAtSpecifiedRate:
            if case .failed = status { return }
            status = .loading
            watchForStallAtEnd()
        case .paused:
            // Une pause demandée par AVPlayer lui-même (fin, échec) ne doit pas écraser ces états.
            if status == .playing || status == .loading { status = .paused }
        @unknown default:
            break
        }
    }

    /// Filet de sécurité mesuré pendant le diagnostic : une fois sur une quinzaine environ, après un
    /// déplacement à 1 s de la fin, AVPlayer s'est arrêté à 0,1 s de la fin en « attente »
    /// (`waitingToMinimizeStalls`) sans jamais signaler la fin, alors que tout le fichier était
    /// chargé : sans doute la fausse durée doublée, AVPlayer attendant des données qui n'existent
    /// pas. Si l'attente dure plus d'1,5 s dans la dernière seconde et demie, on la traite comme la fin.
    private func watchForStallAtEnd() {
        guard let item = player.currentItem, duration > 0,
              player.currentTime().seconds >= duration - 1.5 else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.player.currentItem === item, self.status == .loading,
                  self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
            self.log.error("""
                Attente sans fin à \(self.player.currentTime().seconds, format: .fixed(precision: 2)) s \
                (fin à \(self.duration, format: .fixed(precision: 2)) s) : traitée comme la fin de la chanson
                """)
            self.player.pause()
            self.playedToEnd()
        }
    }

    private func itemStatusChanged(_ value: AVPlayerItem.Status, error: String?, duration seconds: Double) {
        switch value {
        case .readyToPlay:
            // Pour le diagnostic : la durée vue par AVFoundation, environ le double de la vraie
            // (voir `start`). On garde celle de YouTube ; on ne prend celle-ci que faute de mieux.
            log.notice("Prêt à lire (durée selon AVFoundation : \(seconds, format: .fixed(precision: 2)) s)")
            if duration <= 0, seconds.isFinite, seconds > 0 { duration = seconds }
            if let target = pendingSeek {
                log.notice("Déplacement mis de côté, appliqué maintenant : \(target, format: .fixed(precision: 1)) s")
                seek(to: target)
            }
        case .failed:
            fail("AVPlayer n'a pas pu lire le flux : \(error ?? "erreur inconnue")")
        default:
            break
        }
    }

    private func playedToEnd() {
        log.notice("Fin de lecture à \(self.position, format: .fixed(precision: 1)) s")
        position = duration
        status = .ended
    }
}
