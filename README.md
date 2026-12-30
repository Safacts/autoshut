# AutoShut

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

## Control computers from Android

1. Connect the phone and computers to the same private IPv4 network. Open
   AutoShut on each computer, select **Remote**, and turn on **Allow LAN control**.
2. Select **Copy pairing link** on the computer. Transfer the link privately
   to your phone, then open **AutoShut Remote → Pair computer → Paste → Pair**.
   Repeat for each computer you want the phone to control.
3. The phone shows each saved computer under **This phone** and reconnects
   to it when it appears on the network. Select a computer's action to start
   or stop monitoring. For a direct shutdown, stop its monitoring first and
   confirm **Shut down**. The desktop then shows a ten-second warning and
   cancels the request if the session detects local activity.

Discovery uses UDP port 44719 and encrypted commands use TCP port 44720. Some
guest Wi-Fi networks isolate devices, and a firewall can block either port.
The link includes fallback addresses for networks that block discovery.
Remote control is off each time the desktop app launches. Re-enabling it
reuses existing pairings. Turn remote control off and select **Revoke previous
pairing links** to remove access for all phones.

A pairing link contains a 256-bit key. Share it only with a controller you
trust. Discovery exposes a random device identifier. Device status and commands
are authenticated and encrypted, and the desktop accepts each request challenge
once and binds it to the requesting LAN address. Each LAN peer may hold at
most 16 outstanding challenges, which expire after 12 seconds. The desktop
uses your normal account permissions for power requests. Pairing credentials
are stored in the app's local preferences; any copied pairing link must be
treated as a password. Revocation currently resets all controllers together.
Do not forward the LAN ports to the Internet.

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

To validate shutdown on any supported desktop, use a test machine or VM.
First confirm your saved limit survives restart, then check that mouse or
keyboard activity clears the countdown. Re-arm in a session where shutdown
is acceptable and allow the countdown to finish.

Made by Aadi.

## Product readiness

See [PRODUCT_READINESS.md](PRODUCT_READINESS.md) for the current supported
features, security boundaries, review checklist, and remaining launch gates.
