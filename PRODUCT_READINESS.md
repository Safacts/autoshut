# AutoShut by Vitharn — Product readiness review

Scope: `Safacts/autoshut`, baseline commit `3029a33449ce6d0382821a1b80b4f97e467aef2c` (12 Dec 2026), Flutter 3.38.9, app 1.2.0+4. The source main branch is preserved. This review does not release installers or perform a real shutdown.

## Existing functionality

| Scenario | Implementation | Evidence and limitation |
| --- | --- | --- |
| Desktop inactivity | Windows GetLastInputInfo; macOS CGEventSource; Linux Mutter/X11/Wayland idle support | Native CI builds passed for the baseline; real power-off on each physical OS still requires a voluntary test |
| Remote monitoring & shutdown | Android phone privately paired to a desktop on a private IPv4 LAN, UDP discovery then AES-GCM authenticated TCP commands | Loopback protocol tests; physical Android-to-computer and firewall tests still needed |
| Cancellation | Local input, Stop monitoring, interrupted sampling and final native idle recheck | Flutter mocked method-channel tests. No actual power commands executed |
| Browser | Flutter simulated preview; no native sockets in browser stub | A browser cannot discover arbitrary private LAN peers via this native UDP protocol. No browser-to-PC control is claimed |
| Scheduled rules | Inactivity threshold; no absolute-time calendar/recurring shutdown policy yet | An independently designed schedule mode is a requirement to prioritize, not an existing feature |

## Review changes

- Restore/present the desktop countdown when its window was minimized, require an active visible warning during countdown, and recheck visibility natively immediately before requesting OS shutdown. If the OS will not show the warning, cancel. Local UI dialogs must not cover a pending warning.
- Reject ambiguous invitation fields and noncanonical private IPv4 addresses. Bind challenges to their requesting LAN address and cap outstanding challenges per address. Preserve authenticated encryption and one-use challenge replay prevention.
- Regression tests for hidden-warning cancellation, invalid links and challenge capacity are included. Tests invoke a mock channel or a harmless loopback handler, never an actual power command.

## Safety boundaries and outstanding launch gates

1. A launch requires physical Windows, macOS and Linux VM or spare-machine checks of the foreground warning, cancellation, shutdown permission, closing the window, resume after sleep, and actual power-off only in a deliberately approved test environment. Compositors may refuse foreground activation; that must fail safely, not silently power off.
2. Validate Android physical pairing, different network/hotspot arrangements, guest isolation and firewall errors, discovery after IP changes, wrong keys, and credential revocation.
3. Device-specific key enrollment/revocation and OS-backed secure credential storage are still desirable; the existing shared key can be revoked collectively. Never expose the ports publicly or reuse pairing links outside trusted local networks.
4. A real browser control route needs an explicit desktop opt-in, local same-origin transport, robust session authentication, replay resistance and browser secure-context/LAN permission compatibility. Keep the public product page demonstration clearly labeled until this is implemented and tested. Do not proxy power commands through a public cloud backend.
5. Clock-based, recurring schedules and optional exceptions (e.g. on battery, running workload) are separate features. Any future mode preserves the visible warning and final cancellation.
6. Windows release installer signing, macOS Developer ID notarization, stable Android package name and independent release signing, and verified public download checksums are required for polished distribution. No store listings or release links are assumed.
7. Review native UI and accessibility on real small desktop windows, display scaling, dark mode and mobile devices before production. An independent website design preview should not make unverified live-control or distribution claims.

## Safe verification process

Run `flutter pub get --enforce-lockfile`, `flutter analyze` and `flutter test`. The GitHub Actions native matrix builds Windows, Linux, macOS and Android. Browser simulation is harmless, never calls system power APIs, and can be served statically.

For physical validation, use a spare computer or VM with no unsaved work. Confirm the warning is visible, cancellation works and real shutdown is authorized before letting any warning expire. Never test actual power-off on a daily-use workstation without explicit permission.

