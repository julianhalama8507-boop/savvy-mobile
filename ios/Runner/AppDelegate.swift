import EventKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// SPEC-029A: POLAWARE's own, first-party, READ-ONLY calendar-availability
  /// bridge.
  ///
  /// Added because the maintained third-party plugin considered for this
  /// (`device_calendar_plus` 0.8.0) failed this app's hard
  /// no-`WRITE_CALENDAR`-ever stop-gate on Android (see the SPEC's Phase 1
  /// audit). For consistency the app uses this same first-party bridge on
  /// iOS too, rather than mixing a third-party plugin on one platform with
  /// a first-party one on the other. There is no create/update/delete
  /// method anywhere below — POLAWARE never writes to the calendar, at any
  /// layer, in V1. iOS itself has no OS-level read-only EventKit tier
  /// (`requestFullAccessToEvents` always grants read+write) — this file
  /// simply never calls a write method, and the Dart-side Profile copy is
  /// explicit with the user about why the OS dialog may say "Full Access".
  ///
  /// Only ever returns already-stripped, privacy-minimal facts: start/end
  /// (UTC epoch millis), all-day, status, availability. No title,
  /// description, location, organizer, attendee, calendar name, account,
  /// or any event/calendar id crosses this boundary.
  private let eventStore = EKEventStore()
  private static let channelName = "polaware/availability"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// UIScene life cycle (required since iOS 26/27): with scenes there is no
  /// `window` at launch, so plugin registration and the availability channel
  /// are set up once the implicit Flutter engine exists.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: AppDelegate.channelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "checkPermission":
      result(authorizationStatusString())
    case "requestPermission":
      requestPermission { status in result(status) }
    case "eventsOverlapping":
      guard
        let args = call.arguments as? [String: Any],
        let windowStartMillis = (args["windowStartMillis"] as? NSNumber)?.int64Value,
        let windowEndMillis = (args["windowEndMillis"] as? NSNumber)?.int64Value
      else {
        result(FlutterError(code: "invalid_args", message: "windowStartMillis/windowEndMillis required", details: nil))
        return
      }
      queryEventsOverlapping(windowStartMillis: windowStartMillis, windowEndMillis: windowEndMillis, result: result)
    case "openAppSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func authorizationStatusString() -> String {
    let status = EKEventStore.authorizationStatus(for: .event)
    if #available(iOS 17.0, *) {
      switch status {
      case .notDetermined: return "notDetermined"
      case .restricted: return "restricted"
      case .denied: return "denied"
      case .fullAccess: return "granted"
      case .writeOnly: return "denied"  // never requested by this app; read-only means "not readable"
      case .authorized: return "granted"
      @unknown default: return "denied"
      }
    } else {
      switch status {
      case .notDetermined: return "notDetermined"
      case .restricted: return "restricted"
      case .denied: return "denied"
      case .authorized: return "granted"
      @unknown default: return "denied"
      }
    }
  }

  /// The ONLY path that shows the OS permission dialog — called only in
  /// direct response to the Dart layer's own explicit "Connect calendar"
  /// flow (see `AvailabilityController.connect`), never automatically.
  private func requestPermission(completion: @escaping (String) -> Void) {
    if #available(iOS 17.0, *) {
      eventStore.requestFullAccessToEvents { granted, _ in
        DispatchQueue.main.async { completion(granted ? "granted" : "denied") }
      }
    } else {
      eventStore.requestAccess(to: .event) { granted, _ in
        DispatchQueue.main.async { completion(granted ? "granted" : "denied") }
      }
    }
  }

  /// Runs off the main thread (`EKEventStore.events(matching:)` can be
  /// slow for a large calendar); projection is inherent to `EKEvent`'s own
  /// narrow field read below — only start/end/all-day/status/availability
  /// are ever copied into the returned payload.
  private func queryEventsOverlapping(windowStartMillis: Int64, windowEndMillis: Int64, result: @escaping FlutterResult) {
    guard authorizationStatusString() == "granted" else {
      result(FlutterError(code: "permission_denied", message: "Calendar access not granted", details: nil))
      return
    }
    DispatchQueue.global(qos: .userInitiated).async { [eventStore] in
      let start = Date(timeIntervalSince1970: TimeInterval(windowStartMillis) / 1000.0)
      let end = Date(timeIntervalSince1970: TimeInterval(windowEndMillis) / 1000.0)
      // `calendars: nil` = every calendar the granted access covers —
      // deliberately not narrowed to one calendar/account (see this app's
      // "no calendar selection UI" scope rule).
      let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
      let events = eventStore.events(matching: predicate).map { event -> [String: Any] in
        [
          "startMillis": Int64(event.startDate.timeIntervalSince1970 * 1000),
          "endMillis": Int64(event.endDate.timeIntervalSince1970 * 1000),
          "allDay": event.isAllDay,
          "status": Self.statusCode(event.status),
          "availability": Self.availabilityCode(event.availability),
        ]
      }
      DispatchQueue.main.async { result(events) }
    }
  }

  private static func statusCode(_ status: EKEventStatus) -> String {
    switch status {
    case .confirmed: return "confirmed"
    case .tentative: return "tentative"
    case .canceled: return "cancelled"
    default: return "unknown"
    }
  }

  private static func availabilityCode(_ availability: EKEventAvailability) -> String {
    switch availability {
    case .busy: return "busy"
    case .free: return "free"
    case .tentative: return "tentative"
    case .unavailable: return "unavailable"
    default: return "unknown"
    }
  }
}

/// Scene delegate referenced from Info.plist (UIApplicationSceneManifest).
/// Flutter's own `FlutterSceneDelegate` forwards scene events, deep links and
/// plugin scene callbacks; no custom behaviour is needed.
class SceneDelegate: FlutterSceneDelegate {}
