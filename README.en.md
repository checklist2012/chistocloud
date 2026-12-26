[Русский](README.md) | **English**

<p align="center">
  <img src="art/icon.png" width="220" alt="chistocloud">
</p>

<h1 align="center">chistocloud</h1>

<p align="center">
  <strong>Just music, no extra visual noise.</strong><br>
  A native iOS 5+ client for soundcloak — a soundcloud front-end at <a href="https://maid.zone">maid.zone</a>.
</p>

<p align="center"><a href="README.md">Русский</a> · <strong>English</strong></p>

Based on **Overtone** by [sqmrak](https://github.com/sqmrak).

<!-- chisto-gallery:start -->
## Screenshots

<table align="center">
  <tr>
    <td align="center" width="50%">
      <a href="art/screenshots/IMG_0045.PNG"><img src="art/screenshots/IMG_0045.PNG" width="260" alt="Search"></a><br>
      <strong>Search</strong>
    </td>
    <td align="center" width="50%">
      <a href="art/screenshots/IMG_0046.PNG"><img src="art/screenshots/IMG_0046.PNG" width="260" alt="Track actions"></a><br>
      <strong>Track actions</strong>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="art/screenshots/IMG_0047.PNG"><img src="art/screenshots/IMG_0047.PNG" width="260" alt="Downloads"></a><br>
      <strong>Downloads</strong>
    </td>
    <td align="center" width="50%">
      <a href="art/screenshots/IMG_0048.PNG"><img src="art/screenshots/IMG_0048.PNG" width="260" alt="Settings"></a><br>
      <strong>Settings</strong>
    </td>
  </tr>
</table>
<!-- chisto-gallery:end -->

## Install

Add this repository in **Cydia** → **Sources** → **Edit** → **Add**:

```text
https://checklist2012.github.io/cydia/
```
[Releases](https://github.com/checklist2012/chistocloud/releases) has .ipa 

## About

**chistocloud** is a soundcloak client for legacy iPhone and iPad, written in Objective-C and C. It targets **iOS 5, 6** (armv7) and **iOS 7, 8, 9** (armv7 and arm64).

Playback, track and playlist search, queue, repeat and an offline library work in guest mode, without registration. The interface is available in Russian and English: switch the language in the app settings.

Based on Overtone by [@sqmrakdev](https://github.com/sqmrak).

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
