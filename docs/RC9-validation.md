# RC9 verification

Performed in a Linux source workspace without Apple SDKs or the meow toolchain.

- All 23 host C tests passed (`make -C tests -j4 test`).
- All C sources passed strict syntax checking with the warning flags of the meow core target.
- Objective-C structural delimiter check passed; this is not Objective-C compilation.
- The build scripts passed shell syntax checking; meow.toml and Info.plist were parsed. All original monochrome control SVGs parsed. The blank launch PNGs were generated and decoded successfully.
- No live music was requested; no physical-device testing or iOS build was performed.

The release remains a release candidate. The real-device offline flow (including metadata differences across instances, redirected downloads and playlist jobs), glyph rendering via meow, and the two iOS slices must be verified before stable release. The no-download restrictions remain intentional. Remaining legacy signed-in/social code and fallback audio parsers were retained to avoid removing common dependencies without device tests.
