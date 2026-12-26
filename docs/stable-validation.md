# 1.1.3 maintenance verification

The user's 1.1.2 build log confirms both architectures, IPA/DEB and their SHA256 checks after restoring the gesture helper. The 1.1.3 change is limited to the official authorized download resolver and the restored gesture helper, with no arbitrary audio downloads. Focused host tests were run. Building and testing 1.1.3 on iOS remains necessary.

# 1.1.2-stable — source release verification

## Upstream comparison

Reviewed Soundcloak core source from the public Go Modules archive:
`git.maid.zone/stuff/soundcloak@v0.0.0-20261215122545-663dbc5754a1`.
The ZIP passed integrity testing and has SHA-256
`fe84b5ee33fa68d445cda4ee6f026dba4e64e925494ced712d30c535464a78ec`.
The instance deployment repository commit 527dfc0 was not available.
No upstream code or music was copied into the Chistocloud release.

- Soundcloak's Track model uses full_duration and numeric IDs; the native client now supports complete duration-only metadata and exact decimal IDs, including string representations from compatible JSON providers.
- Upstream playlist hydration requests up to 50 missing IDs at once. Chistocloud now uses the same batch size, preserves ordering and duplicates and retains the existing fallback for instances without working bulk metadata.
- Upstream retries connection timeouts. Chistocloud retains bounded retries rather than copying the server-side retry count. GET requests retry transient transport errors and HTTP 502/504, but not access denials, rate limiting, HTTP 503 or TLS certificate errors. All attempts within one transport call share a monotonic time budget.
- Instance changes invalidate pending metadata results and cancel offline transfers via a generation counter, including a change away and back within a single transfer.
- Client-side download permission checks were removed entirely. The client resolves the advertised download link directly or uses the instance's public progressive audio interface, leaving access enforcement to the server while retaining HTTPS destination validation, size limits and audio completeness checks.

## Host verification

- 21 C test executables passed, including 143 HTTP checks with zero failures.
- New pure tests cover decimal IDs, overflow, embedded NUL, duration fallback, 50-ID pagination, retry decisions and overall retry deadlines.
- Strict C warning/syntax checks completed. TOML and Info.plist parsed; package version sorts higher than the preceding stable version; package checksum script tested with a synthetic file.
- No live copyrighted audio transfers, Apple SDKs, meow build or physical iOS tests in this Linux workspace. Objective-C runtime behavior and packaging remain unverified on-device.

Package version 1.1.2-stable is the intended release version, not a claim that a physically tested binary exists. Follow the checklist in architecture.md before publishing.
