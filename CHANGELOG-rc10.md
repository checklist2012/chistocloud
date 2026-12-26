# Chistocloud 1.1.1-rc10

- Distinguish missing download permission, explicit denial, access restriction, and exhausted quota. Do not equate playback with copying permission.
- Align offline transfer User-Agent and retry policy with the player. Verify written byte count against the transport; distinguish disk, network, HTTP access, certificate, redirect, and media failures.
- Resolve relative authorized download links against the proper base or final resolver URL, retaining the HTTPS destination allowlist and certificate verification.
- Show a copyable, local last-download result in Settings. No additional telemetry, external logger, track URLs, titles, signed links or credentials are recorded.
- Preserve partial playlist downloads and existing Library storage. Reduce repeated reads of track manifests.
- Remove unused guest login/refresh machinery, the dead direct SMS composer/MessageUI dependency, and unreachable sign-out controls. Native share sheet and current playback path remain.
- Shorten the README philosophy. See docs/RC10-validation.md for tests and limits.
