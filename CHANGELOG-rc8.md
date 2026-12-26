# Chistocloud 1.1.1-rc8

- Replace misleading artist-specific failure text with distinct restricted-access / offline-unavailable messages. Preserve checks for copying permission, full access, previews, private tracks, and quota.
- Split downloads into orchestration (OTDownloads), on-device storage (OTDownloadStore), and the validated single-file transfer (OTDownloadTransfer). Keep existing on-device track and playlist manifest paths and format.
- Recover from invalid existing destination directories only after receiving and validating a replacement. Preserve complete downloads, distinguish transport and storage errors, prevent deletion during active transfer.
- Remove unused waveform request/parser/model field and related test, unused custom action button and text-entry notice wrapper. Retain active mini-player layout helper.
- Audio engine, player, low-level HTTP and playlist hydration logic unchanged.
- Host download/playlist tests and lexical checks passed. iOS SDK compilation and device tests not performed.
