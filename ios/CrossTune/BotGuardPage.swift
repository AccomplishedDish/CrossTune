// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation
import OSLog
import Shared
import WebKit

/// La page qui fait tourner BotGuard pour fabriquer les PoToken du client web (étape 10).
///
/// Une `WKWebView` **cachée** (jamais ajoutée à l'écran) charge `po_token.html` et exécute le
/// JavaScript que lui envoie Kotlin (`shared/…/PoToken.kt`), qui mène tout l'enchaînement : voir
/// `docs/reference-youtube/potoken.md`. Elle n'a que ce rôle :
/// - **aucune requête** : une règle de contenu bloque tout ce que la page voudrait charger, et toute
///   navigation après le premier chargement est refusée (comme `blockNetworkLoads` chez InterTune) ;
/// - **rien de gardé** : stockage « non persistant » (ni cookie, ni cache, ni stockage local) ;
/// - **détruite** dès que Kotlin le demande (après une erreur), et après 5 min sans servir ;
/// - **délai maximal** de 10 s par script, en plus des 20 s de Kotlin pour tout le jeton.
///
/// Kotlin appelle `load`, `run` et `close` depuis n'importe quel fil (ce sont des méthodes de
/// l'interface Kotlin `BotGuardPage`) ; une WebView ne se touche que sur le fil principal, d'où
/// les `Task { @MainActor in … }`.
final class BotGuardWebPage: NSObject, BotGuardPage, @unchecked Sendable {
    // @unchecked Sendable : l'objet est appelé par Kotlin depuis d'autres fils, mais tout son état
    // (`state`) n'est lu et modifié que sur le fil principal, par `MainActor`.

    /// Les « complétions » de Kotlin ne sont pas marquées `Sendable` (Kotlin ne le sait pas) : cette
    /// boîte les fait passer au fil principal. Chacune n'est appelée qu'une fois, là-bas.
    private struct Completion<T>: @unchecked Sendable { let call: T }

    /// L'état de la WebView, sur le fil principal seulement.
    @MainActor private final class State {
        var webView: WKWebView?
        var navigation: NavigationGuard?
        var idleTimer: Task<Void, Never>?
    }

    @MainActor private lazy var state = State()

    private let log = Logger(subsystem: "dev.accomplished.crosstune", category: "PoToken")

