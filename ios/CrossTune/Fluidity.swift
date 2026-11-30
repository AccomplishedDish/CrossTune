// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Darwin
import OSLog
import QuartzCore
import UIKit

/// Les mesures de fluidité (ronde « fluidité » avant la distribution) : le lancement, étape par
/// étape, et le fil principal.
///
/// Deux sorties pour chaque mesure :
/// - une ligne du journal (catégorie `Launch`), lisible avec `log stream` ;
/// - un **signpost** (intervalle nommé) dans « Points of Interest » : l'instrument « os_signpost »
///   d'Instruments (Xcode → Product → Profile) dessine chaque étape sur une frise.
///
/// Le temps de référence est le **début du processus** (donné par le noyau, `sysctl`), pas l'appel
/// de `main` : ce qui se passe avant (chargement des bibliothèques, initialisations statiques)
/// compte aussi dans l'attente de l'utilisateur. Le journal reste actif en Release : quelques
/// lignes par lancement, sans coût mesurable.
enum Launch {
    static let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Launch")
    /// `.pointsOfInterest` : la catégorie qu'Instruments affiche d'office.
    static let signposter = OSSignposter(subsystem: "dev.accomplished.crosstune", category: .pointsOfInterest)

    /// L'heure du début du processus (secondes depuis 1970), lue une fois.
    private static let processStart: Double = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let start = info.kp_proc.p_un.__p_starttime
        return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
    }()

    /// Millisecondes écoulées depuis le début du processus.
    static func elapsed() -> Double {
        (Date().timeIntervalSince1970 - processStart) * 1000
    }

    /// Mesure `work`, une étape du lancement : un signpost, et une ligne « Lancement : … ».
    @discardableResult
    static func step<T>(_ name: StaticString, _ work: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name)
        let began = ContinuousClock.now
        defer {
            signposter.endInterval(name, state)
            let ms = began.duration(to: .now).preciseMilliseconds
            log.notice("Lancement : \(name, privacy: .public) en \(ms, format: .fixed(precision: 1)) ms (fin à \(elapsed(), format: .fixed(precision: 0)) ms du début du processus)")
        }
        return try work()
    }

    /// Un instant du lancement (« première vue »…), avec son heure depuis le début du processus.
    static func mark(_ name: StaticString) {
        signposter.emitEvent(name)
        log.notice("Lancement : \(name, privacy: .public) à \(elapsed(), format: .fixed(precision: 0)) ms du début du processus")
    }

    @MainActor private static var interactiveProbe: FrameProbe?

    /// Appelée à la première apparition de l'écran de recherche. L'écran est **interactif** quand
    /// il est dessiné et que le fil principal est libre : trois images de suite à l'heure
    /// (`CADisplayLink`, moins de 25 ms entre deux), sans travail qui les retarde. Le début de la
    /// première de ces trois images est l'heure retenue.
    @MainActor static func firstScreenAppeared() {
        guard interactiveProbe == nil else { return }
        mark("première vue")
        interactiveProbe = FrameProbe { firstCalmFrame in
            log.notice("Lancement : premier écran interactif à \(firstCalmFrame, format: .fixed(precision: 0)) ms du début du processus")
            signposter.emitEvent("premier écran interactif")
            // L'écran est là : on prépare le clavier pour le premier toucher de la recherche
            // (KeyboardWarmup.swift). `-noKeyboardWarmup YES` le saute, pour comparer.
            if !UserDefaults.standard.bool(forKey: "noKeyboardWarmup") { KeyboardWarmup.run() }
        }
    }
}

/// Suit les images affichées (`CADisplayLink`) jusqu'à trois images de suite sans retard.
@MainActor
private final class FrameProbe: NSObject {
    private var link: CADisplayLink?
    private var previous: CFTimeInterval?
    private var calm = 0
    private var firstCalm: Double = 0
    private let done: (Double) -> Void

    init(done: @escaping (Double) -> Void) {
        self.done = done
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { previous = now }
        guard let previous else { return }
        if now - previous < 0.025 {
            if calm == 0 { firstCalm = Launch.elapsed() }
            calm += 1
        } else {
            calm = 0
        }
        if calm >= 3 {
            link.invalidate()
            self.link = nil
            done(firstCalm)
        }
    }
}

