import Flutter
import UIKit
import UserNotifications

/// 알림을 받겠다고 묻고, 알림 주소와 알림을 누른 일을 앱에 전한다.
/// 알림에는 내용이 없어서 앱이 우편함을 열어 봐야 무엇이 왔는지 안다.
final class Push: NSObject, UNUserNotificationCenterDelegate {
  static let shared = Push()

  private var channel: FlutterMethodChannel?
  private var opened = false
  private let center = UNUserNotificationCenter.current()
  private let laterKey = "notifyLater"

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "memory/push", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "start": self?.start(result)
      case "ask": self?.ask(result)
      case "later":
        UserDefaults.standard.set(true, forKey: self?.laterKey ?? "")
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  /// 앱을 켜거나 돌아올 때마다 부른다. 이미 본 알림은 치운다.
  /// 아직 물어보지 않았으면 canAsk, 알림을 눌러 켰으면 opened가 참이다.
  /// on은 지금 알림을 받는지, asked는 휴대폰이 권한을 이미 물었는지다.
  private func start(_ result: @escaping FlutterResult) {
    center.removeAllDeliveredNotifications()
    center.getNotificationSettings { settings in
      DispatchQueue.main.async {
        let status = settings.authorizationStatus
        let on = status == .authorized || status == .provisional
        if on {
          UIApplication.shared.registerForRemoteNotifications()
        }
        let later = UserDefaults.standard.bool(forKey: self.laterKey)
        result([
          "canAsk": status == .notDetermined && !later, "opened": self.opened,
          "on": on, "asked": status != .notDetermined,
        ])
        self.opened = false
      }
    }
  }

  private func ask(_ result: @escaping FlutterResult) {
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      DispatchQueue.main.async {
        if granted { UIApplication.shared.registerForRemoteNotifications() }
        result(granted)
      }
    }
  }

  func didRegister(_ token: Data) {
    channel?.invokeMethod("token", arguments: [
      "platform": Self.isSandbox ? "ios-sandbox" : "ios",
      "token": token.map { String(format: "%02x", $0) }.joined(),
    ])
  }

  /// 개발용으로 서명한 앱은 Apple의 시험용 알림 서버를 쓴다.
  /// 스토어와 TestFlight의 앱에는 이 파일이 없다.
  private static let isSandbox: Bool = {
    #if targetEnvironment(simulator)
      return true
    #else
      guard let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
        let data = FileManager.default.contents(atPath: path),
        let text = String(data: data, encoding: .isoLatin1),
        let key = text.range(of: "<key>aps-environment</key>")
      else { return false }
      return text[key.upperBound...].prefix(60).contains("development")
    #endif
  }()

  /// 앱을 쓰는 중이면 알림을 띄우지 않고 앱이 도착 움직임을 보여 준다.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    channel?.invokeMethod("arrived", arguments: nil)
    done([])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler done: @escaping () -> Void
  ) {
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      // 앱이 막 켜지는 중이면 아직 들을 수 없다. start가 대신 전한다.
      opened = true
      channel?.invokeMethod("opened", arguments: nil) { [weak self] answer in
        if answer as? Bool == true { self?.opened = false }
      }
    }
    done()
  }
}
