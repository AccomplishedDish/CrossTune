// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import MediaPlayer
import Shared
import Testing
import UIKit
@testable import CrossTune

// L'écran verrouillé (SystemMediaControls.swift). Le test est synchrone : rien d'autre ne touche à
// `MPNowPlayingInfoCenter` pendant qu'il tourne (tous les tests sont sur le fil principal).

private func song(_ id: String, title: String) -> SearchResultItem {
    SearchResultItem(
        videoId: id, title: title, artists: ["Artiste"], albumName: "",
        durationSeconds: 200, durationText: "3:20", thumbnailUrl: ""
    )
}

private func someArtwork() -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: CGSize(width: 1, height: 1)) { @Sendable _ in UIImage() }
}

@MainActor
struct SystemMediaControlsTests {
    /// Deux titres du même nom (une reprise, un remix) : la pochette du premier, arrivée après le
    /// passage au second, ne doit pas s'afficher sur le second.
    @Test func laPochetteEstReconnueParLaVideoPasParLeTitre() {
        let controls = SystemMediaControls(player: nil)
        let center = MPNowPlayingInfoCenter.default()
        controls.update(item: song("a", title: "Même titre"), duration: 200, position: 0, isPlaying: true)
        controls.update(item: song("b", title: "Même titre"), duration: 200, position: 0, isPlaying: true)

        let late = controls.artworkArrived(someArtwork(), for: "a")
        #expect(!late)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyArtwork] == nil)

        let right = controls.artworkArrived(someArtwork(), for: "b")
        #expect(right)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyArtwork] != nil)

        // La pochette gardée de « b » ne passe pas non plus sur « a » quand on y revient.
        controls.update(item: song("a", title: "Même titre"), duration: 200, position: 0, isPlaying: true)
        #expect(center.nowPlayingInfo?[MPMediaItemPropertyArtwork] == nil)
        controls.update(item: nil, duration: 0, position: 0, isPlaying: false)
    }
}
