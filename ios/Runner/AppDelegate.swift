import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 알림을 눌러 켠 일도 놓치지 않게 켜지기 전에 정한다.
    UNUserNotificationCenter.current().delegate = Push.shared
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    ObjectCutter.register(with: messenger)
    Sensitivity.register(with: messenger)
    registerBackgroundTime(with: messenger)
    Push.shared.register(with: messenger)
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    Push.shared.didRegister(deviceToken)
  }

  /// 앱을 나간 뒤에도 보내던 사진을 마저 보낼 시간을 조금 얻는다.
  private func registerBackgroundTime(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "memory/background", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "begin":
        var task = UIBackgroundTaskIdentifier.invalid
        // 시간이 다 되면 스스로 끝내야 iPhone이 앱을 강제로 끄지 않는다.
        task = UIApplication.shared.beginBackgroundTask {
          UIApplication.shared.endBackgroundTask(task)
        }
        result(task == .invalid ? nil : task.rawValue)
      case "end":
        if let id = call.arguments as? Int {
          UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: id))
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
