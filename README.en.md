<p align="center">
  <img src="art/icon.png" width="220" alt="chistocloud">
</p>

<h1 align="center">chistocloud</h1>

<p align="center">
  <strong>A native music client for Soundcloak — a SoundCloud front-end at <a href="https://maid.zone">maid.zone</a>.</strong><br>
  Runs on iPhone and iPad with iOS 5 and later, in guest mode without an account.
</p>

<p align="center"><a href="README.md">Русский</a> · <strong>English</strong></p>

## About

**chistocloud** is an Objective-C and C app for legacy Apple devices. Playback, track and playlist search, queue, repeat and an offline library work without registration.

The interface is available in Russian and English: switch the language in the app settings.

Based on Overtone by [@sqmrakdev](https://github.com/sqmrak).

## Build

Universal **armv7 + arm64** build via [meow](https://github.com/sqmrak/meow) produces `chistocloud-v*.ipa` and `chistocloud-v*.deb`:

```sh
OVERTONE_AUTO_INSTALL=0 ./build.sh          # build packages
OVERTONE_SSH_PASS=alpine ./build.sh          # build and install .deb over SSH
```

Ready packages: [Releases](https://github.com/checklist2012/chistocloud/releases/latest). Host C tests: `make -C tests test`.

## Credits

- Icon: artwork by **zer0h**, used under **fair use** for **non-commercial** use.
- Code license: GPL-3.0-only.
- Built with meow by sqmrak, https://github.com/sqmrak/meow
