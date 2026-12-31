# Security Policy

Veritra is an alpha. It has not had an independent security review, and nothing has been released.

## Supported Versions

Only the `main` branch is supported until the first release.

## Reporting Vulnerabilities

Please use [GitHub private vulnerability reporting](https://github.com/ServesYouRice/Veritra/security/advisories/new). Do not file public issues for vulnerabilities involving authentication, cryptography, message persistence, push payloads, or server-side data exposure.

Maintainers aim to acknowledge reports within 3 business days, provide an initial assessment within 7 days, and coordinate disclosure after a fix is available. Reporters may keep their identity private through GitHub's advisory workflow.

## Current Security Caveats

- **The encryption is unreviewed.** Messages are end-to-end encrypted with MLS (OpenMLS, one post-quantum suite), and the server stores ciphertext only. Demo builds use it and say "unreviewed encryption". Release builds keep messaging switched off until an independent review and tests on signed devices pass ([`STATE.md`](STATE.md#release-gates)).
- **Release candidates.** The pinned OpenMLS and voprf versions are release candidates and are replaced by stable ones before any release.
- **Built, but not proven on real devices:** push (FCM, APNs, Web Push), calls, camera and screen sharing, and encrypted backups. Calls, camera and screen sharing exist in demo builds only.
- **What the server still sees:** accounts, devices, memberships, conversations, times, sizes and network addresses. The full list is in [`docs/security-review.md`](docs/security-review.md).
- **Off by default, and to stay off until the review:** sealed sender (`PRIVATE_MESSENGER_SEALED_SENDER`) and channel history for new members (`PRIVATE_MESSENGER_C7_HISTORY`).
- **HTTPS is required** outside your own machine: the apps refuse plain HTTP, except demo builds talking to the same machine.
