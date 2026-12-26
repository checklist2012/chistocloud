# Contributing to Chistocloud

## Build environment

- macOS with [meow](https://github.com/sqmrak/meow), its compiler toolchain and packaging tools.
- Xcode 15.4 linker (or equivalent known to support armv7 and `-ld_classic`).
- iPhoneOS 6.1 SDK for armv7 and iPhoneOS 16.5 SDK for arm64.
- Static OpenSSL built for each target, with `include/`, `lib/libssl.a`, and `lib/libcrypto.a` under each prefix. Do not copy host libraries into an iOS build.
- Python 3 for solid-color launch image generation; meow handles the monochrome control glyphs.

Copy `local/build.env.example` to `local/build.env`, set the paths and run `./build.sh`. The latter retains the original working local layout as a fallback and uses pipefail so a failed compile cannot masquerade as success. No SoundCloud credentials, APK, Apple emoji pack or proprietary graphics are needed.

The package version is read from `packaging/DEBIAN/control`. The IPA and DEB are named `Overtone-v<version>` internally. Keep the executable, bundle ID (`ru.checklist2012.chistocloud`) and storage keys compatible unless a migration is provided.

## Source layout

- `app/`: Objective-C / manual reference counting, native screens, settings, player, metadata API and downloads.
- `core/`: C99 transport, audio parsers, queue, playback and regression-testable helpers.
- `tests/`: host C tests, local small audio format fixtures. No live service requests are required by the test target.
- `art/glyphs/`: functional monochrome control shapes; no external app artwork needed.
- `resources/`: fallback fonts, CA certificates, third-party notices.
- `packaging/`: DEB metadata and lifecycle scripts.

The older upstream application had signed-in user and social APIs. Chistocloud currently operates as a guest. Legacy call sites still exist in places where complete removal risks breaking common screens. They are not advertised as supported features. The dead login and token refresh code has been removed.

## Network and media

See [docs/architecture.md](docs/architecture.md). Preserve certificate and hostname verification, bounded transfers, access checks before offline saving, and deployment compatibility. Do not add credentials, captured API responses, copyrighted media, device dumps, or SDK binaries to the public repository.

## Tests

`make test` requires a C99 compiler, OpenSSL development headers, zlib, pthreads and libm. On macOS, supply include/library flags for your installed host OpenSSL when necessary, for example:

```sh
make -C tests CFLAGS="-std=c99 -g -O1 -Wall -Wextra -Werror -I../core -I$(brew --prefix openssl@3)/include" LDLIBS="-L$(brew --prefix openssl@3)/lib -lssl -lcrypto -lz -lpthread -lm" test
```

Before marking a release stable, test both compiled architectures and run the device checklist in [docs/architecture.md](docs/architecture.md).
