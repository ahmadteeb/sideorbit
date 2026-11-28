# Vendored: SideStore/minimuxer

- Source: https://github.com/SideStore/minimuxer
- Commit: 12be70dc2627307a16bfd2dc7a009080d5bec909 (develop, 2026-09-20)
- License: AGPL-3.0 (see LICENSE)
- Copied unchanged, except that its own `Package.resolved` is removed (Orbit's `ios/Package.resolved` pins everything).

Why it is copied: SwiftPM refuses a remote revision dependency on a package that uses local path packages (`Common`, `DeviceGateway`). See docs/DECISIONS.md D42 and D43.

Updating: replace the files with a newer commit's, review the diff (network calls, logging, pairing handling), and update this file and DECISIONS.md.
