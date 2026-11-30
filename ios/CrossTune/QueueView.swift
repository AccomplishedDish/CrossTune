// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Shared
import SwiftUI

/// L'écran de la file d'attente, ouvert depuis le lecteur plein écran.
///
/// Trois parties : les titres déjà joués, le titre en cours (mis en évidence) et les titres à
/// suivre. Seuls ces derniers se modifient :
/// - **glisser** une ligne vers la gauche la retire (`.onDelete`) ;
/// - **réordonner** : « Modifier » affiche les poignées (≡) à droite de chaque ligne ; on peut aussi,
///   sans passer par « Modifier », garder le doigt appuyé sur une ligne puis la déplacer (`.onMove`).
///
/// Toucher une ligne joue ce titre.
struct QueueView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsClear = false
    /// Le mode édition de la liste (poignées pour réordonner), basculé par « Modifier ».
    @State private var editMode: EditMode = .inactive

    private var queue: QueueModel { player.queue }

    var body: some View {
        NavigationStack {
            // ScrollViewReader : de quoi faire défiler la liste jusqu'au titre en cours à l'ouverture.
            ScrollViewReader { proxy in
                List {
                    history
                    nowPlaying
                    upNext
                }
                .listStyle(.insetGrouped)
                .environment(\.editMode, $editMode)
                .onAppear {
                    if let id = queue.current?.id { proxy.scrollTo(id, anchor: .top) }
                }
            }
            .navigationTitle("File d'attente")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("OK") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Vider", systemImage: "trash", role: .destructive) { confirmsClear = true }
                        .disabled(queue.entries.count <= 1)
                    // Comme EditButton, mais en français : EditButton prend la langue de l'iPhone
                    // quand l'app ne déclare pas de langue (« Edit » sur un iPhone en anglais).
                    Button(editMode.isEditing ? "Terminé" : "Modifier") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                    .fontWeight(editMode.isEditing ? .semibold : .regular)
                }
            }
            .confirmationDialog("Vider la file ?", isPresented: $confirmsClear, titleVisibility: .visible) {
                Button("Vider la file", role: .destructive) { player.clearQueue() }
            } message: {
                Text("Le titre en cours continue ; les titres à venir sont retirés. La radio en proposera de nouveaux.")
            }
        }
    }

    /// Les titres déjà joués (ce qui précède le titre en cours), pour revenir en arrière.
    @ViewBuilder
    private var history: some View {
        if let index = queue.currentIndex, index > 0 {
            Section("Déjà joués") {
                ForEach(queue.entries[..<index]) { entry in
                    row(entry).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var nowPlaying: some View {
        if let entry = queue.current {
            Section("En cours") {
                HStack(spacing: 8) {
                    SearchResultRow(item: entry.item)
                        .fontWeight(.semibold)
                    // Le haut-parleur s'anime pendant la lecture.
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(.tint)
                        .symbolEffect(.variableColor.iterative, isActive: player.status == .playing)
                        .accessibilityLabel(player.status == .playing ? "En lecture" : "En pause")
                }
                .id(entry.id)
                .listRowBackground(Color.accentColor.opacity(0.15))
            }
        }
    }

    private var upNext: some View {
        // Les places de `upcoming` sont celles de toute la file : `base` sert à traduire les places
        // de cette section (0, 1, 2…) en places de la file, pour `.onDelete` et `.onMove`.
        let upcoming = Array(queue.upcoming)
        let base = (queue.currentIndex ?? -1) + 1
        return Section {
            ForEach(upcoming) { entry in
                row(entry)
            }
            .onDelete { offsets in
                player.removeFromQueue(atOffsets: IndexSet(offsets.map { $0 + base }))
            }
            .onMove { source, destination in
                player.moveInQueue(fromOffsets: IndexSet(source.map { $0 + base }), toOffset: destination + base)
            }
        } header: {
            Text(upcoming.isEmpty ? "À suivre" : "À suivre (\(upcoming.count))")
        } footer: {
            radioFooter
        }
    }

    @ViewBuilder
    private var radioFooter: some View {
        if queue.isLoadingRadio {
            Label("La radio cherche des titres…", systemImage: "dot.radiowaves.left.and.right")
        } else if queue.hasRadio {
            Label("La radio ajoute des titres à la fin de la file.", systemImage: "dot.radiowaves.left.and.right")
        } else if queue.upcoming.isEmpty {
            Text("Appui long sur un résultat de recherche : « Lire ensuite » ou « Ajouter à la file ».")
        }
    }

    /// Une ligne qu'on peut toucher pour jouer ce titre.
    private func row(_ entry: QueueEntry) -> some View {
        Button { player.jump(to: entry) } label: {
            SearchResultRow(item: entry.item)
        }
        .buttonStyle(.plain)
        .id(entry.id)
    }
}
