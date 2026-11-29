// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import SwiftUI

/// Point d'entrée de l'app. `@main` dit à Swift que c'est ici que tout démarre.
///
/// En SwiftUI, une app est une `Scene` (ici une fenêtre, `WindowGroup`) qui contient des vues.
@main
struct CrossTuneApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
