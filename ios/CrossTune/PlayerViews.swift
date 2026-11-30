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
        if case .failed = player.status {
            return player.failureNotice.map { "Lecture impossible. \($0)" } ?? "Lecture impossible : toucher pour les détails"
        }
        return item.artistsText
    }
}

/// Le lecteur plein écran : grande pochette, barre de progression déplaçable et durées.
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss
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

    /// La barre de progression et les durées écoulée / restante. Pendant le glissement, les deux
    /// suivent le doigt (`displayedPosition`), pas la lecture.
    private var progress: some View {
        let shown = player.displayedPosition
        return VStack(spacing: 4) {
            ScrubBar(
                value: shown,
                total: player.duration,
                onBegin: { player.beginScrub() },
                onChange: { player.moveScrub(to: $0) },
                onEnd: { player.endScrub() },
                onStep: { player.seek(to: player.position + $0) }
            )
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
            VStack(spacing: 2) {
                Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                if let notice = player.failureNotice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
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

/// La barre de progression déplaçable, dessinée par nous plutôt que le `Slider` de SwiftUI.
///
/// Pourquoi pas `Slider` : sur l'iPhone, on pouvait le « lancer » (le curseur continuait de
/// glisser après avoir levé le doigt), et la fin du glissement (`onEditingChanged(false)`) n'est
/// pas garantie si la barre se désactive ou si la feuille se ferme sous le doigt : la position
/// restait alors figée. Ici, un simple `DragGesture` : le curseur est toujours sous le doigt, rien
/// ne bouge après, et un seul déplacement part quand le doigt se lève (`onEnd`).
struct ScrubBar: View {
    let value: Double
    let total: Double
    var onBegin: () -> Void
    var onChange: (Double) -> Void
    var onEnd: () -> Void
    /// VoiceOver : balayer vers le haut ou le bas avance ou recule de 10 s.
    var onStep: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    /// Vrai entre le premier mouvement du doigt et sa levée.
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let fraction = total > 0 ? min(max(value / total, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.25))
                    .frame(height: isDragging ? 8 : 5)
                Capsule().fill(.primary)
                    .frame(width: width * fraction, height: isDragging ? 8 : 5)
                Circle().fill(.primary)
                    .frame(width: isDragging ? 18 : 12, height: isDragging ? 18 : 12)
                    .offset(x: width * fraction - (isDragging ? 9 : 6))
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.15), value: isDragging)
            // Toute la hauteur (32 pt) réagit au doigt, pas seulement la fine barre.
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled, total > 0 else { return }
                        if !isDragging {
                            isDragging = true
                            onBegin()
                        }
                        onChange(min(max(drag.location.x / width, 0), 1) * total)
                    }
                    .onEnded { _ in
                        guard isDragging else { return }
                        isDragging = false
                        onEnd()
                    }
            )
        }
        .frame(height: 32)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(Int(value) / 60) min \(Int(value) % 60) s sur \(Int(total) / 60) min \(Int(total) % 60) s")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(10)
            case .decrement: onStep(-10)
            @unknown default: break
            }
        }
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
