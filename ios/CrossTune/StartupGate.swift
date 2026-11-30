// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Foundation

/// Ce qui attend que le titre en cours ait démarré : la radio et la préparation des autres titres.
///
/// Pourquoi : au démarrage d'un titre, son adresse puis le début de son fichier sont sur le chemin
/// du premier son. Tout autre travail réseau lancé en même temps (radio : deux requêtes `next` ;
/// préparation de 3 titres : requêtes player, vérification, en-tête de chaque fichier) lui dispute
/// la connexion. Mesuré au simulateur : la préparation des suivants partait au signal « lecture »
/// d'AVPlayer, qui arrive avec `playImmediately` *avant* que la piste soit prête, et le premier son
/// d'un titre lancé depuis la recherche passait de ~0,7 s à 3 s, parfois 8 s.
///
/// La règle : de `trackLoading` (un titre se charge) à `trackStarted` (son premier son, ou son
/// échec), le travail demandé par `run` est mis de côté, puis rendu dans l'ordre. Rien que de
/// la logique, testée par CrossTuneTests/StartupGateTests.swift.
struct StartupGate {
    /// Un travail réseau secondaire.
    enum Work: Equatable {
        /// La radio de la place `seed` de la file (toucher un résultat de recherche).
        case radio(seed: UUID)
        /// La page suivante de la radio, ou la radio du dernier titre (`refillRadioIfNeeded`).
        case refillRadio
        /// Préparer le titre précédent et les suivants (`prepareUpcoming`).
        case prepare
    }

    /// Vrai entre le début du chargement d'un titre et son démarrage.
    private(set) var isStarting = false
    /// Le travail mis de côté, dans l'ordre des demandes, sans doublon.
    private(set) var waiting: [Work] = []

    /// Un titre commence à se charger. Ce qui attendait déjà reste dû (la radio demandée par la
    /// recherche vaut encore si l'utilisateur passe aussitôt au titre suivant).
    mutating func trackLoading() {
        isStarting = true
    }

    /// Demande à faire `work`. Vrai : à faire tout de suite. Faux : mis de côté jusqu'au démarrage.
    mutating func run(_ work: Work) -> Bool {
        guard isStarting else { return true }
        // Une seule radio : la dernière demandée remplace la précédente.
        if case .radio = work { waiting.removeAll { if case .radio = $0 { true } else { false } } }
        if !waiting.contains(work) { waiting.append(work) }
        return false
    }

    /// Le titre a démarré (ou échoué) : renvoie le travail mis de côté, à faire maintenant.
    mutating func trackStarted() -> [Work] {
        isStarting = false
        defer { waiting = [] }
        return waiting
    }

    /// Une nouvelle file remplace l'ancienne : ce qui la concernait est oublié.
    mutating func forgetWaiting() {
        waiting = []
    }
}
