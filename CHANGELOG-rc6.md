# Chistocloud 1.1.1-rc6

- Recognize explicitly open copying licenses independently of the original-download flag. Keep original explicitly advertised download links preferred.
- For public full-access tracks with explicit author download permission or a recognized copying license and no advertised original URL, reuse the selected instance's existing public audio interface. No fallback for unauthorized, preview, subscription, private, quota-exhausted or access-denied tracks.
- Check actual local audio duration against fresh metadata before committing to Library. Reject incomplete/preview audio; retain actual duration and license/source metadata.
- Native RC5 menus, playback and next-track logic unchanged.
- Host tests cover licensing, access restrictions, duration and audio signatures. No live audio downloaded in tests. iOS build and device validation require the Mac toolchain.
