import ApplicationServices
import Carbon
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private func idleMilliseconds() -> Int64? {
    let events: [CGEventType] = [
      .keyDown, .keyUp, .flagsChanged, .mouseMoved, .scrollWheel,
      .leftMouseDown, .leftMouseUp, .leftMouseDragged,
      .rightMouseDown, .rightMouseUp, .rightMouseDragged,
      .otherMouseDown, .otherMouseUp, .otherMouseDragged,
    ]
    let seconds = events.map {
      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
    }.min()
    guard let seconds = seconds, seconds.isFinite, seconds >= 0,
      seconds < Double(Int64.max / 1000) else {
      return nil
    }
    return Int64(seconds * 1000)
  }

  private var warningVisible: Bool {
    isVisible && !isMiniaturized && isKeyWindow && NSApp.isActive
  }

  private func handleIdleCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "presentShutdownWarning":
      if isMiniaturized { deminiaturize(nil) }
      NSApp.activate(ignoringOtherApps: true)
      makeKeyAndOrderFront(nil)
      result(nil)
    case "isShutdownWarningVisible":
      result(warningVisible)
    case "prepareMonitoring":
      DispatchQueue.global(qos: .userInitiated).async {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
        let permission = AEDeterminePermissionToAutomateTarget(
          target.aeDesc, AEEventClass(kCoreEventClass), AEEventID(kAEShutDown), true)
        DispatchQueue.main.async {
          if permission == noErr {
            result(nil)
          } else {
            result(FlutterError(
              code: "permission_denied",
              message: "macOS could not authorize shutdown. Check Privacy & Security → Automation.",
              details: permission))
          }
        }
      }
    case "idleMilliseconds":
      if let idle = idleMilliseconds() {
        result(idle)
      } else {
        result(FlutterError(
          code: "idle_unavailable", message: "Could not read macOS idle time.", details: nil))
      }
    case "shutdownIfStillIdle":
      guard let expectedIdle = call.arguments as? NSNumber, expectedIdle.int64Value >= 1000 else {
        result(FlutterError(code: "invalid_idle", message: "Expected an idle time.", details: nil))
        return
      }
      // The system process descriptor addresses this session's loginwindow.
      var process = ProcessSerialNumber(highLongOfPSN: 0, lowLongOfPSN: UInt32(kSystemProcess))
      guard let target = withUnsafeBytes(of: &process, { bytes in
        NSAppleEventDescriptor(descriptorType: DescType(typeProcessSerialNumber), data: Data(bytes))
      }) else {
        result(FlutterError(
          code: "shutdown_failed", message: "Could not address the macOS login session.", details: nil))
        return
      }
      let event = NSAppleEventDescriptor(
        eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEShutDown),
        targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID))
      guard let idle = idleMilliseconds() else {
        result(FlutterError(
          code: "idle_unavailable", message: "Could not recheck macOS idle time.", details: nil))
        return
      }
      if !warningVisible || idle < expectedIdle.int64Value {
        result(false)
        return
      }
      do {
        _ = try event.sendEvent(options: [.noReply, .neverInteract], timeout: 5)
        result(true)
      } catch {
        result(FlutterError(
          code: "shutdown_failed", message: "macOS rejected the shutdown request.",
          details: (error as NSError).code))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let channel = FlutterMethodChannel(
      name: "autoshut/desktop", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handleIdleCall(call, result: result)
    }

    super.awakeFromNib()
  }
}
