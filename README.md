# Chistocloud

**Let music be music.**

Text-first soundcloak client for legacy iOS devices (iOS5,6 / iOS 7,8,9)

A lightweight, text-first native Soundcloak client for legacy iPhones and iPads. Built in Objective-C and C, with UIKit and AVFoundation. No web view, cover art, avatars, waveform or decorative media.

No visual noise.

*Музыка — и ничего больше.*

## Features

- Text-only search, public track and playlist browsing.
- Configurable HTTPS Soundcloak instance (default: `https://sc2.maid.zone`).
- Playback queue, seeking, shuffle, repeat one/all, background audio and lock-screen media controls.
- Native player controls, monochrome interface and native action menus on iOS 9.
- On-device Library for downloads of individual tracks and playlists. Downloaded files are checked for playable audio and completeness before publication to Library.
- English and Russian; adjustable interface scale.
- Guest mode; no SoundCloud credentials required by the build.
- Copyable last-download diagnostics in Settings.

Client-side download permission checks are removed: the server-side resolver and public audio interface enforce access, while the client validates HTTPS destinations, response size, audio-only format and completeness. Availability depends on the selected instance.

## Compatibility

| Architecture | Deployment target | Build SDK |
| --- | --- | --- |
| armv7 | iOS 5.0 | iPhoneOS 6.1 |
| arm64 | iOS 9.0 | iPhoneOS 16.5 |

The build produces universal `chistocloud-v*.ipa` and `chistocloud-v*.deb` packages for jailbroken devices (armv7 iOS 5.0 + arm64 iOS 9.0). The preceding playback implementation was tested by the project user on an iPhone 6s running iOS 9.3.3. The 1.1.7 source is prepared for release, but still requires device validation; the deployment targets are not a claim that every OS/device combination has been tested.

## Build from source

On macOS, with [meow](https://github.com/sqmrak/meow), the required SDKs, a legacy-compatible linker, Python 3 and static OpenSSL for both architectures:

```sh
cp local/build.env.example local/build.env
# Edit local/build.env to point to your toolchain, SDKs and OpenSSL.
OVERTONE_AUTO_INSTALL=0 ./build.sh          # build only
OVERTONE_SSH_PASS=alpine ./build.sh          # build + auto-install .deb via iproxy
```

If you use the original local directory layout, `./build.sh` supplies the previous working defaults. It accepts overridden environment paths as well. See [CONTRIBUTORS.md](CONTRIBUTORS.md) before building.

After `meow build`, `./build.sh` automatically installs the produced `.deb` over SSH (`dpkg -i`) on the jailbroken device. Defaults: `OVERTONE_DEVICE=root@127.0.0.1`, `OVERTONE_SSH_PORT=2222` (порт `iproxy`), `OVERTONE_AUTO_INSTALL=1`. Pass the password via the environment (it is never stored in files or process arguments):

```sh
OVERTONE_DEVICE=root@<device-ip> OVERTONE_SSH_PASS=alpine ./build.sh
# OVERTONE_AUTO_INSTALL=0 ./build.sh   # build only, without installing
```


Host tests:

```sh
make test
```

Artifacts `chistocloud-v<version>.ipa` / `.deb` and their SHA256 checksums land in `build/ios/`. Auto-install uses `OVERTONE_DEVICE` (default `root@127.0.0.1`), `OVERTONE_SSH_PORT` (auto-detected `iproxy` port, default 2222) and `OVERTONE_SSH_PASS` passed via the environment.

## License and credits

Chistocloud is derived from **Overtone**, by sqmrak and contributors. The source remains under [GPL-3.0-only](LICENSE). See [third-party licenses](resources/licenses/) and [historical upstream notices](docs/upstream-notices/). The original package identifier is preserved for upgrades. Chistocloud is an independent client, not affiliated with or endorsed by SoundCloud or Soundcloak.

Built with meow by sqmrak, https://github.com/sqmrak/meow
