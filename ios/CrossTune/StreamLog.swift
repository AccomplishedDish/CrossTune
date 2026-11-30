// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import OSLog
import Shared

/// Le chemin de chaque adresse audio, dans le journal (catégorie `Stream`) : quel client l'a
/// donnée, lesquels ont été refusés avant, et pour le client web (étape 10) chaque étape et sa
/// durée : PoToken, script du lecteur, déchiffrement dans QuickJS, vérification du dernier octet
/// (la coupure vers 1 Mo). Jamais d'adresse ni de jeton : seulement des noms et des durées.
///
/// Suivre en direct sur le simulateur :
///
///     xcrun simctl spawn booted log stream --level info \
///       --predicate 'subsystem == "dev.accomplished.crosstune" AND category == "Stream"'
enum StreamLog {
    private static let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Stream")

    /// `streamUrl` (Kotlin), avec le journal de ce qu'elle a fait. C'est la fonction que
    /// `PlayerController` utilise pour chaque titre, préparé à l'avance ou joué tout de suite.
    @MainActor static func resolve(_ videoId: String) async throws -> AudioStream {
        do {
            let stream = try await streamUrl(videoId: videoId)
            guard !stream.fromCache else { return stream }
            #if DEBUG
            dumpIfAsked(stream)
            #endif
            for refusal in stream.attempts {
                log.notice("[\(videoId, privacy: .public)] refusé : \(refusal, privacy: .public)")
            }
            log.notice("""
                [\(videoId, privacy: .public)] client utilisé : \(stream.clientName, privacy: .public) \
                (itag \(stream.itag), requêtes \(stream.fetchMs) ms, vérification \(stream.checkMs) ms)
                """)
            if !stream.steps.isEmpty {
                log.notice("""
                    [\(videoId, privacy: .public)] client web : PoToken \(stream.tokenMs) ms, \
                    déchiffrement \(stream.decipherMs) ms, total \(stream.fetchMs + stream.checkMs) ms
                    """)
                for step in stream.steps {
                    log.notice("[\(videoId, privacy: .public)]   \(step, privacy: .public)")
                }
            }
            return stream
        } catch is CancellationError {
            // Préparation abandonnée (le titre n'est plus parmi les suivants) : pas une erreur.
            throw CancellationError()
        } catch {
            // Le message de Kotlin reprend, client par client, ce qui a échoué.
            log.error("[\(videoId, privacy: .public)] aucun flux : \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    #if DEBUG
    /// `-dumpStreams YES` : écrit l'adresse, la taille et les en-têtes de chaque flux dans
    /// `Library/Caches/streams/<videoId>.txt` du conteneur de l'app, pour les télécharger avec curl
    /// (vérification de l'étape 10). Debug seulement : une adresse contient l'IP de l'appareil.
    private static func dumpIfAsked(_ stream: AudioStream) {
        guard UserDefaults.standard.bool(forKey: "dumpStreams"),
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return }
        let folder = caches.appending(path: "streams")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var text = "\(stream.url)\n\(stream.contentLength)\n\(stream.clientName)\n\(stream.itag)\n"
        for (name, value) in stream.headers { text += "\(name): \(value)\n" }
        try? text.write(to: folder.appending(path: "\(stream.videoId).txt"), atomically: true, encoding: .utf8)
    }

    /// Le réglage Debug « Forcer le client web », gardé entre deux lancements. L'argument de
    /// lancement `-forceWebClient YES` le donne aussi (les arguments passent par UserDefaults).
    static var forceWebClient: Bool {
        get { UserDefaults.standard.bool(forKey: "forceWebClient") }
        set {
            UserDefaults.standard.set(newValue, forKey: "forceWebClient")
            apply()
        }
    }

    /// Transmet le réglage à Kotlin (au lancement, puis à chaque changement).
    static func apply() {
        setForceWebClient(force: forceWebClient)
        // `-poTokenChallenge WATCH_PAGE` : le défi lu dans la page de lecture (chemin d'innertubex)
        // au lieu de celui d'InterTune (jnn/v1/Create, par défaut), pour comparer.
        switch UserDefaults.standard.string(forKey: "poTokenChallenge") {
        case "WATCH_PAGE":
            setPoTokenChallenge(challenge: .watchPage)
            log.notice("PoToken : défi de la page de lecture (innertubex)")
        case "CREATE":
            setPoTokenChallenge(challenge: .create)
        default:
            break
        }
        if forceWebClient { log.notice("Client web forcé (réglage Debug) : VISIONOS, variantes et IOS sautés") }
    }
    #endif
}
