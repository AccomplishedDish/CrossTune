// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Shared // Le framework Kotlin (module shared), produit par Gradle. Voir CLAUDE.md.
import SwiftUI

/// Écran provisoire de l'étape 4 : prouve que Swift appelle bien le code Kotlin.
struct ContentView: View {
    /// Les trois états possibles de la vérification d'innertubex.
    ///
    /// Un `enum` avec des valeurs associées (`succes(String)`) garantit qu'on ne peut pas être à la
    /// fois « en cours » et « en erreur » : l'écran affiche toujours un seul état cohérent.
    enum EtatVerification {
        case enCours
        case succes(String)
        case erreur(String)
    }

    /// `@State` : une valeur que la vue possède. Quand elle change, SwiftUI redessine la vue.
    @State private var etat: EtatVerification = .enCours

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("CrossTune")
                .font(.largeTitle.bold())

            GroupBox("ping()") {
                // ping() est une fonction Kotlin normale (pas suspend) : appel direct, synchrone.
                Text(ping())
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("innertubexCheck()") {
                vueVerification
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer()
        }
        .padding()
        // `.task` lance du code async quand la vue apparaît, et l'annule si elle disparaît.
        // Grâce à SKIE, annuler la Task Swift annule aussi la coroutine Kotlin.
        .task { await verifier() }
    }

    /// Le contenu de la boîte selon l'état. `@ViewBuilder` permet de renvoyer des vues différentes
    /// selon la branche du `switch`.
    @ViewBuilder
    private var vueVerification: some View {
        switch etat {
        case .enCours:
            HStack(spacing: 8) {
                ProgressView()
                Text("Chargement du solveur…")
                    .foregroundStyle(.secondary)
            }
        case .succes(let texte):
            Label(texte, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .erreur(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Button("Réessayer") {
                    Task { await verifier() }
                }
            }
        }
    }

    /// Appelle la fonction Kotlin `suspend fun innertubexCheck()`.
    ///
    /// SKIE la transforme en `func innertubexCheck() async throws -> String` : on l'attend avec
    /// `await`, et une exception Kotlin arrive ici comme une `Error` Swift, attrapée par `catch`.
    private func verifier() async {
        etat = .enCours
        do {
            etat = .succes(try await innertubexCheck())
        } catch is CancellationError {
            // La vue a disparu : rien à afficher.
        } catch {
            etat = .erreur(error.localizedDescription)
        }
    }
}

#Preview {
    ContentView()
}
