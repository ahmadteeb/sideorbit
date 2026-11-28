# Decision log (ADR-lite)

Format: **ID · Decision** · *Why* · Alternatives rejected. Add new entries at the bottom and never rewrite old ones. To reverse a decision, add a new one that supersedes it.

| ID | Decision | Why | Rejected |
|---|---|---|---|
| D01 | **On-device signing & install (SideStore-style)** | Enables true background refresh with no computer after setup | Central server + OTA (manual tap per refresh); desktop companion (needs a computer always on) |
| D02 | **Open sign-up multi-user service** | Product goal | Single-user / family-only |
| D03 | **Free Apple IDs are the primary target** | Most users don't pay $99/yr. Auto-refresh matters most here | Paid-only |
| D04 | **Self-host anisette-v3-server in Docker behind our gateway** | Per-client provisioning makes multi-user safe. The gateway adds auth and quotas | Public anisette servers (reliability, privacy); per-user anisette containers (unneeded with v3) |
| D05 | **No Mac: build iOS and macOS in GitHub Actions** | Owner has no Mac | Local Xcode |
| D06 | **Apple credentials stay on the device only (Keychain)** | Security and legal liability of storing strangers' Apple IDs | Encrypted server-side storage |
| D07 | **Backend in Go** | Single static binary, small image, good WebSocket reverse proxy | Node, Python, Rust |
| D08 | **v1 scope: background refresh, app sources, dashboard, alerts** | Owner choice | — |
| D09 | **Reuse SideStore libraries → repo is AGPL-3.0 and public** | Proven protocol code; months saved | From scratch; full SideStore fork |
| D10 | **Login: GitHub + Google OAuth + email magic link** | Works in free-signed apps via `ASWebAuthenticationSession`, no $99 needed | Sign in with Apple (needs a paid account + entitlement), passkeys (need Associated Domains) |
| D11 | **Alerts: local notifications + web push (PWA)** | APNs is impossible in a free-signed app. Web push needs no Apple account | APNs; email (maybe later) |
| D12 | **One-time setup via our own desktop app forked from iloader (MIT)** | Best UX; legal to fork | Pointing users to iloader; on-device pairing first (newer, less proven; reconsider for v2) |
| D13 | **LiveContainer bundle, VPN status + 1-tap, Shortcuts automation, auto re-pair** | Saves app slots; makes refresh reliable; makes failures recoverable | — |
| D14 | **Desktop app on macOS, Windows, Linux with no manual driver installs** | Owner requirement | — |
| D15 | **Windows: auto-install Apple's driver (Apple Devices) silently via winget** | Most compatible; Apple's driver can't be redistributed | Own WinUSB driver (breaks iTunes / Apple Devices) |
| D16 | **Linux: bundled usbmuxd + one-time polkit prompt for udev rules** | No separate install for the user | Asking users to install usbmuxd |
| D17 | **Desktop = iloader fork (Tauri 2 + Rust)** | Already cross-platform and working | Fresh Tauri app; Go + Wails |
| D18 | **Packages: dmg (universal), Windows installer, AppImage, .deb, .rpm, Flatpak, Arch (AUR)** | Owner choice | — |
| D19 | **Dashboard in SvelteKit (adapter-static) embedded in the Go binary** | One container; fast; small | Next.js |
| D20 | **Design: UI-UX-Pro-Max data → Dark OLED + Swiss minimal, green = fresh, system theme** | Matches "Developer Tool" reasoning; calm status-first UX | — |
| D21 | **Product name "Orbit" (placeholder), bundle prefix `dev.orbitstore`** | Easy to rename (see README "Renaming") | — |
| D22 | **iOS minimum: 16.0** (iOS 17 APIs behind `#available`) | Developer Mode exists from 16. Covers most devices that LocalDevVPN supports | 15 |
| D23 | **`main` requires a pull request and all CI checks, with 0 required approvals** (raise to 1 when a second maintainer joins) | One maintainer, and GitHub doesn't allow approving your own PR | 1 required review with an admin bypass |
| D24 | **P07: abuse controls are a device cap per account (`MAX_DEVICES_PER_USER`, default 5) plus rate limits; no captcha** | No third party in the sign-up path; a captcha can be added if abuse appears | Turnstile on the email link (web widget plus webviews in native apps); email/domain allowlist |
| D25 | **One account per email. A new sign-in method joins it only if it proves control of the mailbox now: a magic link, or Google for gmail.com / the account's Workspace domain. Otherwise sign-in fails with `account_exists`** | "Verified" at GitHub (or Google for a foreign domain) can be years old; a reassigned address must not hand over an account. Only ASCII addresses are accepted, to stop look-alikes | Link on any verified email (account takeover); separate accounts per provider; manual linking UI (later) |
| D26 | **Magic links open a confirmation page; the button's POST consumes the token** | Mail scanners follow links and would burn a one-time GET. Cross-site POSTs are refused | Consume on GET |
| D27 | **Account deletion removes all the user's records and leaves an empty user row marked `deleted_at`** | Meets both "delete all data" and "soft-delete users" | Hard delete; keeping the email |
| D28 | **Anisette provisioning is also capped per IP (10/h) and overall (100/h)** | Per-user quotas reset when an account is deleted and recreated; the shared anisette identity is the asset to protect | Per-user quotas only; blocking re-registration (needs keeping data after deletion) |
| D29 | **Dashboard sign-in buttons are text-only; the sign-in page uses no GitHub or Google logo** | The official brand assets aren't in the repo and unofficial copies aren't allowed (MASTER §6). Add the official assets before a public launch | Icons from a third-party set |
| D30 | **A push subscription records the web session that created it and is deleted when that session ends** | A signed-out or revoked browser must not keep receiving an account's device alerts. Stores one more id per subscription | Client-side unsubscribe only (misses remote revocation) |
| D31 | **P02: LocalDevVPN is driven by `localdevvpn://enable?scheme=orbit` (and `disable`), or its Shortcuts action** (`ControlLocalDevVPNIntent`, runs without opening the app) | Read from its source on 2026-11-27; `scheme` makes it switch back to Orbit. Needs a device check | Asking the user to toggle it by hand |
| D32 | **iOS and desktop sign-ins end on a "Continue as …" page before any code is issued** | Another app can start its own flow and claim `orbit://`; this makes a silent sign-in impossible. A custom scheme can't be made exclusive, and Associated Domains needs a paid account (hard rule 4), so a user who presses the button for an app they didn't open is still exposed | Redirecting straight away |
| D33 | **Each device keeps its newest 1000 history events** | Invented timestamps could otherwise fill the disk; real use stays far below this in 90 days | A per-day cap |
| D34 | **Releases publish only from a tag on a commit in `main`, through the `release` environment; running the workflow by hand is a dry run** | A tag alone shouldn't publish unreviewed code | Publishing on any tag |
| D35 | **Orbit Setup reaches anisette through a proxy on `127.0.0.1` that adds the Orbit token; the path carries a random secret** | The sign-in library (`isideload`) takes a URL but can't send headers. No fork needed, and anisette traffic holds no Apple credentials | Forking `isideload`; a public anisette server (D04) |
| D36 | **Orbit Setup drops upstream's updater, developer tools, public anisette list and SideStore/LiveContainer downloads, and uses its own name, icon and keyring entries** | The updater would install iloader over it; devtools don't belong in an app that handles Apple passwords; `LICENSE-BRANDING` reserves the name and artwork | Shipping upstream's defaults |
| D37 | **Orbit Setup logs dependencies at INFO and above only. Without a system keyring, upstream's file storage stays but in an owner-only folder** | Debug output held the Apple ID email and anisette data, and logs get pasted into bug reports. Memory-only storage would mint a new Apple certificate every launch, which can revoke the one installed apps depend on | DEBUG everywhere; in-memory fallback |
| D38 | **P08 (owner): the first email-link sign-in to an account whose address was never proven asks "was that you?"** Yes keeps everything; No removes the older sign-in methods, sessions and data | Protects the mailbox's current owner without breaking people who signed up with GitHub first. Supersedes part of D25 | Always removing; leaving it open |
| D39 | **P09 (owner): web push endpoints must be Apple's, Google's, Mozilla's or Microsoft's push service** | Users supply the endpoint; there is no reason for the server to POST anywhere else | Any public HTTPS host |
| D40 | **P01 (owner): depend on SideSign and minimuxer pinned to exact commits, with a committed `Package.resolved`; read the password-handling code and report before it sees a real Apple ID** | See "P01 research" | Forking into the owner's account; not adding them |
| D41 | **Local network testing: `deploy/local.sh` with Caddy's local authority, a mail catcher and `SMTP_ALLOW_PLAINTEXT`, which the server accepts only when `PUBLIC_URL` is a local address** | The owner tests on this machine; ports 80/443 are taken and there is no domain or mail server | Logging sign-in links; disabling TLS |
| D42 | **SideSign is pinned in `ios/project.yml` and every transitive dependency in the committed `ios/Package.resolved`; CI builds only from that file. minimuxer can't be added by revision (its manifest uses local path packages), so 3c vendors it at `12be70d` (D43). Orbit must never enable SideSign's logging** | Reviewed 2026-11-28: GSACryptoKit (`eae2590`) is SRP and crypto math with no network, logging or storage. In SideSign (`752d1ef`) the password is hashed and run through PBKDF2 before it goes to `gsa.apple.com`, and no log line prints it. `debugLog` always prints, including raw auth responses on error paths, and the gated `verboseLog` prints the session token and Apple ID. SideSign has no license file; its dependencies show AGPL-3.0 or no declared license | Tracking branches; forking |
| D43 | **minimuxer is copied into `ios/Packages/Minimuxer` at `12be70d` (AGPL-3.0, unchanged; see its `VENDORED.md`). Its dependencies RemotePairingKit (`e3f70d1`) and ZIPFoundation are pinned in `ios/Package.resolved` with the rest** | Reviewed 2026-11-28: minimuxer and RemotePairingKit make no network calls except minimuxer fetching public developer-disk-image files from GitHub, and neither writes files; logging is `print` only, so keep it off. The `idevice` and `libimobiledevice` xcframeworks and OpenSSL are prebuilt binary downloads pinned by URL and checksum; they cannot be audited from source here | A remote dependency (SwiftPM refuses it); forking |
| D44 | **P11: the pairing file lives in the Keychain, readable after the first unlock, this device only, never synced** | A background refresh runs with the screen locked; the Keychain class covers that and keeps it out of backups. Import checks key presence and types and reads at most 256 KB | A file in the app sandbox |
| D45 | **Orbit uses minimuxer's `idevice` backend only, started with the pairing file in memory and no logging. The vendored usbmuxd proxy and TCP acceptor are bound to loopback (changes marked "Orbit change" in `ios/Packages/Minimuxer`)** | Security review 2026-11-28: upstream's proxy listened on all interfaces and returned the pairing record to any caller (the `idevice` backend never starts it). Another app on the same iPhone can still reach loopback ports, so keep the proxy off. The Rust EM proxy and `idevice` binaries are unaudited | Leaving upstream's bind; the `libimobiledevice` backend |
| D46 | **Installs: the IPA downloads straight from its source over HTTPS (500 MB cap, 10-minute limit), is checked before extraction (no `..`, absolute or backslash paths, symlinks, duplicate names, one `.app` with an `Info.plist`, 2 GB declared size), must carry the bundle ID its source lists and never Orbit's, may have at most 5 extensions, and every bundle ID gets the team ID appended. Certificate operations run one at a time** | Security review 2026-11-28: the IPA is untrusted and SideSign's unzip joins entry names onto a folder; an IPA could otherwise claim Orbit's ID and replace Orbit. Sizes come from the archive's own headers, so a lying archive can still expand past the cap on disk; the signed file is capped at 600 MB because it is sent to the device in memory | Streaming the upload; trusting the archive |

