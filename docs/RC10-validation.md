# RC10 verification

The selected source workspace is Linux; Apple SDKs, meow and an iPhone are not available here.

## Findings

- Offline transport used a different User-Agent and fewer retryable failure categories than the player. It also hid transport and HTTP status from the user.
- The permission parser could not distinguish an absent downloadable field from an explicit negative value. Both remain unavailable without other explicit copying permission, but now have separate diagnostic codes.
- Official SoundCloud downloads may require account sign-in. A server access denial must not be bypassed; Chistocloud remains a guest client.
- Upstream Soundcloak documentation describes server-side proxying and a download feature. The upstream GitLab tree and GitHub mirror were unavailable to inspect during this work; no claim is made that their transfer implementation was reproduced or that all instances advertise identical download URLs.

## Diagnostic codes

Settings > Last download result > Copy. Single local result, not a growing log.

| Code | Meaning |
| --- | --- |
| M1 | invalid, private or secret track |
| M2 | restricted access |
| M3 | exhausted download quota |
| M4 | permission metadata missing |
| M5 | no explicit copying permission |
| M6 | no supported advertised download link |
| M7 | incomplete metadata resolution or instance change |
| transport N; HTTP N | transport status and HTTP status (0 means no response available) |
| format F1/F2/F3 | file signature, playable audio-only validation, or duration validation |
| disk/open errno N | local disk operation failure |

## Verification

- Host C suite: 22 test executables (dead OAuth test/implementation removed), including exact permission decisions and retry classifications.
- The local HTTP socketpair fixtures exercise file streaming with fixed length, chunked framing, close-delimited bodies, size limits, premature EOF, failed disk sink and rejection of an unapproved redirect before contacting its destination.
- Strict C syntax/warning check, Objective-C delimiter checks, TOML and Info.plist parsing, shell syntax.
- No live copyrighted music downloads; no iOS compile or device tests. An exact working result on iOS 9 cannot be guaranteed until real-device verification.

Remaining guest-compatible account-aware screens and audio parsers are retained rather than deleting shared code without iOS tests.
