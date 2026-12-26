# Chistocloud 1.1.1-rc5

- Download controls are available for public tracks even when a search/list response omits download metadata. Both the player and native hold menu use the same save workflow.
- On request, fetch current track metadata and require explicit download permission and an advertised HTTPS download URL or an advertised official download resolver. Support dedicated download URLs on the selected instance, including relative ones. No conversion of streaming URLs into downloads; an unavailable link reports an error.
- Replace the custom track menu with the system UIAlertController action sheet on iOS 8+, with UIActionSheet fallback on older iOS. Download/remove, play next, queue, artist, copy and share actions; monochrome tint for the native sheet.
- Remove old track-menu/social glyph generation and the corresponding unused bundled PNGs; remove the obsolete custom menu geometry and its stale QR test.
- Retain the RC4 on-device Library storage, audio validation and retry policy, and leave the working background playback/next-track engine unchanged.
- iOS compilation and on-device testing require the user's Mac SDKs/device. Support for downloads depends on the selected instance/provider offering authorized download metadata and a compatible audio file.
