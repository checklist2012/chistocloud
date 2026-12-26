# Chistocloud 1.1.1-rc7

- Localized successful-track message: "\"Track name\" - available offline in library!" (Russian translation included).
- Hydrate playlist ID-only entries in serial 30-ID batches, preserve original order and repeated occurrences, use serial public metadata lookups for missing entries, omit blank rows and expose loaded/total counts.
- Native download button and progress on playlist details. Sequential per-track download reuses existing permitted-download logic, skips files already on disk, stops on transport/storage failures and reports saved/total. No subscription/access or copying restrictions are bypassed.
- Library > Downloaded playlists uses atomic on-device manifests which refer to the existing shared track files; works without fetching playlist metadata online. Removing a manifest leaves individually downloaded tracks intact. Partially saved playlists are available after a completed/interrupted network operation; if the app is killed mid-transfer, completed audio files remain in Downloads and can be reused on retry.
- Native UIKit playlist cells, labels, buttons, library navigation and alerts (UIAlertController iOS 8+, native older fallback). Removed dead playlist likes controls, obsolete feed and loading classes, unused QR source; kept licensing notices.
- Playback engine and low-level HTTP transport unchanged.
- Host tests passed: playlist batched counts, download permission/signature/duration, queue, playback, read-ahead, HTTP utility (136 checks). Objective-C lexical/source checks and build configuration pass; actual iOS SDK compilation and device tests are not available here. Playlist entry limit remains 500, matching the existing parser capacity.