#if DEBUG || MEASURE
/// Le « chien de garde » du fil principal (Debug, ou Release compilé avec `MEASURE`) : un fil à
/// part envoie toutes les 5 ms un petit travail au fil principal et mesure le temps qu'il met à
/// passer. Plus de 50 ms (ou `-watchThreshold`) : le fil principal était occupé (l'écran ne
/// répondait plus) ; le journal le dit, avec la phase en cours (`MainThreadWatch.phase`).
///
/// Démarré par l'argument de lancement `-watchMainThread YES`.
final class MainThreadWatch: @unchecked Sendable {
    // @unchecked Sendable : `phase` et `total` sont protégés par `lock`.
    static let shared = MainThreadWatch()

    private let lock = NSLock()
    private var _phase = "lancement"
    private var _blocked: Double = 0
    private var started = false

    /// Ce que fait l'app en ce moment (« lancement », « focus de la recherche »…), pour le journal.
    var phase: String {
        get { lock.withLock { _phase } }
        set { lock.withLock { _phase = newValue; _blocked = 0 } }
    }

    /// Le total des blocages (au-delà du seuil) depuis le dernier changement de phase, en ms.
    var blockedInPhase: Double { lock.withLock { _blocked } }

    func startIfAsked() {
        guard UserDefaults.standard.bool(forKey: "watchMainThread"), !started else { return }
        started = true
        let thread = Thread { [self] in self.loop() }
        thread.name = "CrossTune.MainThreadWatch"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func loop() {
        // `-watchThreshold 16` : signaler dès qu'une image (16 ms) est manquée ; 50 ms par défaut.
        let stored = UserDefaults.standard.double(forKey: "watchThreshold")
        let threshold = stored > 0 ? stored : 50
        let semaphore = DispatchSemaphore(value: 0)
        while true {
            let sent = DispatchTime.now()
            DispatchQueue.main.async { semaphore.signal() }
            semaphore.wait()
            let ms = Double(DispatchTime.now().uptimeNanoseconds - sent.uptimeNanoseconds) / 1_000_000
            if ms > threshold {
                let phase = lock.withLock { _blocked += ms; return _phase }
                Launch.log.notice("Fil principal bloqué \(ms, format: .fixed(precision: 0)) ms (\(phase, privacy: .public), à \(Launch.elapsed(), format: .fixed(precision: 0)) ms du début du processus)")
            }
            usleep(5_000)
        }
    }
}
#endif

extension Duration {
    /// La durée en millisecondes, avec les fractions (`milliseconds`, dans BotGuardPage.swift, arrondit).
    var preciseMilliseconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) * 1000 + Double(attoseconds) / 1e15
    }
}

#if DEBUG || MEASURE
/// Les scénarios de mesure de la barre de recherche (Debug, ou Release compilé avec `MEASURE`),
/// pilotés par des arguments de lancement, puisque le simulateur ne se touche pas (CLAUDE.md) :
/// - `-focusSearch 3` : 3 fois de suite, donne le focus à la barre de recherche (comme un toucher)
///   puis le retire ; le journal donne le temps jusqu'au clavier affiché (« Clavier n°… ») et les
///   blocages du fil principal pendant ce temps (avec `-watchMainThread YES`) ;
/// - `-typeScript "daft punk"` : tape ce texte lettre par lettre dans la barre, une lettre toutes
///   les `-typeInterval` ms (120 par défaut), puis compte les requêtes de suggestions parties
///   (« Saisie : … requêtes »). `-typeScript "daft punk|daft p"` tape les deux textes l'un après
///   l'autre, avec une pause d'1,5 s (le second revient en arrière : le cache doit servir).
@MainActor
enum Fluidity {
    static func runIfAsked(_ model: SearchModel) async {
        let defaults = UserDefaults.standard
        let focusCount = defaults.integer(forKey: "focusSearch")
        let typing = defaults.string(forKey: "typeScript")
        guard focusCount > 0 || typing != nil else { return }
        // Laisse le lancement finir (et le premier écran devenir interactif).
        try? await Task.sleep(for: .seconds(2))
        if defaults.bool(forKey: "focusPlainFieldFirst") { await measurePlainField() }
        for n in 0..<focusCount {
            await measureFocus(number: n + 1)
            try? await Task.sleep(for: .seconds(1.5))
        }
        if let typing {
            let interval = defaults.integer(forKey: "typeInterval")
            await type(typing, every: .milliseconds(interval > 0 ? interval : 120), into: model)
        }
    }