## Phase 2: local scheduling and individually revocable controllers

This is a separate **review candidate**, not a public release.

- Desktop schedule: use **Set time**, choose one calendar day or a daily local time, then explicitly **Arm schedule**. Saving/restoring the rule never arms it. At the selected time, a visible ten-second warning begins; local input, stopping monitoring, loss of warning visibility, interrupted sampling, a clock or timezone change, and failed final native idle recheck cancel it. A past one-time rule cannot execute. Nonexistent/ambiguous local times are refused. A daily rule selects the next eligible occurrence on each deliberate arm; it does not wake, launch or arm the app after reboot, and does not catch up skipped occurrences. No forced shutdown or OS task scheduler is added.
- LAN control: enabling the listener grants no controller access. The owner explicitly approves a named controller on the desktop and shares its private invitation separately. Each has a unique random ID and AES-GCM key; revocation removes that controller's outstanding challenges and rejects its old key while leaving other credentials valid. Revoking any controller or disabling the listener conservatively cancels remote-origin monitoring/countdown. Local schedules can only be armed locally; remote Start means inactivity monitoring. Stop retains its explicit meaning.
- Credentials are session-only and transferable bearer secrets, not hardware/device identity. Desktop and Android retire legacy plaintext pairing preferences; no new invite is persisted. Re-pair when either app restarts/remote is disabled. Copy/share only with trusted people/devices, and clear the clipboard after pairing. OS-backed persistent credentials and secure device identity remain a future gate. No shared cloud account, public relay, internet exposure or automatic trust is added; never forward LAN ports. Transport retains authenticated AES-GCM messages and one-use challenges, and browser-origin requests are rejected. Discovery uses a bounded version-2 datagram containing all approved opaque IDs, while retaining version-1 discovery compatibility for legacy clients/hosts. No credentials are broadcast.
- **Browser control is not enabled.** A product web page or untrusted HTTP LAN page cannot securely deliver controller JS to a phone. A future real controller must have locally trusted HTTPS/certificate validation, an explicitly approved session, authenticated and replay-resistant commands, origin/Host/CSRF protections, private-network permission compatibility, and physical browser tests. Do not expose a public cloud power endpoint or ask users to ignore certificate warnings. The existing browser/website demonstration remains simulation only.
- New tests cover exact and recurring rule selection, malformed/overdue rules, explicit arming and persistence, warning/cancellation/clock changes, separately approved credential UI, independent keys, revocation of an outstanding encrypted request, preserved second controller and rejection of browser-origin requests. All power calls in tests are mocked; loopback commands have harmless handlers.

Physical multi-OS, Android hotspot/firewall, real clock/suspend behavior, and native permissions still require voluntary checks on a spare device or VM. Browser live control, persistent secure credentials, signing, notarization and public distribution remain launch gates.

## Phase 3: localhost-only browser configuration

An explicitly enabled **Local browser** option opens an ephemeral HTTP listener on IPv4 loopback (127.0.0.1) only, on a random port. It is disabled by default and never auto-starts. Open its displayed address in a browser on the same desktop, enter the locally displayed two-minute single-use pairing code, then close the desktop pairing dialog. The authenticated browser can view status, save an idle limit, save/clear a one-time or daily local schedule, and stop existing monitoring. Configuration changes do not start monitoring. Arming and shutdown approval remain desktop-only. There is deliberately no browser start/arm/shutdown route.

Security boundaries: strict loopback and exact Host/origin validation, same-origin JSON POST only with a bounded payload, no CORS, no remote interface, no cookie or storage token, no URL credential, no external scripts/fonts, strict content policy/frame denial and disabled caching. The desktop issues high-entropy single-use pairing codes, caps attempts, and revokes the old session whenever a new code is issued. Browser tokens are held only in JavaScript memory for a 15-minute idle/one-hour maximum session; disabling the feature or closing AutoShut revokes access. Reload/close loses the browser's token; a new desktop-issued code is required to reconnect. Loopback HTTP is used only for a local trustworthy-origin configuration page; no secret is transmitted across a LAN. This does not protect a compromised desktop or privileged browser extension.

