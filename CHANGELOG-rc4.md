# Chistocloud 1.1.1-rc4

- Native Download button in the now-playing navigation bar; saved and busy states.
- Long-press track menu in normal track lists and the queue.
- Existing Library > Downloads storage and offline playback reused.
- Guest downloads require public, explicitly downloadable metadata and a provider-supplied direct HTTPS download URL on the official CDN. No stream-to-download fallback. Existing authenticated download resolver remains available if authorization is present; current guest-only client cannot use it.
- Bounded retry for connect/TLS/read timeouts, staging reset between attempts, audio format validation and atomic commit.
- Existing RC3 background playback and prefetch retained, unchanged.
- Host audio-format test and config checks passed. iOS build, device tests and instance support for direct download links not verified.
