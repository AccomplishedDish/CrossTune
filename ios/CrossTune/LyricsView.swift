// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Shared
import SwiftUI

/// Les paroles, à la place de la pochette dans le lecteur plein écran (bouton « Paroles »).
struct LyricsView: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        switch player.lyrics.state {
        case .idle, .loading:
            VStack(spacing: 12) {
                ProgressView()
                Text("Recherche des paroles…").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notFound:
            ContentUnavailableView("Pas de paroles pour ce titre", systemImage: "quote.bubble")
        case .instrumental:
            ContentUnavailableView(
                "Titre instrumental", systemImage: "music.note",
                description: Text("Pas de paroles pour ce titre")
            )
        case .failed(let message):
            ContentUnavailableView {
                Label("Paroles indisponibles", systemImage: "exclamationmark.bubble")
            } description: {
                Text(message)
            } actions: {
                Button("Réessayer") { player.lyrics.retry() }
            }
        case .plain(let lyrics):
            PlainLyricsView(lyrics: lyrics)
        case .synced(let lyrics):
            SyncedLyricsView(lyrics: lyrics)
        }
    }
}

/// Des paroles sans temps : un texte qu'on fait défiler soi-même.
private struct PlainLyricsView: View {
    let lyrics: Lyrics

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.title3.weight(.semibold))
                }
                LyricsSourceLine(lyrics: lyrics, note: "Paroles non synchronisées")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
        }
    }
}

/// Des paroles synchronisées : la ligne en cours est mise en évidence et gardée au centre, avec un
/// défilement animé. Toucher une ligne déplace la lecture à son début. Faire défiler soi-même
/// suspend le suivi automatique pendant `pauseAfterScroll` secondes.
private struct SyncedLyricsView: View {
    @Environment(PlayerController.self) private var player
    let lyrics: Lyrics

    /// Faux pendant que l'utilisateur fait défiler les paroles lui-même (et un peu après).
    @State private var isFollowing = true
    @State private var resumeTask: Task<Void, Never>?
    static let pauseAfterScroll: Double = 4
    /// L'espace avant la première ligne : où défiler au début du titre.
    private static let topID = "début"

    var body: some View {
        let current = player.lyrics.currentLineIndex
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // De l'espace avant la première ligne et après la dernière, pour qu'elles
                    // puissent elles aussi venir au centre.
                    Color.clear.frame(height: 140).id(Self.topID)
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                        LyricsLineRow(text: line.text, isCurrent: index == current, isPast: current.map { index < $0 } ?? false)
                            .id(index)
                            .onTapGesture {
                                player.seek(to: Double(line.startMs) / 1000)
                                follow(proxy, to: index)
                            }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Lit à partir de cette ligne")
                    }
                    LyricsSourceLine(lyrics: lyrics, note: nil)
                    Color.clear.frame(height: 220)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Le doigt qui fait défiler : `simultaneousGesture` laisse la ScrollView défiler
            // normalement tout en nous prévenant (iOS 17 n'a pas encore `onScrollPhaseChange`).
            .simultaneousGesture(
                DragGesture(minimumDistance: 6).onChanged { _ in userScrolled(proxy) }
            )
            .onChange(of: player.lyrics.followTarget) { _, target in
                guard isFollowing else { return }
                withAnimation(.easeInOut(duration: 0.45)) { scroll(proxy, to: target) }
            }
            // Un déplacement (« Précédent », barre, ligne touchée) : on recentre tout de suite,
            // même pendant la pause du suivi après un défilement au doigt.
            .onChange(of: player.lyrics.resyncCount) {
                follow(proxy, to: player.lyrics.currentLineIndex)
            }
            .onAppear { scroll(proxy, to: player.lyrics.followTarget) }
        }
        .mask(
            // Les bords haut et bas s'estompent, comme dans les lecteurs de musique d'Apple.
            LinearGradient(
                stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        )
    }

    /// Le suivi s'arrête, et reprendra `pauseAfterScroll` secondes après le dernier mouvement.
    private func userScrolled(_ proxy: ScrollViewProxy) {
        isFollowing = false
        resumeTask?.cancel()
        resumeTask = Task {
            try? await Task.sleep(for: .seconds(Self.pauseAfterScroll))
            guard !Task.isCancelled else { return }
            follow(proxy, to: player.lyrics.currentLineIndex)
        }
    }

    /// Reprend le suivi tout de suite (après un toucher sur une ligne, ou la fin de la pause).
    private func follow(_ proxy: ScrollViewProxy, to index: Int?) {
        resumeTask?.cancel()
        isFollowing = true
        withAnimation(.easeInOut(duration: 0.45)) { scroll(proxy, to: index.map { .line($0) } ?? .start) }
    }

    /// Avant la première ligne, tout en haut ; sinon, la ligne en cours au centre.
    private func scroll(_ proxy: ScrollViewProxy, to target: LyricsModel.FollowTarget) {
        switch target {
        case .start: proxy.scrollTo(Self.topID, anchor: .top)
        case .line(let index): proxy.scrollTo(index, anchor: .center)
        }
    }
}

/// Une ligne : en évidence si c'est la ligne en cours, atténuée sinon. Une ligne vide (passage
/// sans paroles) s'affiche comme une note de musique.
private struct LyricsLineRow: View {
    let text: String
    let isCurrent: Bool
    let isPast: Bool

    var body: some View {
        Text(text.isEmpty ? "♪" : text)
            .font(.title2.weight(.bold))
            .foregroundStyle(isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .opacity(isCurrent ? 1 : (isPast ? 0.45 : 0.6))
            .scaleEffect(isCurrent ? 1 : 0.94, anchor: .leading)
            .animation(.easeOut(duration: 0.3), value: isCurrent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// D'où viennent les paroles, en petit sous la dernière ligne.
private struct LyricsSourceLine: View {
    let lyrics: Lyrics
    let note: String?

    var body: some View {
        Text([note, "Source : \(lyrics.source)"].compactMap { $0 }.joined(separator: " · "))
            .font(.caption)
            .foregroundStyle(.tertiary)
            .padding(.top, 12)
    }
}
