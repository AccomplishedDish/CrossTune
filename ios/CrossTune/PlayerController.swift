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
/// Le chemin d'une chanson : `load(_:)` demande au code Kotlin l'adresse audio (`streamUrl`), en
/// fait un `AVURLAsset` avec les en-têtes HTTP du client YouTube, puis le donne à `AVPlayer`.
///
/// Les titres viennent de la file d'attente (`queue`, QueueModel.swift) : à la fin d'un titre, le
/// suivant démarre. Pour qu'il démarre sans silence, et que « Suivant » réponde aussitôt, l'adresse
/// et la piste des 3 titres suivants sont préparées dès que le titre en cours joue
/// (`prepareUpcoming`). Ça compte aussi en arrière-plan : iOS laisse tourner l'app tant qu'elle
/// joue du son, mais pourrait la suspendre pendant une longue attente réseau entre deux titres.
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
    /// La file d'attente et la radio. Les vues la lisent ; ses changements passent par les
    /// commandes de file plus bas, qui tiennent aussi l'écran verrouillé à jour.
    let queue: QueueModel
    /// Les paroles du titre en cours et la ligne en cours (LyricsModel.swift), chargées dès le
    /// début de chaque titre.
    let lyrics: LyricsModel
    private(set) var status: Status = .idle {
        // L'écran verrouillé suit chaque passage en lecture, pause, fin…
        didSet { if status != oldValue { updateNowPlaying() } }
    }
    /// La position de lecture, en secondes.
    private(set) var position: Double = 0
    /// La durée de la chanson, en secondes (0 tant qu'elle est inconnue).
    private(set) var duration: Double = 0
    /// Le client YouTube qui a fourni l'adresse (« VISIONOS »…), pour le diagnostic.
    private(set) var clientName: String?

    /// La position sous le doigt pendant que l'utilisateur fait glisser la barre de progression,
    /// sinon nil. Voir `beginScrub`.
    private(set) var scrubPosition: Double?
    var isScrubbing: Bool { scrubPosition != nil }
    /// La position à afficher : celle du doigt pendant un glissement, sinon celle de la lecture.
    var displayedPosition: Double { scrubPosition ?? position }

    /// Ce qui suit un échec, sous le message d'erreur : « Titre suivant… », ou l'arrêt après
    /// plusieurs échecs de suite. nil sinon.
    private(set) var failureNotice: String?

    private var hasFailed: Bool {
        if case .failed = status { return true }
        return false
    }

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
    /// Les déplacements et le glissement : un seul actif, lié à un titre (SeekTracker.swift).
    @ObservationIgnored private var seeks = SeekTracker()
    /// Numéro du dernier chargement : une demande d'adresse d'un chargement remplacé ne touche
    /// plus à rien en arrivant.
    @ObservationIgnored private var loadNumber = 0
    /// La chanson était finie quand on a déplacé la barre : relancer la lecture une fois arrivé.
    @ObservationIgnored private var resumeAfterSeek = false
    /// Ce que veut l'utilisateur : jouer (vrai) ou non. Diffère de `status` quand iOS a coupé le son
    /// de lui-même (appel entrant) : `SystemMediaControls` s'en sert pour savoir s'il faut reprendre.
    @ObservationIgnored private(set) var intendsToPlay = false
    /// Quand l'adresse audio cesse de marcher (environ 6 h après l'avoir obtenue).
    @ObservationIgnored private var streamExpiresAt: Date?
    /// Vrai pendant qu'on demande l'adresse au code Kotlin.
    @ObservationIgnored private var isFetchingStream = false
    /// L'écran verrouillé, le Centre de contrôle et les interruptions (SystemMediaControls.swift).
    /// Créé au premier titre chargé (`ensureSystemControls`), pas au lancement : tant que rien ne
    /// joue, le système n'a rien à afficher ni à commander, et le premier écran s'affiche plus tôt.
    /// Mais toujours **avant** que la lecture démarre : iOS veut au moins une commande enregistrée
    /// (lecture/pause) pour faire de l'app l'app « Lecture en cours ».
    @ObservationIgnored private var system: SystemMediaControls?
    /// Lance AVPlayer seulement une fois la session audio active (SessionFirstStarter.swift).
    @ObservationIgnored private let starter: SessionFirstStarter

    /// Les prochains titres de la file, préparés à l'avance (adresse et piste), par place de la
    /// file : au plus `prepareAhead`. Voir « Titres suivants préparés à l'avance ».
    @ObservationIgnored private var preparedTracks: [UUID: PreparedTrack] = [:]
    /// Combien de titres à venir on prépare : assez pour « Suivant » plusieurs fois de suite, pas
    /// plus, pour ne pas multiplier les requêtes à YouTube.
    static let prepareAhead = 3
    /// L'heure de la fin du titre précédent, pendant l'enchaînement vers le suivant : sert à
    /// journaliser le temps de silence entre les deux.
    @ObservationIgnored private var transitionStartedAt: Date?
    /// Le nombre d'enchaînements automatiques, pour les suivre dans le journal.
    @ObservationIgnored private var transitionCount = 0
    @ObservationIgnored private var radioTask: Task<Void, Never>?
    /// La radio et les préparations attendent que le titre en cours ait démarré (StartupGate.swift).
    @ObservationIgnored private var gate = StartupGate()
    /// L'adresse et la piste du titre en cours, par place de la file : quand on le quitte, elles
    /// rejoignent les titres préparés, pour que « Précédent » y revienne sans rien recharger.
    @ObservationIgnored private var currentTrack: (entryID: UUID, stream: AudioStream, asset: AVURLAsset)?
    /// La position de départ du titre chargé (0, ou la position de reprise après un échec).
    @ObservationIgnored private var loadStartPosition: Double = 0
    /// La place de la file du titre qu'on charge ou qu'on joue.
    @ObservationIgnored private var currentEntryID: UUID?
    /// Les échecs de suite au démarrage, et le passage automatique au titre suivant (PlaybackRules.swift).
    @ObservationIgnored private var failures = FailureStreak()
    @ObservationIgnored private var failureSkipTask: Task<Void, Never>?
    /// Un titre a échoué alors qu'aucun ne le suivait encore : on passera au premier qui arrive
    /// (la radio, partie au moment de l'échec, ou un titre ajouté).
    @ObservationIgnored private var skipWhenNextArrives = false
    /// Le temps de lire le message d'échec avant de passer au suivant (court dans les tests).
    @ObservationIgnored var failureSkipDelay: Duration = .seconds(2)
    /// La fonction Kotlin `streamUrl` (shared/…/Stream.kt), remplaçable dans les tests.
    @ObservationIgnored private let fetchStream: @MainActor (String) async throws -> AudioStream

    /// Le journal de l'app (visible dans Console.app ou avec `log stream`, voir CLAUDE.md).
    /// Niveau `.notice` (et `.error`) plutôt que `.info` : iOS garde ces messages un moment sur
    /// l'iPhone, on peut donc les récupérer après coup ; les `.info` ne sont gardés que si
    /// Console.app les recevait déjà au moment où ça s'est passé.
    private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Player")
    /// Les « signposts » : des intervalles nommés que l'outil Instruments (Xcode) dessine sur une
    /// frise. Chaque saut de titre en est un, du toucher au premier son (voir `SkipMeasure`).
    @ObservationIgnored private let signposter = OSSignposter(subsystem: "dev.accomplished.crosstune", category: "Player")
    /// Le saut de titre en cours de mesure, s'il y en a un.
    @ObservationIgnored private var skip: SkipMeasure?
    @ObservationIgnored private var skipCount = 0
    /// L'observateur « la position a dépassé 0,05 s » de la piste en cours (premier son).
    @ObservationIgnored private var firstSoundObserver: Any?

    /// `queue`, `lyrics`, `fetchStream` et `audioSession` ne servent qu'aux tests
    /// (CrossTuneTests/StartupTests.swift, SessionFirstTests.swift) : l'app garde la vraie file, les
    /// vraies paroles, la vraie fonction Kotlin et la vraie session audio.
    init(
        queue: QueueModel? = nil,
        lyrics: LyricsModel? = nil,
        fetchStream: @escaping @MainActor (String) async throws -> AudioStream = { try await StreamLog.resolve($0) },
        audioSession: any AudioSessionActivating = AudioSession.shared
    ) {
        self.queue = queue ?? QueueModel()
        self.lyrics = lyrics ?? LyricsModel()
        self.fetchStream = fetchStream
        self.starter = SessionFirstStarter(session: audioSession)
        // La catégorie de la session audio, réglée hors du fil principal (AudioSession.swift).
        audioSession.configure()
        Launch.step("lecteur : observateurs d'AVPlayer") { observePlayer() }
    }

    // MARK: - File d'attente

    /// Toucher un résultat de recherche : une nouvelle file avec ce titre, suivi de sa radio.
    ///
    /// La radio n'est demandée qu'une fois le titre démarré (`StartupGate`) : ses deux requêtes
    /// `next` ne passent pas avant l'adresse du son. `willStartRadio` note tout de suite qu'elle est
    /// due, pour que `needsRadioForCurrent` n'en réclame pas une seconde.
    func playFromSearch(_ item: SearchResultItem) {
        failures.reset()
        clearPrepared()
        radioTask?.cancel()
        gate.forgetWaiting()
        let entry = queue.start(with: item)
        queue.willStartRadio(seed: entry.id)
        beginSkip("Recherche", entry)
        load(entry)
        requestRadio(for: entry)
    }

    /// « Lire ensuite » (appui long sur un résultat). Si rien ne joue, le titre est lancé.
    func playNext(_ item: SearchResultItem) {
        let wasEmpty = queue.current == nil
        if wasEmpty { failures.reset() }
        let entry = queue.playNext(item)
        log.notice("File : « \(item.title, privacy: .public) » à lire ensuite")
        if wasEmpty { load(entry) } else { queueChanged() }
    }

    /// « Ajouter à la file » (appui long sur un résultat). Si rien ne joue, le titre est lancé.
    func addToQueue(_ item: SearchResultItem) {
        let wasEmpty = queue.current == nil
        if wasEmpty { failures.reset() }
        let entry = queue.append(item)
        log.notice("File : « \(item.title, privacy: .public) » ajouté")
        if wasEmpty { load(entry) } else { queueChanged() }
    }

    /// Bouton « Suivant » (app, écran verrouillé, écouteurs).
    func next() {
        failures.reset()
        skipToNext("Suivant")
    }

    /// Passe au titre suivant de la file ; `trigger` nomme la cause dans le journal.
    private func skipToNext(_ trigger: String) {
        guard let entry = queue.advance() else { return }
        log.notice("\(trigger, privacy: .public) : « \(entry.item.title, privacy: .public) »")
        beginSkip(trigger, entry)
        load(entry)
    }

    /// Bouton « Précédent » : au début du titre si on a dépassé 3 s, sinon au titre précédent.
    func previous() {
        failures.reset()
        let now = status == .ended ? duration : position
        switch queue.previous(position: now) {
        case .restart:
            log.notice("Précédent : retour au début (position \(now, format: .fixed(precision: 1)) s)")
            if case .failed = status { reload(from: 0) } else { seek(to: 0) }
        case .play(let entry):
            log.notice("Précédent : « \(entry.item.title, privacy: .public) »")
            beginSkip("Précédent", entry)
            load(entry)
        }
    }

    /// Toucher une ligne de l'écran de la file.
    func jump(to entry: QueueEntry) {
        failures.reset()
        // Le titre en cours : s'il est fini ou en échec, le toucher le relance (sinon rien à faire).
        if entry == queue.current {
            if status == .ended || hasFailed { resume() }
            return
        }
        guard let entry = queue.jump(to: entry) else { return }
        log.notice("File : saut à « \(entry.item.title, privacy: .public) »")
        beginSkip("File", entry)
        load(entry)
    }

    func moveInQueue(fromOffsets source: IndexSet, toOffset destination: Int) {
        queue.move(fromOffsets: source, toOffset: destination)
        queueChanged()
    }

    func removeFromQueue(atOffsets offsets: IndexSet) {
        queue.remove(atOffsets: offsets)
        queueChanged()
    }

    /// « Vider la file » : retire les titres à venir (les titres joués restent, pour « Précédent ») ;
    /// la radio continue de remplir la file.
    func clearQueue() {
        queue.clear()
        log.notice("File vidée : radio \(self.queue.hasRadio ? "gardée" : "absente", privacy: .public)")
        queueChanged()
    }

    /// Après un changement de la file : l'écran verrouillé (bouton « suivant » actif ou non), la
    /// radio, et la préparation des titres suivants (ceux qui ne sont plus parmi les 3 prochains
    /// sont oubliés, les nouveaux préparés).
    private func queueChanged() {
        // La file était finie et un titre vient d'y être ajouté (« Lire ensuite », « Ajouter à la
        // file », réordonné) : on continue avec lui, comme quand la radio arrive après la fin.
        if status == .ended, queue.hasNext {
            log.notice("Titre ajouté après la fin de la file : on continue")
            next()
            return
        }
        if skipAfterFailureIfWaiting() { return }
        updateNowPlaying()
        refillRadioIfNeeded()
        prepareUpcoming()
    }

    private func load(_ entry: QueueEntry) {
        load(entry.item)
    }

    /// Le titre a démarré (premier son), ou a échoué : le travail mis de côté pendant son démarrage part.
    private func trackStarted() {
        guard gate.isStarting else { return }
        if !hasFailed { failures.reset() }
        let work = gate.trackStarted()
        if !work.isEmpty {
            log.notice("Titre démarré : travail mis de côté lancé (\(work.count))")
        }
        for item in work {
            switch item {
            case .radio(let seed):
                // La file a pu être remplacée entre-temps : seulement si la place existe encore.
                if let entry = queue.entries.first(where: { $0.id == seed }) { startRadio(for: entry) }
            case .refillRadio:
                refillRadioIfNeeded()
            case .prepare:
                prepareUpcoming()
            }
        }
        // La radio et le titre précédent ont pu changer la liste à préparer.
        prepareUpcoming()
    }

    /// La radio de `entry`, tout de suite si aucun titre n'est en train de démarrer, sinon dès qu'il
    /// a démarré.
    private func requestRadio(for entry: QueueEntry) {
        if gate.run(.radio(seed: entry.id)) { startRadio(for: entry) }
    }

    private func startRadio(for entry: QueueEntry) {
        let item = entry.item
        radioTask?.cancel()
        queue.willStartRadio(seed: entry.id)
        radioTask = Task {
            do {
                let added = try await queue.startRadio(for: item, seed: entry.id)
                log.notice("Radio de « \(item.title, privacy: .public) » : \(added) titres ajoutés")
                radioArrived()
            } catch is CancellationError {
                // Une autre radio a été lancée.
            } catch {
                log.error("Radio : \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Quand il ne reste que quelques titres, demande la page suivante de la radio. Quand le
    /// titre en cours est le dernier et qu'aucune radio ne peut plus en ajouter (file faite à la
    /// main, file vidée, radio arrivée au bout), lance la radio de ce titre : la lecture continue
    /// après lui, comme dans InterTune.
    private func refillRadioIfNeeded() {
        guard gate.run(.refillRadio) else { return }
        if queue.needsRadioForCurrent, let entry = queue.current {
            log.notice("Dernier titre de la file : radio de « \(entry.item.title, privacy: .public) »")
            startRadio(for: entry)
            return
        }
        guard queue.needsMoreRadio else { return }
        radioTask = Task {
            do {
                let added = try await queue.loadMoreRadioIfNeeded()
                log.notice("Radio : page suivante, \(added) titres ajoutés (\(self.queue.entries.count) dans la file)")
                radioArrived()
            } catch is CancellationError {
                // La file a été vidée.
            } catch {
                log.error("Radio, page suivante : \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Des titres viennent d'arriver : si la file était finie en les attendant, on continue.
    private func radioArrived() {
        updateNowPlaying()
        if skipAfterFailureIfWaiting() { return }
        if status == .ended, queue.hasNext {
            log.notice("La radio a rempli la file après la fin : on continue")
            next()
        } else {
            // Une page dont tous les titres étaient déjà dans la file n'ajoute rien : la suivante
            // est demandée tout de suite s'il reste peu de titres.
            refillRadioIfNeeded()
            prepareUpcoming()
        }
    }

    // MARK: - Titres suivants préparés à l'avance

    /// Un titre à venir, préparé à l'avance : son adresse (obtenue et vérifiée par Kotlin) et sa
    /// piste (`AVURLAsset` dont AVFoundation a déjà lu l'en-tête : durée, pistes).
    ///
    /// Mesures (docs/reference-youtube/lecture-ios.md, « Passage au titre suivant ») : sans
    /// préparation, « Suivant » met 0,75 à 1,4 s avant le premier son, dont 0,2 à 0,5 s pour
    /// l'adresse et 0,35 à 0,9 s pour qu'AVPlayer lise l'en-tête ; préparé, moins de 0,2 s.
    struct PreparedTrack {
        var stream: AudioStream?
        var asset: AVURLAsset?
        var task: Task<Void, Never>?
        /// La préparation a échoué : on ne la retente pas à chaque occasion ; le titre sera chargé
        /// normalement quand son tour viendra.
        var failed = false
    }

    /// Prépare les `prepareAhead` titres qui suivent le titre en cours, et oublie ceux qui n'en font
    /// plus partie (retirés, déplacés plus loin, déjà joués). Appelée quand un titre se met à
    /// jouer, après chaque changement de la file et à l'arrivée de la radio ; ne fait rien pour un
    /// titre déjà prêt ou en préparation.
    ///
    /// Une adresse vaut environ 6 h : la préparer dès le début du titre en cours ne risque rien
    /// (et `takePrepared` vérifie son expiration au moment de s'en servir).
    private func prepareUpcoming() {
        guard queue.current != nil, gate.run(.prepare) else { return }
        // Les suivants d'abord (rang 1 à 3), puis le précédent (rang 0) : « Précédent » au début
        // d'un titre y revient aussi vite que « Suivant » avance. En général il n'y a rien à
        // préparer pour lui : c'est le titre qu'on vient de quitter, gardé par `keepLeavingTrack`.
        var wanted = Array(queue.upcoming.prefix(Self.prepareAhead).enumerated().map { ($0.element, $0.offset + 1) })
        if let previous = queue.previousEntry { wanted.append((previous, 0)) }
        let wantedIDs = Set(wanted.map(\.0.id))
        for (id, track) in preparedTracks where !wantedIDs.contains(id) {
            track.task?.cancel()
            preparedTracks[id] = nil
        }
        for (entry, rank) in wanted where preparedTracks[entry.id] == nil {
            preparedTracks[entry.id] = PreparedTrack(task: Task { await prepare(entry, rank: rank) })
        }
    }

    /// Le titre qu'on quitte rejoint les titres préparés, avec son adresse et sa piste : s'il est
    /// le précédent (ou revient parmi les suivants), il rejouera sans réseau. Sinon,
    /// `prepareUpcoming` l'oubliera.
    private func keepLeavingTrack(for nextEntryID: UUID?) {
        guard let kept = currentTrack else { return }
        currentTrack = nil
        guard kept.entryID != nextEntryID, preparedTracks[kept.entryID] == nil else { return }
        preparedTracks[kept.entryID] = PreparedTrack(stream: kept.stream, asset: kept.asset)
    }

    private func prepare(_ entry: QueueEntry, rank: Int) async {
        let started = ContinuousClock.now
        do {
            // Le cache de `streamUrl` (Kotlin) la garde aussi : si le titre est lancé avant la fin
            // de la préparation, `load` la retrouve là sans nouvelle requête.
            let stream = try await fetchStream(entry.item.videoId)
            guard let url = URL(string: stream.url) else { return }
            let asset = Self.makeAsset(url, stream)
            // Lit l'en-tête du fichier maintenant, pour ne pas le faire au moment de jouer.
            _ = try await asset.load(.isPlayable, .duration)
            try Task.checkCancellation()
            guard preparedTracks[entry.id] != nil else { return }
            preparedTracks[entry.id]?.stream = stream
            preparedTracks[entry.id]?.asset = asset
            let elapsed = (ContinuousClock.now - started).components
            let ms = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
            log.notice("""
                Préparé à l'avance (\(rank == 0 ? "précédent" : "n°\(rank) à venir", privacy: .public)) : « \(entry.item.title, privacy: .public) » \
                (\(stream.fromCache ? "adresse en cache" : stream.clientName, privacy: .public)), \
                adresse et piste en \(ms, format: .fixed(precision: 0)) ms
                """)
        } catch is CancellationError {
            // Le titre ne fait plus partie des suivants.
        } catch {
            // Pas grave : l'adresse sera redemandée au moment de jouer.
            log.error("Préparation de « \(entry.item.title, privacy: .public) » : \(error.localizedDescription, privacy: .public)")
            preparedTracks[entry.id]?.failed = true
        }
    }

    /// L'adresse et la piste préparées pour `entry`, si elles sont prêtes et encore valides pour
    /// au moins 1 min. Le titre sort des préparés dans tous les cas : c'est lui qu'on joue.
    private func takePrepared(_ entry: QueueEntry?) -> (stream: AudioStream, asset: AVURLAsset)? {
        guard let entry, let track = preparedTracks.removeValue(forKey: entry.id) else { return nil }
        guard let stream = track.stream, let asset = track.asset else {
            track.task?.cancel()
            return nil
        }
        let expires = Date(timeIntervalSince1970: Double(stream.expiresAtEpochMs) / 1000)
        guard expires.timeIntervalSinceNow > 60 else {
            log.notice("Piste préparée trop ancienne (adresse bientôt expirée) : nouvelle adresse")
            return nil
        }
        return (stream, asset)
    }

    private func clearPrepared() {
        preparedTracks.values.forEach { $0.task?.cancel() }
        preparedTracks = [:]
    }

    // MARK: - Mesure du saut de titre

    /// Ce que mesure un saut de titre (toucher « Suivant », une ligne de la file, « Précédent », ou
    /// enchaînement en fin de titre), en millisecondes depuis le toucher. Résumé en une ligne du
    /// journal au premier son (« Saut n°… ») ; mesures dans docs/reference-youtube/lecture-ios.md.
    struct SkipMeasure {
        enum Step { case stream, item, ready, playing, sound }

        let number: Int
        let trigger: String
        let title: String
        let started = ContinuousClock.now
        let signpostID: OSSignpostID
        let signpost: OSSignpostIntervalState
        /// D'où vient l'adresse : « piste préparée », « adresse en cache » ou « réseau ».
        var source = "?"
        /// Côté Kotlin (réseau seulement) : requêtes player et vérification du dernier octet.
        var fetchMs: Int64 = 0
        var checkMs: Int64 = 0
        var marks: [Step: Double] = [:]

        func elapsedMs() -> Double {
            let d = ContinuousClock.now - started
            return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        }
    }

    private func beginSkip(_ trigger: String, _ entry: QueueEntry) {
        if let skip { signposter.endInterval("Saut de titre", skip.signpost, "abandonné") }
        skipCount += 1
        let id = signposter.makeSignpostID()
        let state = signposter.beginInterval("Saut de titre", id: id, "\(trigger, privacy: .public)")
        skip = SkipMeasure(number: skipCount, trigger: trigger, title: entry.item.title, signpostID: id, signpost: state)
    }

    /// Note l'instant d'une étape du saut en cours ; au premier son, écrit le résumé.
    private func skipMark(_ step: SkipMeasure.Step, source: String? = nil, stream: AudioStream? = nil) {
        guard var measure = skip, measure.marks[step] == nil else { return }
        measure.marks[step] = measure.elapsedMs()
        if let source { measure.source = source }
        if let stream {
            measure.fetchMs = stream.fetchMs
            measure.checkMs = stream.checkMs
        }
        let id = measure.signpostID
        switch step {
        case .stream: signposter.emitEvent("Adresse obtenue", id: id)
        case .item: signposter.emitEvent("AVPlayerItem créé", id: id)
        case .ready: signposter.emitEvent("readyToPlay", id: id)
        case .playing: signposter.emitEvent("Lecture (rate > 0)", id: id)
        case .sound: break
        }
        guard step == .sound else {
            skip = measure
            return
        }
        skip = nil
        signposter.endInterval("Saut de titre", measure.signpost, "premier son")
        func ms(_ step: SkipMeasure.Step) -> String { measure.marks[step].map { String(format: "%.0f", $0) } ?? "-" }
        log.notice("""
            Saut n°\(measure.number) (\(measure.trigger, privacy: .public), « \(measure.title, privacy: .public) ») : \
            premier son en \(ms(.sound), privacy: .public) ms. Adresse à \(ms(.stream), privacy: .public) ms \
            (\(measure.source, privacy: .public) ; requêtes player \(measure.fetchMs) ms, vérification \(measure.checkMs) ms), \
            AVPlayerItem à \(ms(.item), privacy: .public) ms, readyToPlay à \(ms(.ready), privacy: .public) ms, \
            lecture (rate > 0) à \(ms(.playing), privacy: .public) ms
            """)
    }

    // MARK: - Commandes

    /// Lance la chanson `item`, depuis le début ou depuis `start` secondes. C'est la file qui dit
    /// quel titre jouer : `item` est son titre en cours.
    private func load(_ item: SearchResultItem, from start: Double = 0) {
        loadTask?.cancel()
        // Une lecture qui attendait encore la session audio visait le titre d'avant.
        starter.cancel()
        loadNumber += 1
        let number = loadNumber
        failureSkipTask?.cancel()
        failureSkipTask = nil
        skipWhenNextArrives = false
        failureNotice = nil
        keepLeavingTrack(for: queue.current?.id)
        currentEntryID = queue.current?.id
        gate.trackLoading()
        detachItem()
        // Ce qui visait un autre titre est annulé (règle 3 de SeekTracker) ; sur le même titre
        // (relance après un échec), la nouvelle piste reçoit `start`, pas l'ancien déplacement.
        let entryID = queue.current?.id
        let change = seeks.trackChanged(to: entryID)
        if let cancelled = change.cancelled {
            log.notice("Déplacement n°\(cancelled.number) annulé : le titre a changé (visait « \(self.title(of: cancelled.entryID), privacy: .public) »)")
        }
        if change.cancelledScrub {
            scrubPosition = nil
            log.notice("Glissement annulé : le titre a changé")
        }
        seeks.reset(keepingScrub: true)
        current = item
        lyrics.load(for: item)
        position = start
        loadStartPosition = start
        duration = Double(item.durationSeconds)
        clientName = nil
        streamExpiresAt = nil
        intendsToPlay = true
        // La position de départ attend que la piste soit prête, comme un déplacement pendant le
        // chargement.
        if start > 0, let entryID { _ = seeks.request(start, entryID: entryID, trackReady: false) }
        status = .loading
        // Les commandes du système avant toute lecture (voir `system`).
        ensureSystemControls()
        updateNowPlaying()
        log.notice("Chargement de \(item.videoId, privacy: .public) « \(item.title, privacy: .public) » à \(start, format: .fixed(precision: 1)) s")
        refillRadioIfNeeded()

        // Le titre a été préparé à l'avance : on le donne à AVPlayer tout de suite, sans attendre
        // (ni réseau, ni passage par une Task). C'est le cas normal d'un enchaînement ou de
        // « Suivant ». Sinon (préparation en cours, ratée ou trop ancienne), `streamUrl` ci-dessous
        // rejoint la demande déjà en cours côté Kotlin, ou sert l'adresse de son cache.
        if start == 0, let ready = takePrepared(queue.current) {
            log.notice("Adresse et piste déjà prêtes (préparées à l'avance)")
            skipMark(.stream, source: "piste préparée")
            self.start(ready.stream, for: item, asset: ready.asset)
            return
        }

        isFetchingStream = true
        loadTask = Task {
            // Seulement si ce chargement est toujours le dernier : sinon il effacerait l'indicateur
            // du chargement suivant.
            defer { if number == loadNumber { isFetchingStream = false } }
            do {
                // Fonction Kotlin `suspend fun streamUrl(videoId)` (shared/…/Stream.kt).
                let stream = try await fetchStream(item.videoId)
                try Task.checkCancellation()
                skipMark(.stream, source: stream.fromCache ? "adresse en cache" : "réseau", stream: stream)
                self.start(stream, for: item)
            } catch is CancellationError {
                // Une autre chanson a été lancée entre-temps.
            } catch {
                // Un chargement remplacé ne doit pas mettre le titre suivant en échec.
                guard !Task.isCancelled, number == loadNumber else { return }
                fail("Impossible d'obtenir le flux : \(error.localizedDescription)")
            }
        }
    }

    /// Relance le titre en cours à `start` secondes (reprise après échec ou expiration).
    private func reload(from start: Double) {
        guard let current else { return }
        load(current, from: start)
    }

    /// Lecture ↔ pause (bouton de l'app, bouton des écouteurs).
    func togglePlayPause() {
        if isPlayingOrLoading { pause() } else { resume() }
    }

    /// Met en pause (bouton, écran verrouillé, appel entrant, écouteurs débranchés).
    func pause() {
        guard current != nil else { return }
        intendsToPlay = false
        // Une reprise qui attendait encore la session audio ne doit plus lancer la lecture.
        starter.cancel()
        player.pause()
        if isPlayingOrLoading { status = .paused }
    }

    /// Reprend la lecture. Après la fin, repart du début ; après un échec, réessaie à la même position.
    func resume() {
        guard let current else { return }
        switch status {
        case .paused:
            intendsToPlay = true
            if player.currentItem == nil {
                // Pause pendant la recherche de l'adresse : `start` lancera la lecture à l'arrivée.
                if isFetchingStream { status = .loading } else { reload(from: position) }
            } else if let expires = streamExpiresAt, Date() >= expires.addingTimeInterval(-60) {
                // Après une longue pause, l'adresse a expiré : AVPlayer échouerait dès qu'il lui
                // faudrait un morceau qu'il n'a plus en mémoire. On en redemande une, et on repart
                // de la même position.
                log.notice("Adresse expirée pendant la pause : nouvelle adresse, reprise à \(self.position, format: .fixed(precision: 1)) s")
                forgetStreamUrl(videoId: current.videoId)
                reload(from: position)
            } else {
                startPlaying("reprise")
            }
        case .ended:
            // `seek` relance la lecture quand la chanson était finie.
            seek(to: 0)
        case .failed:
            // « Réessayer » : un choix de l'utilisateur, les échecs repartent de zéro.
            failures.reset()
            reload(from: position)
        case .idle, .playing, .loading:
            break
        }
    }

    #if DEBUG
    /// La position d'AVPlayer lui-même, pour les contrôles des scripts Debug.
    var avPlayerSeconds: Double { player.currentTime().seconds }

    /// `-bugScript end` : le titre en cours devient le dernier de la file, sans radio (comme une
    /// radio arrivée au bout de ses pages).
    func debugMakeCurrentTheLastTrack() {
        radioTask?.cancel()
        queue.debugStopRadio()
        let upcoming = queue.upcoming.indices
        queue.remove(atOffsets: IndexSet(upcoming))
        clearPrepared()
        updateNowPlaying()
    }
    #endif

    // MARK: - Déplacements et glissement

    /// Le doigt se pose sur la barre de progression. À partir de là, la position affichée est celle
    /// du doigt (`scrubPosition`), la lecture continue sans la faire bouger ; un seul déplacement
    /// part, quand le doigt se lève (`endScrub`).
    func beginScrub() {
        guard let entry = queue.current, duration > 0 else { return }
        seeks.beginScrub(entryID: entry.id, at: displayedPosition)
        scrubPosition = displayedPosition
        log.info("Glissement : début à \(self.displayedPosition, format: .fixed(precision: 1)) s sur « \(entry.item.title, privacy: .public) »")
    }

    /// Le doigt bouge sur la barre. Sans effet si le glissement a été annulé (le titre a changé).
    func moveScrub(to seconds: Double) {
        guard seeks.scrub != nil else { return }
        let clamped = max(0, min(seconds, duration))
        seeks.moveScrub(to: clamped)
        scrubPosition = clamped
    }

    /// Le doigt se lève : le seul déplacement du glissement, vers la position du doigt.
    func endScrub() {
        let target = seeks.endScrub(currentEntryID: queue.current?.id)
        scrubPosition = nil
        guard let target else {
            log.notice("Glissement annulé : le titre a changé sous le doigt")
            return
        }
        seek(to: target)
    }

    /// Le titre sous `id`, pour le journal.
    private func title(of id: UUID?) -> String {
        queue.entries.first { $0.id == id }?.item.title ?? "?"
    }

    /// Se déplace à `seconds` dans le titre en cours. Le déplacement vise ce titre : s'il change
    /// avant que le déplacement soit fait, celui-ci est annulé (`SeekTracker`, règle 3).
    func seek(to seconds: Double) {
        guard let entry = queue.current, current != nil else { return }
        let target = max(0, min(seconds, duration))
        position = target
        // La ligne de paroles suit tout de suite, sans attendre la fin du déplacement, et la vue
        // des paroles se recentre (au début du titre : tout en haut).
        lyrics.seeked(to: target)
        // Après la fin, déplacer la barre relance la lecture depuis là (sinon AVPlayer reste en
        // pause : c'est le « déplacement qui ne reprend pas » mesuré pendant le diagnostic).
        // L'intention est gardée (`resumeAfterSeek`) jusqu'à la fin du dernier déplacement : si un
        // second suit aussitôt, il interrompt le premier mais doit relancer la lecture à sa place.
        if status == .ended {
            intendsToPlay = true
            resumeAfterSeek = true
            status = .loading
        }
        let item = player.currentItem
        let ready = item?.status == .readyToPlay
        let (request, cancelled) = seeks.request(target, entryID: entry.id, trackReady: ready)
        if let cancelled {
            log.notice("Déplacement n°\(cancelled.number) annulé : remplacé par n°\(request.number)")
        }
        // Journal de diagnostic (voir CLAUDE.md, « Récupérer les journaux de l'iPhone ») : tout ce
        // qu'il faut pour comprendre un déplacement qui échoue.
        log.notice("""
            Déplacement n°\(request.number) : demandé \(seconds, format: .fixed(precision: 1)) s \
            sur « \(entry.item.title, privacy: .public) », \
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
        // ignorerait le déplacement et partirait de 0 : il attend que la piste soit prête
        // (`itemStatusChanged`).
        // L'écran verrouillé aussi, sans attendre la fin du déplacement (qui peut prendre plusieurs
        // secondes en 4G) : pendant ce temps, il montre la position visée.
        updateNowPlaying()
        guard let item, ready else {
            log.notice("Déplacement n°\(request.number) mis de côté jusqu'à ce que la piste soit prête")
            return
        }
        send(request, to: item)
    }

    /// Envoie le déplacement à AVPlayer. AVPlayer interrompt lui-même un déplacement en cours quand
    /// un autre arrive (son rappel dit alors `finished == false`) : `SeekTracker` reconnaît le
    /// rappel d'un déplacement remplacé et l'ignore.
    private func send(_ request: SeekTracker.Request, to item: AVPlayerItem) {
        let started = Date()
        let number = request.number
        let target = request.target
        // Tolérance nulle : on veut arriver exactement là, pas à l'image clé la plus proche.
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] finished in
            // Le rappel arrive sur un fil quelconque : on repasse sur le fil principal.
            Task { @MainActor [weak self] in
                #if DEBUG
                // `-seekDelay 0.8` : retarde la fin de chaque déplacement, comme un réseau lent.
                let delay = UserDefaults.standard.double(forKey: "seekDelay")
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                #endif
                guard let self else { return }
                self.seekFinished(number, finished: finished, target: target, item: item, since: started)
            }
        }
    }

    /// La fin d'un déplacement : s'il est toujours le déplacement actif, la lecture reprend la main
    /// sur la position. Journalisée, puis, 3 s plus tard, on vérifie que la lecture a repris.
    private func seekFinished(_ number: Int, finished: Bool, target: Double, item: AVPlayerItem, since started: Date) {
        let elapsed = Date().timeIntervalSince(started) * 1000
        guard case .current = seeks.finished(number), player.currentItem === item else {
            log.notice("Déplacement n°\(number) : fin ignorée (annulé, remplacé ou autre titre) après \(elapsed, format: .fixed(precision: 0)) ms")
            return
        }
        updateNowPlaying()
        if resumeAfterSeek, finished {
            resumeAfterSeek = false
            startPlaying("après un déplacement")
        }
        log.notice("""
            Déplacement n°\(number) sur « \(self.current?.title ?? "?", privacy: .public) » \
            \(finished ? "terminé" : "interrompu par AVPlayer", privacy: .public) \
            en \(elapsed, format: .fixed(precision: 0)) ms : position AVPlayer \
            \(self.player.currentTime().seconds, format: .fixed(precision: 2)) s, item \(Self.describe(item.status), privacy: .public), \
            timeControl \(self.player.timeControlStatus.rawValue), \
            attente \(self.player.reasonForWaitingToPlay?.rawValue ?? "-", privacy: .public)
            """)
        guard finished else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.player.currentItem === item, number == self.seeks.lastNumber else { return }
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

    /// Les en-têtes HTTP (le User-Agent du client YouTube) passent par l'option
    /// « AVURLAssetHTTPHeaderFieldsKey ». Elle existe depuis iOS 7 mais Apple ne la documente
    /// pas (pas de constante publique, d'où la chaîne écrite en toutes lettres). Elle suffit :
    /// pas besoin d'AVAssetResourceLoaderDelegate (voir docs/reference-youtube/lecture-ios.md).
    private static func makeAsset(_ url: URL, _ stream: AudioStream) -> AVURLAsset {
        AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
    }

    /// Donne l'adresse obtenue par Kotlin à AVPlayer, avec sa piste si elle a été préparée à l'avance.
    private func start(_ stream: AudioStream, for item: SearchResultItem, asset ready: AVURLAsset? = nil) {
        guard let url = URL(string: stream.url) else {
            fail("Adresse invalide")
            return
        }
        clientName = stream.clientName
        streamExpiresAt = Date(timeIntervalSince1970: Double(stream.expiresAtEpochMs) / 1000)
        #if DEBUG
        // `-expireStreamAfter 20` : fait comme si l'adresse expirait 20 s après l'avoir reçue, pour
        // vérifier la reprise après une longue pause sans attendre 6 h.
        let fakeExpiry = UserDefaults.standard.double(forKey: "expireStreamAfter")
        if fakeExpiry > 0 { streamExpiresAt = Date().addingTimeInterval(fakeExpiry) }
        #endif
        if stream.durationMs > 0 { duration = Double(stream.durationMs) / 1000 }
        log.notice("""
            Flux \(stream.clientName, privacy: .public), itag \(stream.itag), \
            \(stream.contentLength) octets, \(stream.durationMs) ms
            """)

        let asset = ready ?? Self.makeAsset(url, stream)
        if let currentEntryID { currentTrack = (currentEntryID, stream, asset) }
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
        skipMark(.item)
        updateNowPlaying()
        // Si l'utilisateur a mis en pause pendant qu'on cherchait l'adresse, on n'impose pas la
        // lecture. C'est son intention qui compte, pas l'état affiché (voir `PlaybackRules`).
        guard intendsToPlay else { return }
        status = .loading
        // `playImmediately` plutôt que `play` : démarre dès que la piste est prête, sans attendre
        // qu'AVPlayer juge son tampon assez rempli. Mesuré : avec `play`, une fois sur dix environ,
        // il attendait 0,4 s de plus (« WaitingToMinimizeStalls ») une piste déjà préparée. Le
        // réglage `automaticallyWaitsToMinimizeStalling` reste actif : si le tampon se vide plus
        // tard, AVPlayer attend et reprend seul, comme avant.
        startPlaying("titre « \(item.title) »", immediately: true)
    }

    /// Lance AVPlayer, mais seulement une fois la session audio active (`SessionFirstStarter`) et
    /// les commandes du système enregistrées : sinon iOS ne montre pas l'app sur l'écran verrouillé,
    /// dans la Dynamic Island ni dans le Centre de contrôle. Si, pendant l'activation (quelques
    /// ms, hors du fil principal), l'utilisateur met en pause ou change de titre, rien ne part.
    /// Le journal donne l'ordre obtenu, à vérifier : « session active → commandes enregistrées →
    /// rate > 0 ».
    private func startPlaying(_ reason: String, immediately: Bool = false) {
        ensureSystemControls()
        let item = player.currentItem
        starter.start(
            stillWanted: { [weak self] in
                guard let self, let item else { return false }
                return self.intendsToPlay && self.player.currentItem === item
            },
            play: { [weak self] sessionActive in
                guard let self else { return }
                if immediately { self.player.playImmediately(atRate: 1) } else { self.player.play() }
                let commands = self.system != nil
                let ok = sessionActive && commands && self.player.rate > 0
                self.log.notice("""
                    Ordre de lecture (\(reason, privacy: .public)) : session \(sessionActive ? "active" : "PAS ACTIVE", privacy: .public) \
                    → commandes \(commands ? "enregistrées" : "ABSENTES", privacy: .public) \
                    → rate \(self.player.rate, format: .fixed(precision: 1)) : \(ok ? "OK" : "ÉCHEC", privacy: .public)
                    """)
            }
        )
    }

    #if DEBUG
    /// La vitesse d'AVPlayer (0 = arrêté) : les tests vérifient qu'il ne part pas avant la session.
    var playerRate: Float { player.rate }
    #endif

    private func fail(_ message: String) {
        let duringStartup = gate.isStarting
        log.error("Échec : \(message, privacy: .public)")
        intendsToPlay = false
        status = .failed(message)
        // Une piste en échec n'est pas gardée pour « Précédent ».
        currentTrack = nil
        // L'adresse gardée en cache est peut-être morte : on la redemandera au prochain essai.
        if let current { forgetStreamUrl(videoId: current.videoId) }
        // Le titre ne démarrera pas : la radio et les préparations n'ont plus à l'attendre.
        trackStarted()
        // Un titre qui n'a pas pu démarrer passe au suivant. Un échec en pleine lecture (réseau
        // perdu) reste affiché : « Réessayer » reprend à la même position, sans sauter de titre.
        if duringStartup { startupFailed() }
    }

    /// Après l'échec du démarrage d'un titre : le suivant dans `failureSkipDelay` (le temps de
    /// lire le message), sauf au 3e échec d'affilée (FailureStreak).
    private func startupFailed() {
        guard failures.trackFailed() else {
            failureNotice = "\(FailureStreak.limit) titres de suite n'ont pas pu être lus : lecture arrêtée"
            log.error("\(FailureStreak.limit) échecs de suite : on ne passe plus au titre suivant")
            return
        }
        guard queue.hasNext else {
            // La radio (lancée à l'échec) ou un ajout donnera peut-être un titre suivant.
            skipWhenNextArrives = true
            return
        }
        scheduleSkipAfterFailure()
    }

    private func scheduleSkipAfterFailure() {
        failureNotice = "Titre suivant…"
        let entryID = queue.current?.id
        failureSkipTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.failureSkipDelay)
            // Rien n'a changé entre-temps (l'utilisateur n'a ni réessayé ni choisi un autre titre).
            guard !Task.isCancelled, self.hasFailed, self.queue.current?.id == entryID else { return }
            self.skipToNext("Après un échec (\(self.failures.count) de suite)")
        }
    }

    /// Un titre suivant vient d'arriver après un échec sans suivant : on y passe. Vrai si c'est fait.
    private func skipAfterFailureIfWaiting() -> Bool {
        guard skipWhenNextArrives, hasFailed, queue.hasNext else { return false }
        skipWhenNextArrives = false
        scheduleSkipAfterFailure()
        return true
    }

    // MARK: - Écran verrouillé

    /// Crée `SystemMediaControls` (commandes du système, observateurs des interruptions) s'il ne
    /// l'est pas encore. Appelé au chargement d'un titre et avant chaque lecture.
    private func ensureSystemControls() {
        if system == nil { system = SystemMediaControls(player: self) }
    }

    /// Donne à `SystemMediaControls` ce que l'écran verrouillé doit afficher. La position vient
    /// d'AVPlayer quand il a une piste (plus juste que `position`, mise à jour toutes les 0,1 s).
    private func updateNowPlaying() {
        // Rien à montrer tant qu'aucun titre n'a été chargé : les commandes du système attendent.
        guard current != nil || system != nil else { return }
        ensureSystemControls()
        let now = player.currentItem != nil && seeks.active == nil
            ? player.currentTime().seconds : position
        system?.update(
            item: current,
            duration: duration,
            position: now.isFinite ? min(max(0, now), duration) : position,
            isPlaying: status == .playing,
            hasNext: queue.hasNext,
            queueIndex: queue.currentIndex ?? 0,
            queueCount: queue.entries.count
        )
    }

    // MARK: - Observation d'AVPlayer

    /// Ce qui vaut pour toutes les chansons : la position et l'état « lecture / attente / pause ».
    private func observePlayer() {
        // Toutes les 100 ms (assez fin pour que la ligne de paroles change à temps, voir
        // LyricsModel), sur le fil principal (`queue: .main`), d'où `assumeIsolated` :
        // Swift 6 ne peut pas le deviner tout seul, on lui affirme qu'on est bien sur le MainActor.
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 100, timescale: 1000),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.timeChanged(time.seconds) }
        }

        // KVO (« Key-Value Observing ») : AVPlayer prévient quand `timeControlStatus` change. Le
        // rappel peut arriver sur n'importe quel fil : on ne garde que la valeur (un simple enum)
        // et on repasse sur le fil principal avec une Task.
        // On relit la valeur au moment de la traiter : celle capturée dans le rappel peut être
        // périmée (après plusieurs « Suivant » rapides, un « en pause » dû au retrait de l'ancienne
        // piste arrivait après le chargement de la nouvelle).
        playerObserver = player.observe(\.timeControlStatus, options: [.new]) { _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.timeControlChanged(self.player.timeControlStatus)
            }
        }
    }

    /// Ce qui est propre à une chanson : son état (prête, en échec) et sa fin.
    private func observe(_ item: AVPlayerItem, videoId: String) {
        let statusObserver = item.observe(\.status, options: [.new]) { item, _ in
            let value = item.status
            let message = item.error?.localizedDescription
            let seconds = item.duration.seconds
            Task { @MainActor [weak self] in
                // L'état d'une piste déjà remplacée ne concerne plus le titre en cours.
                guard let self, self.player.currentItem === item else { return }
                self.itemStatusChanged(value, item: item, error: message, duration: seconds)
            }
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

        // Le premier son : la position dépasse 0,05 s. Un observateur de « frontière » prévient au
        // moment où la lecture la franchit (l'observateur périodique n'est précis qu'à son
        // intervalle près).
        firstSoundObserver = player.addBoundaryTimeObserver(
            forTimes: [NSValue(time: CMTime(value: 50, timescale: 1000))], queue: .main
        ) { [weak self] in
            MainActor.assumeIsolated {
                self?.skipMark(.sound)
                self?.trackStarted()
            }
        }
    }

    /// Oublie la chanson précédente et ses observateurs.
    private func detachItem() {
        if let firstSoundObserver { player.removeTimeObserver(firstSoundObserver) }
        firstSoundObserver = nil
        itemObservers = []
        endObservers.forEach(NotificationCenter.default.removeObserver)
        endObservers = []
        player.replaceCurrentItem(with: nil)
        lastLoggedSecond = -1
        resumeAfterSeek = false
    }

    private func timeChanged(_ seconds: Double) {
        guard seconds.isFinite, current != nil, seeks.acceptsPlaybackPosition, status != .ended else { return }
        position = seconds
        lyrics.update(positionSeconds: seconds)
        // Le premier son du titre (la position avance, piste prête) : la radio et les préparations
        // mises de côté pendant son démarrage peuvent partir.
        if gate.isStarting, status == .playing, player.currentItem?.status == .readyToPlay,
           seconds > loadStartPosition + 0.05 {
            trackStarted()
        }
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
        if let next = PlaybackRules.status(after: value, current: status, intendsToPlay: intendsToPlay) {
            status = next
        }
        switch value {
        case .playing:
            skipMark(.playing)
            // Le titre joue : on peut préparer les suivants et, si c'est le dernier, lancer sa radio
            // pour enchaîner sans silence. Attention, avec `playImmediately`, ce signal arrive
            // *avant* que la piste soit prête : tant qu'elle ne l'est pas, `StartupGate` garde ce
            // travail de côté (sinon il disputerait le réseau au premier son).
            refillRadioIfNeeded()
            prepareUpcoming()
            if let since = transitionStartedAt {
                transitionStartedAt = nil
                let gap = Date().timeIntervalSince(since) * 1000
                log.notice("Enchaînement n°\(self.transitionCount) : « \(self.current?.title ?? "?", privacy: .public) » joue \(gap, format: .fixed(precision: 0)) ms après la fin du précédent")
            }
        case .waitingToPlayAtSpecifiedRate:
            if case .failed = status { return }
            watchForStallAtEnd()
        default:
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

    private func itemStatusChanged(_ value: AVPlayerItem.Status, item: AVPlayerItem, error: String?, duration seconds: Double) {
        switch value {
        case .readyToPlay:
            // Pour le diagnostic : la durée vue par AVFoundation, environ le double de la vraie
            // (voir `start`). On garde celle de YouTube ; on ne prend celle-ci que faute de mieux.
            log.notice("Prêt à lire (durée selon AVFoundation : \(seconds, format: .fixed(precision: 2)) s)")
            skipMark(.ready)
            if duration <= 0, seconds.isFinite, seconds > 0 { duration = seconds }
            if let entryID = queue.current?.id, let request = seeks.trackBecameReady(entryID: entryID) {
                log.notice("Déplacement n°\(request.number) mis de côté, envoyé maintenant : \(request.target, format: .fixed(precision: 1)) s")
                send(request, to: item)
            }
            // La radio et les autres titres attendent le premier son (`timeChanged`), sauf si
            // l'utilisateur a mis en pause pendant le chargement : rien à protéger alors. Filet :
            // 5 s après « prête » sans son (réseau très lent, attente d'AVPlayer), ils partent quand même.
            if !intendsToPlay {
                trackStarted()
            } else {
                let number = loadNumber
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, number == self.loadNumber, self.gate.isStarting else { return }
                    self.log.notice("Pas de son 5 s après « prête » : travail mis de côté lancé quand même")
                    self.trackStarted()
                }
            }
        case .failed:
            fail("AVPlayer n'a pas pu lire le flux : \(error ?? "erreur inconnue")")
        default:
            break
        }
    }

    private func playedToEnd() {
        log.notice("Fin de lecture à \(self.position, format: .fixed(precision: 1)) s")
        // Le titre suivant de la file démarre aussitôt.
        if let next = queue.advance() {
            transitionCount += 1
            transitionStartedAt = Date()
            log.notice("Enchaînement n°\(self.transitionCount) vers « \(next.item.title, privacy: .public) » (préparé à l'avance : \(self.preparedTracks[next.id]?.asset != nil))")
            beginSkip("Enchaînement", next)
            load(next)
            return
        }
        position = duration
        intendsToPlay = false
        status = .ended
        // Dernier filet : si aucune radio n'est en route, on lance celle de ce titre ;
        // `radioArrived` reprend la lecture dès qu'elle a ajouté des titres.
        refillRadioIfNeeded()
        log.notice("Fin de la file (radio en route : \(self.queue.isLoadingRadio))")
    }
}
