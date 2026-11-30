// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import OSLog
import UIKit

/// Prépare le système de saisie d'iOS (le clavier) juste après le lancement, pour que le premier
/// toucher de la barre de recherche réponde aussitôt.
///
/// Mesuré au simulateur (Release) : le **premier** focus d'un champ de texte dans l'app occupe le
/// fil principal 130 à 400 ms, même pour un simple `UITextField` sans SwiftUI : iOS charge alors
/// son système de saisie (clavier, dispositions, prédictions). Les focus suivants coûtent 25 à
/// 40 ms. Ce chargement ne peut se faire que sur le fil principal ; on ne peut que choisir son
/// moment : une fois le premier écran affiché et interactif, plutôt qu'au toucher de l'utilisateur.
///
/// Comment : un champ invisible reçoit le focus puis le rend **dans le même tour** de la boucle
/// principale. iOS charge son système de saisie, mais le clavier n'a pas le temps de s'afficher.
@MainActor
enum KeyboardWarmup {
    private static let log = Logger(subsystem: "dev.accomplished.crosstune", category: "Launch")
    private static var done = false

    /// Appelée une fois, après le premier écran interactif (`Launch.firstScreenAppeared`).
    static func run() {
        guard !done else { return }
        done = true
        // Avec VoiceOver, un focus, même bref, pourrait être annoncé : on n'y touche pas.
        guard !UIAccessibility.isVoiceOverRunning else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow),
              !hasEditingField(in: window)  // l'utilisateur a déjà touché la barre : trop tard
        else { return }
        let state = Launch.signposter.beginInterval("préparation du clavier")
        let began = ContinuousClock.now
        let field = UITextField(frame: CGRect(x: -10, y: -10, width: 1, height: 1))
        // Les mêmes réglages que la barre de recherche (SearchView).
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.isAccessibilityElement = false
        window.addSubview(field)
        field.becomeFirstResponder()
        field.resignFirstResponder()
        field.removeFromSuperview()
        Launch.signposter.endInterval("préparation du clavier", state)
        log.notice("Clavier préparé en \(began.duration(to: .now).preciseMilliseconds, format: .fixed(precision: 1)) ms (à \(Launch.elapsed(), format: .fixed(precision: 0)) ms du début du processus)")
    }

    private static func hasEditingField(in view: UIView) -> Bool {
        if let field = view as? UITextField, field.isFirstResponder { return true }
        return view.subviews.contains(where: hasEditingField)
    }
}
