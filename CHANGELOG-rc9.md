# Chistocloud 1.1.1-rc9

- Fix a false offline denial: null/missing download quota no longer counts as explicit exhaustion; preserve the independent downloadable flag.
- Resolve relative advertised download links and allow bounded HTTPS redirects only to approved download destinations. Keep permission, access, quota, preview and file validation checks.
- Snapshot the selected instance for offline transfers; preserve existing local Library manifests.
- Remove unused artwork/avatar and legacy transcoding models/parser; ignore unused remote visual metadata.
- Remove inactive quality and Wi-Fi-only settings, unused artwork/home helpers, external emoji bitmap import and rendering; preserve fallback fonts.
- Replace non-redistributable launch graphics with generated solid-color images and functional control glyphs; remove proprietary asset extraction tools and captured public API fixtures. Keep upstream license notices.
- Rewrite README and contributor docs, permit local build-path overrides, preserve package identity. No credentials required to build.
- Host tests and source checks are recorded in the release report. iOS build/device validation pending.