**Trusted remote browser/phone architecture (not implemented):** keep a separate opt-in listener and never forward ports or proxy power commands through a public backend. Either provision the desktop with a mutually trusted HTTPS certificate and verify its identity on the paired browser, or use an authenticated direct WebRTC DataChannel from a trusted HTTPS static page with out-of-band QR pairing and comparison of ephemeral fingerprints. The desktop owner explicitly approves each named controller, credentials are session-bound and independently revocable, challenge/nonce replay protection and strict allowed origins are mandatory, and local visibility plus physical input cancellation and the final OS permission/idle recheck remain the only route to a power action. Do not instruct people to bypass certificate warnings or rely on plaintext LAN HTTP. Validate iOS/Android browser private-network permissions, selected-network binding, hotspot/client isolation, TLS trust, pairing/revocation/replay/malicious origins, and the full warning on spare devices before any remote browser launch. The public website remains a product demonstration, not an internet power-control service.

The prior Phase 2 exact native run passed Windows/Linux/Android; macOS was cancelled twice before any steps by the runner. No further retries of that superseded run. A new full matrix can verify this distinct source revision; physical OS permission and local browser checks still remain required before commercial release. Tests use synthetic state, mocked native method channels and loopback only. No real shutdown or public deployment.


## Phase 4 preflight: trusted LAN HTTPS configuration transport (review only)

The current desktop application's **Local browser** remains loopback-only and is not changed by this review. The isolated candidate server adds an **unwired** trusted HTTPS preflight function. It refuses wildcards, public IPs, unassigned interfaces, loopback and an empty or non-private client allowlist. The listener binds to a single explicitly selected private IPv4 interface and uses a pre-provisioned TLS certificate. Clients must validate the chain and IP identity normally; there is no insecure certificate override. Exact Host and origin, same-origin POST, short-lived pairing and existing memory-only revocable authorization remain mandatory. No implementation path accepts browser start/arm/shutdown.

The QA fixture uses synthetic configuration-only state, isolated ephemeral CA/leaf certificates and the runner's private address. No actual desktop control, native power API, public listener or production release. Fixture certificates, keys and pairing tokens are temporary and never shipped or uploaded. Passing the CI preflight is not proof of Android/iOS trust or cross-device access.

**Still required before enabling this in the actual app:** choose a consumer-friendly trusted identity provisioning strategy (a recognized certificate tied to an owned DNS name and local resolution, locally managed CA via an explicitly approved device policy, or independently authenticated WebRTC pairing). A random self-signed certificate is not a consumer-ready solution. Test real phone/browser/device trust without certificate exceptions, specific interface and client IP changes, Android/iOS private-network permission behavior, revocation, origin denial and warning/cancellation on spare hardware. The existing native remote protocol remains independently paired. Keep the browser configuration-only capability separate from a future power-authorized route requiring explicit desktop approval and visible cancellation; do not expose or tunnel the LAN endpoint to the internet.

### Release evidence for the Phase 3 review

