// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Shared
import SwiftUI

/// Le mini-lecteur, en bas de l'écran : pochette, titre, artiste et lecture/pause. Le toucher
/// ouvre le lecteur plein écran.
struct MiniPlayerView: View {
    @Environment(PlayerController.self) private var player
    @Binding var showsNowPlaying: Bool

    var body: some View {
        if let item = player.current {
            VStack(spacing: 0) {
                // Une fine barre de progression tout en haut du mini-lecteur.
                ProgressView(value: min(player.position, max(player.duration, 1)), total: max(player.duration, 1))
                    .progressViewStyle(.linear)
                    .tint(.primary)
                    .scaleEffect(y: 0.6)

                HStack(spacing: 12) {
                    Artwork(url: item.thumbnailUrl, cornerRadius: 6)
                        .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(subtitle(for: item))
                            .font(.caption)
                            .foregroundStyle(isFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    PlayPauseButton(size: 22)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .background(.bar)
            // Toute la zone ouvre le lecteur plein écran (le bouton lecture/pause garde son action).
            .contentShape(Rectangle())
            .onTapGesture { showsNowPlaying = true }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Ouvre le lecteur")
        }
    }

    private var isFailed: Bool {
        if case .failed = player.status { return true }
        return false
    }

    private func subtitle(for item: SearchResultItem) -> String {
        if case .failed = player.status { return "Lecture impossible : toucher pour les détails" }
        return item.artistsText
    }
}

/// Le lecteur plein écran : grande pochette, barre de progression déplaçable et durées.
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss
    /// La position sous le doigt pendant qu'on fait glisser la barre.
    @State private var scrubPosition: Double = 0
    /// L'écran de la file d'attente, ouvert par le bouton en haut à droite.
    @State private var showsQueue = false
    /// Vrai : les paroles à la place de la pochette (bouton « Paroles » en haut).
    @State private var showsLyrics = false

    var body: some View {
        VStack(spacing: 24) {
            // Poignée et bouton pour fermer.
            HStack {
                Button("Fermer", systemImage: "chevron.down") { dismiss() }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(showsLyrics ? "Pochette" : "Paroles", systemImage: showsLyrics ? "quote.bubble.fill" : "quote.bubble") {
                    withAnimation(.easeInOut(duration: 0.25)) { showsLyrics.toggle() }
                }
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .foregroundStyle(showsLyrics ? .primary : .secondary)
                Button("File d'attente", systemImage: "list.bullet") { showsQueue = true }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if let item = player.current {
                if showsLyrics {
                    // Les paroles prennent toute la place libre.
                    LyricsView()
                        .frame(maxHeight: .infinity)
                        .transition(.opacity)
                } else {
                    // Un carré aussi large que possible, où la pochette est posée par-dessus.
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { Artwork(url: item.thumbnailUrl(size: 720), cornerRadius: 12) }
                        .shadow(color: .black.opacity(0.2), radius: 16, y: 8)
                        .scaleEffect(player.status == .playing ? 1 : 0.92)
                        .animation(.spring(duration: 0.4), value: player.status == .playing)
                        .transition(.opacity)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.title2.weight(.bold)).lineLimit(2)
                    Text(item.artistsText).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                progress

                HStack(spacing: 36) {
                    TrackSkipButton(direction: .previous, size: 30)
                    PlayPauseButton(size: 56)
                    TrackSkipButton(direction: .next, size: 30)
                }

                statusLine
            }
            // Sous la pochette, l'espace qui reste ; les paroles, elles, le prennent.
            if !showsLyrics { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 28)
        .padding(.top, 16)
        .sheet(isPresented: $showsQueue) { QueueView() }
        #if DEBUG
        .task {
            // `-openQueue YES` : ouvre la file ; `-openLyrics YES` : les paroles (vérifications et
            // captures, voir SearchView).
            if UserDefaults.standard.bool(forKey: "openQueue") { showsQueue = true }
            if UserDefaults.standard.bool(forKey: "openLyrics") { showsLyrics = true }
        }
        #endif
    }

    /// La barre de progression et les durées écoulée / restante.
    private var progress: some View {
        // Pendant le glissement, la barre suit le doigt (`scrubPosition`) ; sinon, le lecteur.
        let shown = player.isScrubbing ? scrubPosition : player.position
        let total = max(player.duration, 1)
        return VStack(spacing: 4) {
            Slider(
                value: Binding(get: { shown }, set: { scrubPosition = $0 }),
                in: 0...total
            ) { editing in
                if editing {
                    scrubPosition = player.position
                    player.isScrubbing = true
                } else {
                    // Le doigt est levé : on se déplace pour de bon.
                    player.seek(to: scrubPosition)
                    player.isScrubbing = false
                }
            }
            .disabled(player.duration <= 0)

            HStack {
                Text(formatTime(shown))
                Spacer()
                Text("-" + formatTime(max(0, player.duration - shown)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch player.status {
        case .loading:
            Text("Chargement…").font(.footnote).foregroundStyle(.secondary)
        case .ended:
            Text("Fin de la chanson").font(.footnote).foregroundStyle(.secondary)
        case .failed(let message):
            Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
        default:
            // Le client YouTube qui a fourni le flux, discret, utile pour le diagnostic.
            Text(player.clientName.map { "Flux : \($0)" } ?? " ")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    /// 83.4 → « 1:23 ».
    private func formatTime(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Le bouton lecture/pause, partagé par les deux lecteurs. Pendant le chargement, une roue.
struct PlayPauseButton: View {
    @Environment(PlayerController.self) private var player
    let size: CGFloat

    var body: some View {
        Button {
            player.togglePlayPause()
        } label: {
            ZStack {
                if player.status == .loading {
                    ProgressView().controlSize(size > 30 ? .large : .regular)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: size))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: size * 1.6, height: size * 1.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var symbol: String {
        switch player.status {
        case .playing: "pause.fill"
        case .ended: "arrow.counterclockwise"
        case .failed: "arrow.clockwise"
        default: "play.fill"
        }
    }

    private var label: String {
        switch player.status {
        case .playing, .loading: "Pause"
        case .ended: "Rejouer"
        case .failed: "Réessayer"
        default: "Lecture"
        }
    }
}

/// « Précédent » ou « Suivant », partagé par le lecteur plein écran. « Suivant » est grisé en
/// fin de file ; « Précédent » revient au début du titre après 3 s (voir `PlayerController.previous`).
struct TrackSkipButton: View {
    enum Direction { case previous, next }

    @Environment(PlayerController.self) private var player
    let direction: Direction
    let size: CGFloat

    var body: some View {
        Button {
            switch direction {
            case .previous: player.previous()
            case .next: player.next()
            }
        } label: {
            Image(systemName: direction == .next ? "forward.fill" : "backward.fill")
                .font(.system(size: size))
                .frame(width: size * 1.6, height: size * 1.6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(direction == .next ? !player.queue.hasNext : player.current == nil)
        .accessibilityLabel(direction == .next ? "Suivant" : "Précédent")
    }
}

/// Une pochette chargée depuis le réseau, avec une note de musique en attendant.
struct Artwork: View {
    let url: String
    let cornerRadius: CGFloat

    var body: some View {
        AsyncImage(url: URL(string: url)) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.secondary.opacity(0.15)
                .overlay { Image(systemName: "music.note").foregroundStyle(.secondary) }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}
