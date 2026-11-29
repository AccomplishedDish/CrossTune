# CrossTune

An iOS port of [InterTune](https://github.com/ItzSkyeYT/InterTune), a free and open-source YouTube Music client.

> **Work in progress.** There is no iOS build to download yet. This repository is being set up.

## What this is

CrossTune aims to bring InterTune to iPhone. The plan is to share as much code as possible with the Android app through Kotlin Multiplatform (the YouTube Music, lyrics and Last.fm modules), with a native iOS app on top.

The Android app it was forked from has been removed: this repository keeps only the modules to port (`innertube`, `lrclib`, `kugou`, `lastfm`, `fingerprint` and the `innertubex` submodule). The iOS work will build on them step by step. See [CREDITS.md](CREDITS.md) for everything it is built on.

## Based on

CrossTune is a fork of **InterTune** by [ItzSkyeYT](https://github.com/ItzSkyeYT), which is built on [OuterTune](https://github.com/OuterTune/OuterTune), which came from [InnerTune](https://github.com/z-huang/InnerTune). Almost all of the work in this repository is theirs.

CrossTune is a separate project. It is not InterTune, and it is not affiliated with YouTube, Google or Apple.

## Distribution

CrossTune will not be on the App Store. When builds exist, they will be published as unsigned `.ipa` files in this repository's Releases, to install with a sideloading tool such as AltStore or SideStore.

## Issues and support

Please report problems with CrossTune in this repository's [Issues](../../issues), **not** to InterTune. InterTune's maintainers do not support this fork.

## License

[GPL-3.0-only](LICENSE), like InterTune. Every copyright notice from the upstream projects is kept, and the full source of every build shared is published here.