## Pending decisions (to be resolved during the named phase)

| ID | Question | Phase |
|---|---|---|
| P03 | winget IDs for Apple Devices / AMDS; fallback when winget is missing (older Windows 10). **Proposed:** `winget install --id 9NP83LWLPZ9K --source msstore` (ID must be confirmed on a Windows machine), falling back to opening Apple's iTunes download page | 4 |
| P04 | Flatpak USB strategy. **Proposed:** require the host's usbmuxd (most distributions ship it) and show how to install it; a sandbox shouldn't install system services. Alternative: bundle a daemon with `--device=all` | 4 |
| P05 | LiveContainer license and integration (built-in store mode) | 5 |
| P06 | Code signing: Apple notarization / Windows Authenticode certificates (cost vs warnings) | 6 |
| P10 | Protecting the shared email and provisioning caps: captcha or proof of work when they run low (D24 ruled a captcha out), or reserve a share for established accounts | 6 |
| P12 | Keep secret query tokens in saved source URLs? Encrypt backups? | 6 |

## P01 research (2026-11-27, SideStore `develop` at 4f3d18d)

- SideStore uses **minimuxer** (AGPL-3.0), which wraps both an `idevice` and a `libimobiledevice` gateway. It is not a choice between the two.
- **em_proxy is still used**: SideStore starts it before minimuxer, and minimuxer ships it as a prebuilt binary (checksum-pinned).
- **AltSign was replaced by SideSign** (GPL-3.0 per its README; no `LICENSE` file). It does Apple sign-in, the developer portal and app signing. GPL-3.0 and AGPL-3.0 may be combined.
- SideSign depends on `CodeSignKit`, `GSACryptoKit`, `AnisetteKit` (all AGPL-3.0), and minimuxer on `RemotePairingKit`. **All four are in one person's repositories, created in August 2026, with 0–7 stars, and tracked by branch rather than version.** `GSACryptoKit` handles the Apple ID password.
- SideSign's remote anisette provider can't send our bearer token, but it implements a public protocol, so Orbit can supply its own.
- Pairing files SideStore looks for: `ALTPairingFile.mobiledevicepairing`, `PairingFile_Lockdown.plist`, `PairingFile_RemoteRP.plist`.

**Proposed:** depend on SideSign and minimuxer, pinned to exact commits with a committed `Package.resolved` so no branch can move silently, and review `GSACryptoKit` before it sees a real Apple ID.
**Alternatives:** fork those repositories into this account and pin the forks; or use the older AltSign (no license file, which rules it out unless clarified).