    /// Le champ de la barre de recherche (`.searchable` crée un `UISearchBar` de UIKit).
    private static func searchField() -> UISearchTextField? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
        func find(_ view: UIView) -> UISearchBar? {
            if let bar = view as? UISearchBar { return bar }
            for sub in view.subviews { if let bar = find(sub) { return bar } }
            return nil
        }
        return window.flatMap(find)?.searchTextField
    }

    /// `-focusPlainFieldFirst YES` : avant la barre de recherche, donne le focus à un simple
    /// `UITextField` de UIKit, hors de l'écran (sans SwiftUI). Sépare ce que coûte le système de
    /// saisie d'iOS (chargé au premier focus de l'app) de ce que coûte la barre de SwiftUI.
    private static func measurePlainField() async {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: { $0.isKeyWindow }) else { return }
        let field = UITextField(frame: CGRect(x: -100, y: -100, width: 10, height: 10))
        window.addSubview(field)
        MainThreadWatch.shared.phase = "focus d'un UITextField"
        let began = ContinuousClock.now
        field.becomeFirstResponder()
        let ms = began.duration(to: .now).preciseMilliseconds
        try? await Task.sleep(for: .seconds(1))
        Launch.log.notice("Champ UIKit : becomeFirstResponder \(ms, format: .fixed(precision: 1)) ms ; fil principal bloqué \(MainThreadWatch.shared.blockedInPhase, format: .fixed(precision: 0)) ms")
        field.resignFirstResponder()
        field.removeFromSuperview()
        try? await Task.sleep(for: .seconds(1))
    }

    private static func measureFocus(number: Int) async {
        guard let field = searchField() else {
            Launch.log.error("Clavier n°\(number) : barre de recherche introuvable")
            return
        }
        let center = NotificationCenter.default
        let began = ContinuousClock.now
        MainThreadWatch.shared.phase = "focus de la recherche n°\(number)"
        let signpost = Launch.signposter.beginInterval("focus de la recherche")
        var willShow: Double?
        let willObserver = center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { willShow = willShow ?? began.duration(to: .now).preciseMilliseconds }
        }
        field.becomeFirstResponder()
        let focusCall = began.duration(to: .now).preciseMilliseconds
        // Attend « clavier affiché » (3 s au plus).
        let shown: Double? = await withCheckedContinuation { continuation in
            final class Once: @unchecked Sendable {
                var continuation: CheckedContinuation<Double?, Never>?
                var observer: NSObjectProtocol?
            }
            let once = Once()
            once.continuation = continuation
            once.observer = center.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    once.continuation?.resume(returning: began.duration(to: .now).preciseMilliseconds)
                    once.continuation = nil
                    if let observer = once.observer { center.removeObserver(observer) }
                }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                once.continuation?.resume(returning: nil)
                once.continuation = nil
                if let observer = once.observer { center.removeObserver(observer) }
            }
        }
        center.removeObserver(willObserver)
        Launch.signposter.endInterval("focus de la recherche", signpost)
        let blocked = MainThreadWatch.shared.blockedInPhase
        Launch.log.notice("""
            Clavier n°\(number) : becomeFirstResponder \(focusCall, format: .fixed(precision: 1)) ms, \
            « va s'afficher » à \(willShow ?? -1, format: .fixed(precision: 1)) ms, \
            affiché à \(shown ?? -1, format: .fixed(precision: 1)) ms ; \
            fil principal bloqué \(blocked, format: .fixed(precision: 0)) ms au total (blocages > 50 ms)
            """)
        try? await Task.sleep(for: .seconds(1.5))
        field.resignFirstResponder()
        MainThreadWatch.shared.phase = "après le focus n°\(number)"
    }

    private static func type(_ script: String, every interval: Duration, into model: SearchModel) async {
        for text in script.split(separator: "|").map(String.init) {
            let before = model.suggestionRequests
            MainThreadWatch.shared.phase = "saisie de « \(text) »"
            let began = ContinuousClock.now
            // Repart du texte commun avec la saisie précédente, comme un doigt qui efface puis tape.
            var current = model.query
            while !text.hasPrefix(current) {
                current.removeLast()
                model.query = current
                try? await Task.sleep(for: interval)
            }
            for letter in text.dropFirst(current.count) {
                current.append(letter)
                model.query = current
                try? await Task.sleep(for: interval)
            }
            let typed = began.duration(to: .now).preciseMilliseconds
            try? await Task.sleep(for: .seconds(1.5))
            Launch.log.notice("""
                Saisie de « \(text, privacy: .public) » (une lettre toutes les \(interval.preciseMilliseconds, format: .fixed(precision: 0)) ms, \
                \(typed, format: .fixed(precision: 0)) ms) : \(model.suggestionRequests - before) requêtes de suggestions, \
                \(model.suggestions.count) suggestions affichées ; fil principal bloqué \(MainThreadWatch.shared.blockedInPhase, format: .fixed(precision: 0)) ms
                """)
        }
    }
}
#endif
