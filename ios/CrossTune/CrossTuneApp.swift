// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Shared
import SwiftUI

/// Point d'entrée de l'app. `@main` dit à Swift que c'est ici que tout démarre.
///
/// En SwiftUI, une app est une `Scene` (ici une fenêtre, `WindowGroup`) qui contient des vues.
@main
struct CrossTuneApp: App {
    /// Le lecteur, unique pour toute l'app. `@State` le garde en vie aussi longtemps que l'app.
    @State private var player: PlayerController

    init() {
        Launch.mark("début de main")
        #if DEBUG || MEASURE
        MainThreadWatch.shared.startIfAsked()
        #endif
        // La page BotGuard du client web (plan B de la lecture, étape 10). Rien n'est créé ici :
        // la WebView ne naît qu'au premier PoToken demandé, donc seulement si VISIONOS, ses
        // variantes et IOS ont tous échoué (ou avec le réglage Debug « Forcer le client web »).
        // C'est aussi le premier appel à Kotlin : il démarre son environnement d'exécution.
        Launch.step("Kotlin : installBotGuardPage") {
            installBotGuardPage(page: BotGuardWebPage())
        }
        #if DEBUG
        // « Forcer le client web » (À propos → Debug, ou l'argument -forceWebClient YES).
        Launch.step("Kotlin : réglages Debug") { StreamLog.apply() }
        #endif
        _player = State(initialValue: Launch.step("création du lecteur") { PlayerController() })
    }

    var body: some Scene {
        WindowGroup {
            SearchView()
                // Rend le lecteur accessible à toutes les vues : `@Environment(PlayerController.self)`.
                .environment(player)
        }
    }
}
