# AutoShut by Vitharn — review candidate

**Not a production release.** This review preserves the existing native desktop
and Android controller workflow; browser control beyond same-machine settings
is not enabled. No download should be promoted as a signed production release.

AutoShut monitors keyboard and mouse inactivity and requests a normal system
shutdown after a configurable idle period. Monitoring starts off at every
launch. Keep the app open while monitoring, or close it to stop.

## Use AutoShut

1. Select **Edit** beside **Idle limit** and choose between 1 second and 59 minutes,
   59 seconds. The app saves your choice.
2. Select **Start monitoring**. On macOS, allow the requested Automation
   permission if prompted.
3. Move the mouse or press a key during the warning to cancel that countdown.
   Select **Stop monitoring** to turn monitoring off. Every shutdown has a
   warning of at least five seconds. The app attempts to restore its warning
   window if minimized. If the operating system does not permit the window to
   be visible and active, the shutdown is cancelled instead of occurring
   silently. If you hide the warning or switch away, AutoShut also cancels.

| Platform | Requirements |
| --- | --- |
| Windows | Windows 10 or 11 (x64) and an account permitted to shut down the device |
| macOS | A GUI login session and permission to send the shutdown event |
| Linux | GTK 3, systemd-logind power permission, and X11 or a Wayland compositor with the idle notification protocol or Mutter IdleMonitor |

The optional browser preview simulates shutdown. It tracks activity within the
preview page only.

## Schedule a shutdown

Select **Set time**, choose a one-time local calendar time or a daily time.
Saving the rule does not arm it. Select **Arm schedule** on the desktop when
you are ready. A ten-second warning appears at the eligible time; local input,
Stop, switching away from the warning, clock/timezone changes, interrupted
sampling or failure of the final native check cancels it. A daily rule needs
deliberate re-arming; AutoShut never launches itself or wakes a sleeping machine.

## Control computers from Android

1. Connect your phone and computers to the same trusted private IPv4 network.
   On each desktop open **Remote → Allow LAN control**.
2. Select **Approve new controller**, give your controller a name, then use
   its private pairing link. Transfer it privately to the intended phone.
3. In **AutoShut Remote → Pair computer**, paste the link and select **Pair**.
   The phone shows approved computers under **This phone**. Each desktop may
   be controlled independently. Stop monitoring before requesting a direct
   shutdown. The desktop shows a visible ten-second warning; local input or
   loss of warning visibility cancels the request. No forced shutdown is used.

The links are session-only, transferable bearer credentials, not proof of a
particular hardware identity. Each approved controller has its own random
ID and 256-bit key. Revoke its link on the desktop to remove that controller;
revoking any controller cancels remote-origin monitoring/countdown. Other
approved controllers remain valid. **Revoke previous pairing links**, disabling
LAN control, or closing AutoShut removes all controller access. Re-pair when
either app restarts; no new pairing credentials persist. Clear copied links
from the clipboard once paired.

Discovery uses UDP 44719 and authenticated, encrypted commands use TCP 44720.
Guest Wi-Fi isolation and firewalls can prevent discovery or commands. Only
opaque random IDs are broadcast; links contain fallback LAN addresses. Each
peer may hold at most 16 outstanding challenges, which expire after 12 seconds.
Challenges are single-use and bound to the requesting address. **Never forward
these ports to the Internet.** The desktop must have normal OS shutdown permission.

## Configure from this computer's browser

On a desktop choose **Local browser → Allow local browser**. This starts an
ephemeral listener on 127.0.0.1 only; no LAN or public listener is created.
Copy/open the displayed address in a browser on the same computer, enter the
single-use two-minute code, then close the desktop pairing dialog. The browser
can view status, save idle and schedule settings, and stop monitoring. It
cannot start monitoring, arm a schedule, or request shutdown.
A session expires after 15 idle minutes or one hour maximum, when disabled or
when AutoShut closes; a new pairing code revokes the previous session. Browser
reload loses its in-memory token. No remote browser/phone route is provided.
The public website demonstration is simulation only.