    /// Temps sans demande de jeton après lequel la WebView est détruite (sa mémoire est rendue).
    private static let idleLifetime: Duration = .seconds(5 * 60)
    /// Délai maximal d'un chargement ou d'un script.
    private static let scriptTimeout: Duration = .seconds(10)
    /// Tout ce que la page pourrait demander au réseau est bloqué (le document lui-même, fourni
    /// par `loadHTMLString`, ne passe pas par le réseau).
    private static let blockEverything = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]
        """

    // MARK: - Interface Kotlin

    func load(completion: @escaping (String?) -> Void) {
        let done = Completion(call: completion)
        Task { @MainActor in
            let started = ContinuousClock.now
            do {
                try await self.loadPage()
                self.log.notice("Page BotGuard chargée en \(started.duration(to: .now).milliseconds) ms")
                done.call(nil)
            } catch {
                self.destroy(reason: "chargement impossible")
                done.call(error.localizedDescription)
            }
        }
    }

    func run(script: String, completion: @escaping (String?, String?) -> Void) {
        let done = Completion(call: completion)
        Task { @MainActor in
            guard let webView = self.state.webView else {
                done.call(nil, "page BotGuard absente (détruite ou jamais chargée)")
                return
            }
            self.restartIdleTimer()
            do {
                let text = try await Self.withTimeout(Self.scriptTimeout) { () async throws -> String in
                    let result = try await webView.callAsyncJavaScript(script, contentWorld: .page)
                    guard let text = result as? String else {
                        throw PageError("résultat JavaScript inattendu (\(String(describing: result).prefix(60)))")
                    }
                    return text
                }
                done.call(text, nil)
            } catch {
                done.call(nil, Self.describe(error))
            }
        }
    }

    func close() {
        Task { @MainActor in self.destroy(reason: "demandé par Kotlin") }
    }

    // MARK: - WebView

    /// Crée une WebView neuve (en détruisant l'ancienne) et y charge `po_token.html`.
    @MainActor private func loadPage() async throws {
        destroy(reason: nil)
        guard let url = Bundle.main.url(forResource: "po_token", withExtension: "html"),
              let html = try? String(contentsOf: url, encoding: .utf8)
        else { throw PageError("po_token.html manque dans l'app") }

        let configuration = WKWebViewConfiguration()
        // Rien n'est écrit sur l'iPhone : ni cookie, ni cache, ni stockage local.
        configuration.websiteDataStore = .nonPersistent()
        configuration.suppressesIncrementalRendering = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        if let store = WKContentRuleListStore.default(),
           let rules = try? await store.compileContentRuleList(
               forIdentifier: "crosstune.botguard.block", encodedContentRuleList: Self.blockEverything)
        {
            configuration.userContentController.add(rules)
        } else {
            throw PageError("règle de blocage du réseau impossible à compiler")
        }

        // Une petite WebView hors écran : jamais ajoutée à une fenêtre.
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        webView.customUserAgent = botGuardUserAgent()
        let guardian = NavigationGuard()
        webView.navigationDelegate = guardian
        state.webView = webView
        state.navigation = guardian

        try await Self.withTimeout(Self.scriptTimeout) {
            try await guardian.waitForFirstLoad {
                // L'adresse de base youtube.com : BotGuard vérifie où il tourne (comme InterTune).
                webView.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
            }
        }
        restartIdleTimer()
    }

    /// Détruit la WebView : plus aucun JavaScript ne tourne, sa mémoire est rendue.
    @MainActor private func destroy(reason: String?) {
        state.idleTimer?.cancel()
        state.idleTimer = nil
        guard let webView = state.webView else { return }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeAllContentRuleLists()
        state.webView = nil
        state.navigation = nil
        if let reason { log.notice("Page BotGuard détruite (\(reason, privacy: .public))") }
    }

    @MainActor private func restartIdleTimer() {
        state.idleTimer?.cancel()
        state.idleTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.idleLifetime)
            guard !Task.isCancelled else { return }
            self?.destroy(reason: "5 min sans jeton demandé")
        }
    }

    // MARK: - Outils

    private struct PageError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// Le message d'une erreur JavaScript, sans la pile de WebKit.
    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if let message = nsError.userInfo["WKJavaScriptExceptionMessage"] as? String { return message }
        return error.localizedDescription
    }

    /// Lance `work` et abandonne au bout de `limit` : le premier des deux qui finit l'emporte. Le
    /// script peut continuer dans la page, mais Kotlin reçoit l'erreur et fera détruire la page.
    @MainActor private static func withTimeout<T: Sendable>(
        _ limit: Duration, _ work: @escaping @MainActor () async throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let once = FirstResult(continuation)
            let timer = Task {
                try await Task.sleep(for: limit)
                once.resume(.failure(PageError("délai de \(limit.components.seconds) s dépassé")))
            }
            Task { @MainActor in
                do { once.resume(.success(try await work())) } catch { once.resume(.failure(error)) }
                timer.cancel()
            }
        }
    }
}

/// Une continuation reprise une seule fois, par le premier qui arrive (le travail ou le délai).
private final class FirstResult<T: Sendable>: @unchecked Sendable {
    // @unchecked Sendable : `continuation` n'est touchée que sous `lock`.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

    func resume(_ result: Result<T, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}

/// Refuse toute navigation après le premier chargement, et prévient quand celui-ci est fini.
@MainActor private final class NavigationGuard: NSObject, WKNavigationDelegate {
    private var loaded = false
    private var waiter: CheckedContinuation<Void, Error>?

    func waitForFirstLoad(start: () -> Void) async throws {
        try await withCheckedThrowingContinuation { continuation in
            waiter = continuation
            start()
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        loaded ? .cancel : .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        waiter?.resume()
        waiter = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        waiter?.resume(throwing: error)
        waiter = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        waiter?.resume(throwing: error)
        waiter = nil
    }

    /// Le processus de la page est mort (mémoire…) : la prochaine demande échouera et Kotlin
    /// recréera la page.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loaded = true
        waiter?.resume(throwing: URLError(.cancelled))
        waiter = nil
    }
}

extension Duration {
    /// La durée en millisecondes entières, pour le journal.
    var milliseconds: Int64 {
        components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000
    }
}
