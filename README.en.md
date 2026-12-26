<p align="center">
  <img src="art/icon.png" width="220" alt="chistocloud">
</p>

<h1 align="center">chistocloud</h1>

<p align="center">
  <strong>Just music, no extra visual noise.</strong><br>
  A native music client for Soundcloak — a SoundCloud front-end at <a href="https://maid.zone">maid.zone</a>.
</p>

<p align="center"><a href="README.md">Русский</a> · <strong>English</strong></p>

## Install

Add this repository in **Cydia** → **Sources** → **Edit** → **Add**:

```text
https://checklist2012.github.io/cydia/
```

Or [open the source directly in Cydia](cydia://url/https://checklist2012.github.io/cydia/), then find **chistocloud** and tap **Install**. The package includes armv7 and arm64.

## About

**chistocloud** is a native player for legacy iPhone and iPad, written in Objective-C and C. It targets **iOS 5, 6** (armv7) and **iOS 7, 8, 9** (armv7 and arm64).

Music comes through Soundcloak. Playback, track and playlist search, queue, repeat and an offline library work in guest mode, without registration. The interface is available in Russian and English: switch the language in the app settings.

Based on Overtone by [@sqmrakdev](https://github.com/sqmrak).

## Screenshots

<p align="center">
  <img src="screenshots/01-search.png" width="220" alt="Search"><br>
  <sub>Search: tracks, people and playlists</sub>
</p>

<p align="center">
  <img src="screenshots/02-player.png" width="220" alt="Player"><br>
  <sub>Player: progress, seeking, controls and queue</sub>
</p>

<p align="center">
  <img src="screenshots/03-offline-saved.png" width="220" alt="Saved offline"><br>
  <sub>Track saved to the offline library</sub>
</p>

<p align="center">
  <img src="screenshots/04-downloads.png" width="220" alt="Downloads"><br>
  <sub>Downloads in the Library</sub>
</p>

<p align="center">
  <img src="screenshots/05-settings.png" width="220" alt="Settings"><br>
  <sub>Settings: language, Soundcloak instance, last download result</sub>
</p>

## Build from source

Universal **armv7 + arm64** build via [meow](https://github.com/sqmrak/meow):

```sh
OVERTONE_AUTO_INSTALL=0 ./build.sh          # build packages
OVERTONE_SSH_PASS=alpine ./build.sh          # build and install .deb over SSH
```

Host C tests: `make -C tests test`.

## Credits

- Icon: artwork by **zer0h**, used under **fair use** for **non-commercial** use.
- Code license: GPL-3.0-only.
- Built with meow by sqmrak, https://github.com/sqmrak/meow
