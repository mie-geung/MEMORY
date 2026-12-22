import CoreImage
import Flutter
import Vision

/// 사진 속 물건만 오린다. Apple의 기본 기능이라 사진이 휴대폰 밖으로 나가지 않는다.
enum ObjectCutter {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "memory/object_cutter", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard #available(iOS 17.0, *) else {
        return result(call.method == "isSupported" ? false : FlutterMethodNotImplemented)
      }
      switch call.method {
      case "isSupported":
        result(true)
      case "cut":
        guard let args = call.arguments as? [String: Any],
          let pixels = (args["pixels"] as? FlutterStandardTypedData)?.data,
          let width = args["width"] as? Int, let height = args["height"] as? Int,
          width > 0, height > 0, pixels.count == width * height * 4
        else {
          return result(FlutterError(code: "bad_arguments", message: nil, details: nil))
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let reply: Any?
          do {
            reply = try cut(pixels, width: width, height: height)
              .map { FlutterStandardTypedData(bytes: $0) }
          } catch {
            reply = FlutterError(code: "failed", message: nil, details: nil)
          }
          DispatchQueue.main.async { result(reply) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// 같은 크기의 RGBA 그림에서 물건이 아닌 곳을 투명하게 만든다. 물건이 없으면 nil.
  @available(iOS 17.0, *)
  private static func cut(_ pixels: Data, width: Int, height: Int) throws -> Data? {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let size = CGSize(width: width, height: height)
    let image = CIImage(
      bitmapData: pixels, bytesPerRow: width * 4, size: size, format: .RGBA8, colorSpace: space)
    let handler = VNImageRequestHandler(ciImage: image)
    let request = VNGenerateForegroundInstanceMaskRequest()
    try handler.perform([request])
    guard let found = request.results?.first, !found.allInstances.isEmpty else { return nil }
    let buffer = try found.generateMaskedImage(
      ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false)
    var output = Data(count: width * height * 4)
    output.withUnsafeMutableBytes {
      CIContext().render(
        CIImage(cvPixelBuffer: buffer), toBitmap: $0.baseAddress!, rowBytes: width * 4,
        bounds: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: space)
    }
    return output
  }
}
