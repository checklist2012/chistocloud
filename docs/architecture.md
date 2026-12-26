# Architecture and release checks

## Metadata / playback

`OTSettings` stores the selected HTTPS instance. `OTAPIClient` maps supported public metadata requests to it and parses text fields into models. The public stream is handed to the existing playback implementation; `OTAudioEngine` handles local AVPlayer playback, background media and queue advancement. The low-level OpenSSL transport performs certificate and hostname verification. The AVPlayer pipeline remains unchanged; Offline transfers hold a renewed UIKit background task, use a dedicated serial queue, and keep running with the screen off; GET requests and offline transfers share bounded retries for transient transport and gateway failures. Metadata requests ignore stale instance generations, and offline transfers cancel when the configured instance changes.

## Offline Library

1. `OTDownloads` serializes track and playlist download jobs and library deletions. A fresh metadata lookup is required for items not already stored.
2. `OTAPIClient` resolves the advertised official download link without a redundant metadata request, or falls back to the instance's public progressive audio interface. No client-side download permission checks remain.
3. `OTDownloadTransfer` writes to a staging directory on disk, limits response size, follows only allowlisted HTTPS download redirects and validates format, audio-only media and duration.
4. `OTDownloadStore` commits validated files and metadata; Library uses the existing persistent paths and playlist manifests. Playlist jobs process tracks one at a time and retain completed items on a partial failure.

The server-side resolver and public audio interface enforce access; the client validates only transfer safety (HTTPS allowlist, size, audio-only format and completeness). An instance may not supply all metadata or links, so offline availability can differ among instances. Do not request real music in automated tests.

The latest offline result is available from Settings, including safe diagnostic codes.

## Device checklist

- Build armv7 and arm64 with the documented SDKs.
- Install over 1.1.1-stable or RC10; verify existing Library survives and package version updates.
- Search tracks, profiles and playlists, including a playlist with more than four tracks.
- Play several tracks, pause, seek and advance on the lock screen; repeat with the screen off.
- Save a track from both its player and long-press action. Verify success notice, Library entry, and airplane-mode playback.
- Save a playlist with mixed available and unavailable entries; check partial success count and retained tracks.
- Confirm server-denied and preview/incomplete files do not enter Library; exercise TLS failure and server redirect.
- Change the instance in Settings, restart, and repeat search/playback.
- Inspect the UI for status-bar overlap, broken controls and non-monochrome accents.

## Publication

Publish source, original control resources and notices. No captured API samples, downloaded music, proprietary SoundCloud graphics, externally sourced emoji bitmaps, credentials, SDKs or generated packages are required in Git. Review the existing user-provided app icon's publication rights before publishing if its ownership is uncertain.
