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
        .task { startDebugSearchIfAsked() }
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
                Button { model.select(item) } label: {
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

    /// En Debug seulement : `-searchQuery "daft punk"` au lancement pré-remplit et lance la
    /// recherche, pour les captures automatiques. UserDefaults lit tout seul les arguments de
    /// lancement de la forme `-clé valeur`.
    private func startDebugSearchIfAsked() {
        #if DEBUG
        if let query = UserDefaults.standard.string(forKey: "searchQuery"), model.query.isEmpty {
            model.query = query
            model.search()
        }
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
}