## Build releases

Use Flutter 3.38.9. The **AutoShut releases** GitHub Actions workflow builds
the Windows installer, macOS app bundle, and Linux archive on their native
runners. It also builds a sideloadable Android controller APK.

Windows and macOS desktop builds require their native operating systems. This
Linux Flutter host cannot cross-build either target. Run the matching build
locally on Windows or macOS, or push the workflow to GitHub and use its
Windows and macOS runners.

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
```

- **Windows:** Install Visual Studio 2022 with Desktop development with C++
  and Inno Setup 6. Run `flutter build windows --release`, then compile
  `autoshut.iss` with Inno Setup. The installer is
  `Output/AutoShutInstaller.exe`.
- **macOS:** Install Xcode and CocoaPods, then run
  `flutter build macos --release`. The app is
  `build/macos/Build/Products/Release/AutoShut.app`. The workflow packages a
  locally signed build. Distribution outside the build machine requires
  Developer ID signing and notarization for a standard Gatekeeper experience.
- **Linux:** Install clang, CMake, Ninja, pkg-config, GTK 3 development files,
  XScreenSaver development files, Wayland client development files,
  wayland-scanner, and wayland-protocols with `ext-idle-notify-v1` support.
  Run `flutter build linux --release`, then distribute the entire
  `build/linux/x64/release/bundle` directory together.

- **Android controller:** Install JDK 17 and Android SDK platform 36, build
  tools 35.0.0, and NDK 28.2.13676358. Run `flutter build apk --release`.
  The controller APK is `build/app/outputs/flutter-apk/app-release.apk`.
  The repository uses a development signing key for this APK. A store release
  requires your own release signing configuration.

To build the interactive browser preview, run
`flutter build web --release --dart-define=AUTOSHUT_DEMO=true` and serve
`build/web`.

For physical validation, use a spare computer or an expendable VM with no
unsaved work. Confirm settings persist without arming, warnings are visibly
present, keyboard/mouse activity and Stop cancel, minimized/hidden windows
fail closed, and controller revocation works. Only allow a real power-off
when the operator has explicitly approved that specific spare-machine test.
See the readiness checklist for release gates.

Made by Aadi.

## Product readiness

See [PRODUCT_READINESS.md](PRODUCT_READINESS.md) for the current supported
features, security boundaries, review checklist, and remaining launch gates.

### Verified review and remaining release gates

- [Phase 3 native matrix](https://github.com/Safacts/autoshut/actions/runs/52822814723), exact source `cd873883d252a5c64c074173984e70b130400616`: Windows installer and launch smoke, Linux bundle and launch smoke, macOS app bundle validation, Android APK build and mocked Flutter tests succeeded. These artifacts are historical review previews, not release-signed public downloads.
- [Phase 4 trusted transport preflight](https://github.com/Safacts/autoshut/actions/runs/52934479218), exact source `d707b543016e62918f120412142b39b65ef9256e`: configuration-only transport tests and actual Chromium certificate/origin checks passed. The test's ephemeral TLS identity is not an end-user credential and the LAN HTTPS code remains unwired. The browser cannot start or arm monitoring or request power-off; no production change has been made.
- Remaining: native physical/VM warning visibility, cancellation, permission, and install/upgrade validation; real Android pairing and revocation on a trusted private network under changing IP/firewall conditions; a trusted browser identity provisioning strategy and physical browser validation if remote browser control is pursued; independent authorized signing credentials, stable package identifiers, notarization (macOS), and release binary checksums. Do not test real shutdown on a normal workstation with unsaved work.

A failed validation leaves monitoring/remote control disabled. Review evidence or web simulations do not substitute for those acceptance checks. This documentation branch makes no code, settings, installer, or deployment changes.
