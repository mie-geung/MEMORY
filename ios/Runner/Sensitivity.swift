import Flutter
import SensitiveContentAnalysis

/// 받은 사진이 보기에 민감할 수 있는지 휴대폰 안에서만 살펴본다. iPhone 설정에서
/// '민감한 콘텐츠 경고'를 켠 사람에게만 작동하고, 결과를 어디에도 보내지 않는다.
enum Sensitivity {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "memory/sensitivity", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "check" else { return result(FlutterMethodNotImplemented) }
      guard #available(iOS 17.0, *), let paths = call.arguments as? [String] else {
        return result(false)
      }
      Task {
        let found = await check(paths)
        await MainActor.run { result(found) }
      }
    }
  }

  @available(iOS 17.0, *)
  private static func check(_ paths: [String]) async -> Bool {
    let analyzer = SCSensitivityAnalyzer()
    guard analyzer.analysisPolicy != .disabled else { return false }
    for path in paths {
      let answer = try? await analyzer.analyzeImage(at: URL(fileURLWithPath: path))
      if answer?.isSensitive == true { return true }
    }
    return false
  }
}
