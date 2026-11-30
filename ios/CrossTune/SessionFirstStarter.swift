// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

/// La règle « **session audio active d'abord, AVPlayer ensuite** ».
///
/// Pourquoi : iOS ne montre une app sur l'écran verrouillé, dans la Dynamic Island et dans le
/// Centre de contrôle que si sa session audio `.playback` est active au moment où le son démarre.
/// La ronde « fluidité » avait déplacé l'activation sur une file à part sans l'attendre : AVPlayer
/// partait avant elle, et l'iPhone n'affichait plus CrossTune (régression du 30 nov. 2026).
///
/// Chaque lecture passe donc par `start` : on attend (`await`) l'activation, qui se fait hors du
/// fil principal (`AudioSession`), puis on lance AVPlayer, **si on le veut encore**. Entre-temps,
/// l'utilisateur a pu mettre en pause ou changer de titre : une demande plus récente, ou `cancel()`,
/// remplace la précédente, qui ne lancera rien. Testé par CrossTuneTests/SessionFirstTests.swift.
@MainActor
final class SessionFirstStarter {
    private let session: any AudioSessionActivating
    /// Numéro de la dernière demande : seule elle peut lancer la lecture.
    private var generation = 0

    init(session: any AudioSessionActivating) {
        self.session = session
    }

    /// Active la session, puis appelle `play` si cette demande est toujours la dernière et que
    /// `stillWanted()` est vrai. `play` reçoit le résultat de l'activation : si elle a échoué (rare,
    /// par exemple pendant un appel), on joue quand même, comme avant la ronde « fluidité », et
    /// AVPlayer échouera ou attendra de lui-même ; mais jamais avant la réponse d'iOS.
    func start(
        stillWanted: @escaping @MainActor () -> Bool,
        play: @escaping @MainActor (_ sessionActive: Bool) -> Void
    ) {
        generation += 1
        let number = generation
        // La Task hérite du MainActor de la classe : `generation`, `stillWanted` et `play` sont lus
        // sur le fil principal ; seule l'attente de l'activation se passe ailleurs.
        Task {
            let active = await session.activate()
            guard number == generation, stillWanted() else { return }
            play(active)
        }
    }

    /// Une demande en attente de la session ne lancera pas la lecture (pause, titre retiré).
    func cancel() {
        generation += 1
    }
}
