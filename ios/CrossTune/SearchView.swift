// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import AVFoundation
import Shared
import SwiftUI

/// L'écran principal : la recherche de chansons sur YouTube Music.
struct SearchView: View {
    /// `@State` garde le modèle en vie tant que la vue existe (avec `@Observable`, c'est la façon
    /// recommandée depuis iOS 17 ; avant, on utilisait `@StateObject`).
    @State private var model = SearchModel()
    @State private var showsAbout = false
    @State private var showsNowPlaying = false
    /// Le lecteur partagé, fourni par `CrossTuneApp` (`.environment(player)`).
    @Environment(PlayerController.self) private var player

    var body: some View {
        // NavigationStack fournit la barre de titre, où `.searchable` place la barre de recherche.
        NavigationStack {
            content
                .navigationTitle("Recherche")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("À propos", systemImage: "info.circle") { showsAbout = true }
                    }
                }
                .sheet(isPresented: $showsAbout) { AboutView() }
                // Le mini-lecteur se pose sous la liste, qui se raccourcit d'autant (rien n'est caché).
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    MiniPlayerView(showsNowPlaying: $showsNowPlaying)
                }
                .sheet(isPresented: $showsNowPlaying) { NowPlayingView() }
        }
        // La barre de recherche, toujours visible, liée à `model.query`.
        .searchable(
            text: $model.query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Titre, artiste, album"
        )
        // Les suggestions s'affichent sous la barre pendant la saisie. Toucher une suggestion lance
        // directement sa recherche, comme la touche « Rechercher ». (`.searchCompletion`, utilisé
        // avant, ne faisait que remplir la barre : il fallait encore appuyer sur « Rechercher ».)
        .searchSuggestions {
            ForEach(model.suggestions, id: \.self) { suggestion in
                Button {
                    model.search(suggestion)
                    hideKeyboard()
                } label: {
                    Label(suggestion, systemImage: "magnifyingglass")
                }
                // Même apparence qu'une suggestion normale (texte non coloré comme un lien).
                .foregroundStyle(.primary)
            }
        }
        // Pas de majuscule ni de correction automatiques : « daft punk » reste « daft punk ».
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .onSubmit(of: .search) { model.search() }
        // Relancée (et la précédente annulée) à chaque changement du texte.
        .task(id: model.query) { await model.loadSuggestions(for: model.query) }
        .task { await runDebugScenarioIfAsked() }
    }

    /// Le contenu selon l'état du modèle.
    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle:
            ContentUnavailableView(
                "Chercher une chanson",
                systemImage: "music.note",
                description: Text("Tape un titre ou un artiste, par exemple « daft punk ».")
            )
        case .loading:
            ProgressView("Recherche…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .empty:
            // La vue « aucun résultat » toute faite d'Apple.
            ContentUnavailableView.search(text: model.query)
        case .failure(let message):
            ContentUnavailableView {
                Label("La recherche a échoué", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Réessayer") { model.search() }
                    .buttonStyle(.borderedProminent)
            }
        case .results(let items):
            List(items, id: \.videoId) { item in
                // Toucher une chanson la lance, suivie de sa radio (une nouvelle file).
                Button { player.playFromSearch(item) } label: {
                    SearchResultRow(item: item)
                }
                // Sans ce style, tout le texte du bouton serait coloré comme un lien.
                .buttonStyle(.plain)
                // Appui long : le menu contextuel, pour ajouter la chanson à la file en cours.
                .contextMenu {
                    Button("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        player.playNext(item)
                    }
                    Button("Ajouter à la file", systemImage: "text.line.last.and.arrowtriangle.forward") {
                        player.addToQueue(item)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    /// Range le clavier sans vider la barre de recherche. SwiftUI n'a pas d'outil pour ça en
    /// iOS 17 (`searchFocused` n'existe qu'à partir d'iOS 18) : on demande à UIKit de retirer le
    /// « focus » du champ actif.
    private func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
        )
    }

    /// En Debug seulement, pour les vérifications et captures automatiques. UserDefaults lit tout
    /// seul les arguments de lancement de la forme `-clé valeur` :
    /// - `-searchQuery "daft punk"` pré-remplit et lance la recherche ;
    /// - `-autoplayFirst YES` lance ensuite le premier résultat ;
    /// - `-openNowPlaying YES` ouvre le lecteur plein écran ;
    /// - `-seekToEndAfter 35` : une fois la position à 35 s, se déplace à 10 s de la fin ;
    /// - `-seekScript "0:100 8:30 0.3:60"` : une suite de déplacements « attente:cible », en
    ///   secondes, comptées depuis le lancement de la chanson (l'attente) ; une cible négative se
    ///   compte depuis la fin (-10 = 10 s avant la fin) ;
    /// - `-simulateInterruption "10:6"` : 10 s après le lancement, envoie une fausse interruption
    ///   (comme un appel), terminée 6 s plus tard avec « reprise proposée » ;
    /// - `-simulateRouteLoss 10` : 10 s après le lancement, fait comme si les écouteurs étaient débranchés ;
    /// - `-pauseFor "10:30"` : 10 s après le lancement, pause de 30 s puis reprise ;
    /// - `-chainTracks 3` (étape 8) : pour chacun des 3 premiers titres de la file, une fois la
    ///   lecture partie, saute à 25 s de la fin ; le titre suivant (préparé dès le début du titre)
    ///   doit démarrer seul. Le journal dit « Préparé à l’avance » puis « Enchaînement n°… » ;
    /// - `-skipScript "next far near"` (mesure du saut de titre) : une fois la radio arrivée, pour
    ///   chaque mot, attend que le titre joue depuis 4 s puis : `next` touche « Suivant » ; `far`
    ///   saute au 5e titre plus loin dans la file (jamais préparé) ; `near` se place à 25 s de la
    ///   fin, attend 7 s (le suivant se prépare) puis touche « Suivant ». Le journal donne
    ///   « Saut n°… : premier son en … ms » ;
    /// - `-openQueue YES` : ouvre l'écran de la file dans le lecteur plein écran ;
    /// - `-openLyrics YES` (étape 9) : montre les paroles dans le lecteur plein écran (avec
    ///   `-openNowPlaying YES`) ; le journal (catégorie `Lyrics`) donne les débuts des lignes puis
    ///   chaque changement de ligne ;
    /// - `-skipToQueueIndex 47` : une fois la radio arrivée, saute au titre n°47 de la file ; s'il
    ///   reste alors 3 titres ou moins, la page suivante de la radio doit être demandée.
    /// Les trois derniers ne sont que des notifications imitées : ils vérifient la réaction de
    /// l'app, pas celle d'iOS (voir CLAUDE.md, tests sur l'iPhone).
    private func runDebugScenarioIfAsked() async {
        #if DEBUG
        let defaults = UserDefaults.standard
        guard let query = defaults.string(forKey: "searchQuery"), model.query.isEmpty else { return }
        model.query = query
        model.search()
        guard defaults.bool(forKey: "autoplayFirst") else { return }
        // Attend les résultats (20 s au plus), en regardant toutes les 200 ms.
        for _ in 0..<100 {
            if case .results(let items) = model.state, let first = items.first {
                player.playFromSearch(first)
                break
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if defaults.bool(forKey: "openNowPlaying") { showsNowPlaying = true }
        await simulateSystemEventsIfAsked(defaults)
        let skipTo = defaults.integer(forKey: "skipToQueueIndex")
        if skipTo > 0 {
            for _ in 0..<100 where player.queue.entries.count <= skipTo {
                try? await Task.sleep(for: .milliseconds(200))
            }
            if skipTo < player.queue.entries.count { player.jump(to: player.queue.entries[skipTo]) }
        }
        if let script = defaults.string(forKey: "skipScript") {
            await runSkipScript(script)
            return
        }
        let chain = defaults.integer(forKey: "chainTracks")
        if chain > 0 {
            await chainTracks(chain)
            return
        }
        if let script = defaults.string(forKey: "seekScript") {
            for step in script.split(separator: " ") {
                let parts = step.split(separator: ":").compactMap { Double($0) }
                guard parts.count == 2 else { continue }
                try? await Task.sleep(for: .seconds(parts[0]))
                player.seek(to: parts[1] < 0 ? player.duration + parts[1] : parts[1])
            }
            return
        }
        let seekAfter = defaults.double(forKey: "seekToEndAfter")
        guard seekAfter > 0 else { return }
        while player.position < seekAfter || player.duration <= 0 {
            if case .failed = player.status { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
        player.seek(to: player.duration - 10)
        #endif
    }
}

#if DEBUG
extension SearchView {
    /// Voir `runDebugScenarioIfAsked` (`-chainTracks`).
    fileprivate func chainTracks(_ count: Int) async {
        for _ in 0..<count {
            // Attend que le titre en cours joue depuis 2 s (60 s au plus).
            let entry = player.queue.current
            for _ in 0..<300 {
                if player.status == .playing, player.position >= 2, player.duration > 30 { break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard player.status == .playing else { return }
            player.seek(to: player.duration - 25)
            // Attend que la file passe au titre suivant (40 s au plus).
            var waited = 0
            while player.queue.current == entry, waited < 200 {
                try? await Task.sleep(for: .milliseconds(200))
                waited += 1
            }
        }
    }

    /// Voir `runDebugScenarioIfAsked` (`-skipScript`).
    fileprivate func runSkipScript(_ script: String) async {
        // La radio d'abord (20 s au plus), pour avoir des titres où sauter.
        for _ in 0..<100 where player.queue.entries.count < 12 {
            try? await Task.sleep(for: .milliseconds(200))
        }
        for word in script.split(separator: " ") {
            // Le titre en cours joue depuis 4 s (60 s au plus).
            for _ in 0..<300 {
                if player.status == .playing, player.position >= 4, player.duration > 40 { break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard player.status == .playing else { return }
            switch word {
            case "far":
                guard let index = player.queue.currentIndex, index + 5 < player.queue.entries.count else { return }
                player.jump(to: player.queue.entries[index + 5])
            case "near":
                player.seek(to: player.duration - 25)
                try? await Task.sleep(for: .seconds(7))
                player.next()
            default:
                player.next()
            }
            // Laisse le temps au nouveau titre de démarrer avant le mot suivant.
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Voir `runDebugScenarioIfAsked`.
    fileprivate func simulateSystemEventsIfAsked(_ defaults: UserDefaults) async {
        let session = AVAudioSession.sharedInstance()
        let center = NotificationCenter.default
        func pair(_ key: String) -> (Double, Double)? {
            let parts = defaults.string(forKey: key)?.split(separator: ":").compactMap { Double($0) }
            guard let parts, parts.count == 2 else { return nil }
            return (parts[0], parts[1])
        }
        if let (after, length) = pair("simulateInterruption") {
            try? await Task.sleep(for: .seconds(after))
            center.post(name: AVAudioSession.interruptionNotification, object: session, userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
            ])
            try? await Task.sleep(for: .seconds(length))
            center.post(name: AVAudioSession.interruptionNotification, object: session, userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue,
            ])
        }
        let routeLoss = defaults.double(forKey: "simulateRouteLoss")
        if routeLoss > 0 {
            try? await Task.sleep(for: .seconds(routeLoss))
            center.post(name: AVAudioSession.routeChangeNotification, object: session, userInfo: [
                AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
            ])
        }
        if let (after, length) = pair("pauseFor") {
            try? await Task.sleep(for: .seconds(after))
            player.pause()
            try? await Task.sleep(for: .seconds(length))
            player.resume()
        }
    }
}
#endif

/// Une ligne de résultat : pochette, titre, artistes et durée.
struct SearchResultRow: View {
    let item: SearchResultItem

    var body: some View {
        HStack(spacing: 12) {
            // AsyncImage télécharge l'image elle-même et affiche `placeholder` en attendant.
            AsyncImage(url: URL(string: item.thumbnailUrl)) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.secondary.opacity(0.15)
                    .overlay { Image(systemName: "music.note").foregroundStyle(.secondary) }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body)
                    .lineLimit(1)
                // `artistsText` est une propriété Kotlin calculée (artistes séparés par des virgules).
                Text(item.artistsText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(item.durationText)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        // Toute la ligne réagit au toucher, pas seulement le texte.
        .contentShape(Rectangle())
    }
}

#Preview {
    SearchView()
        .environment(PlayerController())
}
