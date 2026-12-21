import ActivityKit
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Notifications ("Your reply is waiting") open the right chat when tapped.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "EchoLiveActivity") {
      ReplyActivityBridge.shared.attach(to: registrar.messenger())
    }
  }
}

// The Live Activity for a reply: Lock Screen and Dynamic Island.
//
// The same struct, with the same name and fields, is in
// ios/EchoLiveActivity/EchoReplyAttributes.swift for the widget extension
// that draws it. ActivityKit matches the two by name.
struct EchoReplyAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    /// thinking, writing, paused or ready.
    var step: String
    var body: String
    /// 0...1.
    var progress: Double
  }

  var chatId: String
  var title: String
}

/// Dart talks to this over the "echo/live_activity" channel:
/// start {chatId, title, step, body, progress}, update {...}, end {}.
final class ReplyActivityBridge {
  static let shared = ReplyActivityBridge()
  private var channel: FlutterMethodChannel?
  private var current: Activity<EchoReplyAttributes>?

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "echo/live_activity", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
    self.channel = channel
  }

  private func state(_ args: [String: Any]) -> EchoReplyAttributes.ContentState {
    EchoReplyAttributes.ContentState(
      step: args["step"] as? String ?? "thinking",
      body: args["body"] as? String ?? "",
      progress: args["progress"] as? Double ?? 0
    )
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "supported":
      result(ActivityAuthorizationInfo().areActivitiesEnabled)
    case "start":
      Task {
        await self.endAll()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
          result(false)
          return
        }
        let attributes = EchoReplyAttributes(
          chatId: args["chatId"] as? String ?? "",
          title: args["title"] as? String ?? "Echo"
        )
        do {
          self.current = try Activity.request(
            attributes: attributes,
            content: ActivityContent(state: self.state(args), staleDate: nil),
            pushType: nil
          )
          result(true)
        } catch {
          result(false)
        }
      }
    case "update":
      let content = ActivityContent(state: state(args), staleDate: nil)
      Task {
        await self.current?.update(content)
        result(nil)
      }
    case "end":
      // A finished reply stays on the Lock Screen a little while; otherwise
      // it goes at once.
      let keep = args["keep"] as? Bool ?? false
      Task {
        if let activity = self.current {
          let content = args.isEmpty ? nil : ActivityContent(state: self.state(args), staleDate: nil)
          await activity.end(
            content,
            dismissalPolicy: keep ? .after(Date().addingTimeInterval(15 * 60)) : .immediate
          )
        }
        self.current = nil
        result(nil)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func endAll() async {
    for activity in Activity<EchoReplyAttributes>.activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
    current = nil
  }
}
