<p align="center">
  <img src="art/chistocloud-icon.png" width="220" alt="chistocloud">
</p>

<h1 align="center">chistocloud</h1>

<p align="center">
  <strong>A text-based music client for Soundcloak — a SoundCloud front-end at maid.zone.</strong><br>
  No cover art, avatars, waveforms or visual noise. Just music, search, queue and an offline library.
</p>

<p align="center"><a href="README.md">Русский</a> · <strong>English</strong></p>

## About

**chistocloud** is a native client for legacy iPhones and iPads (iOS 5+) written in Objective-C and C.
Music comes from **Soundcloak**, an open SoundCloud front-end available at **maid.zone**. Guest mode needs no account or password.

The interface is available in **Russian and English**; switch languages in settings without restarting.

The project is based on **Overtone** by **[@sqmrakdev](https://github.com/sqmrak)**. Its text-first, music-only direction is inspired by **[@sqmrakdev](https://github.com/sqmrak)** and **maid.zone**.

## Features

- Search tracks, artists and playlists; browse public playlists and the feed.
- Queue, shuffle, repeat (off / one / all), background playback and lock-screen controls.
- Offline library: tracks and playlists keep downloading with the screen off.
- Two languages: Russian and English, switchable in settings.
- Universal **armv7 + arm64** build via [meow](https://github.com/sqmrak/meow): `chistocloud-v*.ipa` and `chistocloud-v*.deb` for jailbroken devices.

## Build and install

On macOS with `meow`, the iOS SDKs and static OpenSSL for both architectures:

```sh
OVERTONE_AUTO_INSTALL=0 ./build.sh          # build IPA and DEB only
OVERTONE_SSH_PASS=alpine ./build.sh          # build and install .deb over SSH via iproxy
```

Ready packages: [Releases](https://github.com/checklist2012/chistocloud/releases/latest).
Host C tests: `make -C tests test`.

## Credits and license

- App icon: artwork by **zer0h**, used under **fair use** for **non-commercial** use.
- Code: GPL-3.0-only, based on Overtone (**[@sqmrakdev](https://github.com/sqmrak)**).
- Inspiration: [@sqmrakdev](https://github.com/sqmrak) and [maid.zone](https://maid.zone).
- Built with meow by sqmrak, https://github.com/sqmrak/meow
