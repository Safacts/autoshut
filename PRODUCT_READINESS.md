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
