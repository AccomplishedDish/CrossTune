// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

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
                // Toucher une chanson la lance.
                Button { player.play(item) } label: {
                    SearchResultRow(item: item)
                }
                // Sans ce style, tout le texte du bouton serait coloré comme un lien.
                .buttonStyle(.plain)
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
    ///   compte depuis la fin (-10 = 10 s avant la fin).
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
                player.play(first)
                break
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if defaults.bool(forKey: "openNowPlaying") { showsNowPlaying = true }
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
