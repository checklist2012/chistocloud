# 1.1.7-chistocloud

- **Artifacts renamed to `chistocloud`:** universal `chistocloud-v1.1.7.ipa` and
  `chistocloud-v1.1.7.deb` (armv7 iOS 5.0 + arm64 iOS 9.0), bundle executable
  `chistocloud`, `CHCL` signature, `ru.checklist2012.chistocloud` URL scheme.
  `postinst` removes the legacy `Overtone.app` on upgrade while preserving the
  existing Library download path.
- **Offline downloads survive screen lock:** a single `UIBackgroundTaskIdentifier`
  is held for the whole track/playlist job and renewed before every file
  transfer; downloads run on a dedicated serial queue. Background expiration
  stops the playlist cleanly with a retryable message instead of hanging.
- **Background prefetch and instant resume:** next-track prefetch holds a
  background task while buffering; returning to foreground restarts the UI tick
  timer immediately.
- **Skip autoplay fix:** playback intent is set after stopping the previous
  engine and late Idle/Paused callbacks are ignored while resolving the next
  stream, so the skipped-to track always starts playing.
- **Faster playlists and UI:** bounded 4-way parallel hydration of missing
  playlist tracks, HTTP worker limit 6 / queue 64 / idle 3 s, native UILabel
  drawing for Latin/Cyrillic/punctuation in all themes, larger CoreText cache.
- Host C suite: 22 executables, 143 checks, 0 failures; universal armv7+arm64
  build verified locally.

# 1.1.7

- Player repeat control: off, one, all.
- Dedicated segmented audio HTTP queue; cancel obsolete requests on seek, stop and source changes.
- Suspend UI tick timer in background and restore on activation.
- Invalidate prefetch on repeat mode changes.
- Remove unused artwork HTTP initializer and AppleDouble packaging debris.
- Align package version and release tagline.
- Host C tests passed; iOS build and device validation pending.

# Chistocloud — download permission checks removed

- Complete removal of client-side download permission checks: no `downloadable`, permission-known, policy, license, quota, private/secret or restricted-access gates before saving. The advertised official download resolver or the instance's public progressive audio interface supplies the file; server-side access and client-side HTTPS/duration/format validation remain.
- ADDED: Restored the public progressive stream fallback for downloads by allowing `/_/api/restream/` on the selected instance in the transfer allowlist.
- C core: removed permission/license/quota/flag helpers and their assertions; 143 checks in 22 test executables pass.

# Chistocloud 1.1.3-stable — source maintenance

- Missing download permission metadata can be checked by an explicitly advertised official access-enforcing download resolver. Explicit denial, restrictions, quota and preview checks remain. No streaming fallback is used by this branch.
- Restrict redirects from official download resolvers to the existing CDN allowlist.
- Restore the mini-player swipe helper to its correct gesture header, with eight additional gesture assertions. 1.1.2 compiled on both iOS architectures after this fix; 1.1.3 remains untested on-device.

# Chistocloud 1.1.2-stable — source release preparation

- Compare metadata and playlist behavior with actual Soundcloak core source (commit 663dbc5754a1).
- Parse positive decimal IDs without truncation or overflow; display full duration if ordinary duration is absent.
- Resolve up to 50 playlist entries per batch, preserving duplicates and ordering.
- Handle malformed optional copy flags without rejecting browsing metadata, and clarify M5.
- Ignore outdated metadata results and cancel pending offline transfers when the instance changes.
- Retry transient GET gateway failures within a single time budget, preserving certificate and access checks.
- Generate SHA256 for both packages, including on macOS with shasum.
- Keep the existing AVPlayer pipeline, persistent Library and package identifier.

No unrestricted offline copying was added. Source verification is documented in docs/stable-validation.md; Apple SDK build and real-device validation are still required.

# Chistocloud 1.1.1-stable — source release preparation

- Remove unreachable comment models, social comment read/write API, comment formatting, waveform geometry and corresponding obsolete tests.
- Ignore unused comment metadata rather than rejecting an otherwise valid track on malformed comment fields.
- Serialize Library deletion against writes; clear stale playlist diagnostics before a new job.
- Separate disabled copying permission (M5) from network and missing metadata errors. No download permission is inferred from playback availability.
- Preserve the verified local AVPlayer architecture, package identifier, stored Library paths, HTTPS validation and existing native controls.
- Keep the README philosophy short.

The package version is set to the intended stable version. This source is not a device-tested stable binary. See docs/stable-validation.md before publishing.