Exact source `cd873883d252a5c64c074173984e70b130400616`, [native CI run 52822814723](https://github.com/Safacts/autoshut/actions/runs/52822814723) completed all four platforms: Windows, Linux, macOS and Android. Windows installer and Linux launch smoke steps passed. Artifacts remain review-only and are not signed public distribution releases. GitHub-reported archive SHA-256 digests (these are archive hashes, not the contained binaries' hashes):

| Artifact ID | Archive | SHA-256 |
| --- | --- | --- |
| 18271610763 | AutoShutInstaller-windows-x64 | ef51906c48720a4a18f69bcc5b9fd81dc06b79e381209b3a748ed92768817292 |
| 18270509422 | AutoShut-linux-x64 | 482249b5d22f86e4d95d5aeb1d5d802642276008892b309e2a4c4cf24111e889 |
| 18270333204 | AutoShut-macos | 206bbafbcbb8ee7629fd68eb59eacbb347d974278f0854fe81115f38d1aedcc8 |
| 18270482953 | AutoShut-Android-controller-preview | e19e50e46067a8d59269427c4f412d696979794153aee8dffca387bfe1433aaf |

Release gate: stabilize unique app identifier; dedicate signing credentials and approved secret storage to AutoShut (never reuse Relay credentials); sign Windows installer and binaries, sign/notarize macOS with authorized Developer ID, sign Android with an independent protected key; publish individual file SHA-256 values and verify clean install/update and warning cancellation on a spare device. Do not promise signed downloads before those steps pass. No paid certificate, license or account purchase is authorized by this review.


## January 1, 2027: independent downloaded artifact integrity check

All four Phase 3 GitHub Actions artifacts (run 52822814723) were downloaded using the authenticated repository connector. Every outer ZIP matched its documented SHA-256 and passed ZIP integrity testing. The Linux tar archive was inspected in memory and contained x86-64 ELF application and libraries with no absolute or parent-traversal member paths. The nested macOS archive passed integrity checks with no such paths. These checks did not install or execute any binary.

| Contained artifact (review only) | Bytes | SHA-256 |
| --- | ---: | --- |
| AutoShutInstaller.exe | 10,854,986 | d6169a56ff649dc040d82b1d9dfbdfe2589a82fbfed28d6e8f5893774b14b98d |
| AutoShut-linux-x64.tar.gz | 15,579,234 | c0ceb05cc1e691dfe6f2958f10a661d8b0f6901441ebf31ebce31f6d565f5e6c |
| AutoShut-macos.zip | 17,343,786 | eea9e0a03362767ed0c4d4f58c4a8da21c8bef4f8e25a91d6a8ba5a392b7221a |
| app-release.apk | 48,899,301 | c4dd79a9b51153670c66bf1c4f4cc032a86e64bb090478ec73dfbacbe5f9fedb |

**Concrete production blockers:** the Windows installer PE certificate table is empty; the APK v2 signing block contains an Android Debug identity (certificate SHA-256 d8334db4b79bd2a5d0a1b5aa3e4f2047b58c33792b195e75ae8adddf6bc627f5). Native Android libraries exist for arm64-v8a, armeabi-v7a and x86_64; these are packaged architectures, not a physical-device compatibility guarantee. The macOS bundle ID is currently com.example.autoshut, version 1.2.0; it includes local code-signature resources, which are not proof of Developer ID trust or notarization. The inspection did not cryptographically validate APK signatures or notarization. Do not describe these artifacts as permanent production downloads.

### Physical acceptance run card

Use expendable VMs or spare devices only, with no unsaved work; keep the power-off executor blocked or test in a non-destructive harness until separate authorization for a specific physical shutdown exists. Record device/OS, package hash, actual observations and PASS/FAIL for each case.

- Fresh launch is not armed, saved settings persist and schedule does not auto-arm after restart.
- Arm monitoring with a short idle limit; the foreground warning is observable, and actual input, Stop, switching away and closing the application cancel it. On compositor refusal the app cancels rather than proceeds.
- A scheduled warning cancels for suspension/resume or clock/timezone changes. Re-arming is deliberate. Do not use production clocks for testing.
- Pair two independently approved controllers on a trusted private network. Revoke the first, verify its command is rejected and any associated remote countdown is cancelled; confirm the other remains independently authorized. Repeat with changed IP and firewall blocking on a dedicated test network.
- Verify local browser configuration is loopback-only, credentials expire and revocation works. A browser never arms or requests power-off. Do not expose public ports or override certificate validation.
- Rebuild with unique final package identifiers and independently protected permanent signing identities; verify clean install, upgrade and artifact hash on each platform. Verify actual OS trust and notarization where applicable before public downloads.

No code, live service, signing key, or production setting was changed by this evidence update.
