// 앱 아이콘과 시작 화면 그림을 만든다. 저장소 맨 위에서: swift tool/icon/make.swift
import AppKit

func png(_ svg: String, _ size: Int, inset: CGFloat = 0, opaque: Bool, to path: String) {
  let image = NSImage(contentsOfFile: "tool/icon/\(svg).svg")!
  let info: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
  let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue)!
  context.interpolationQuality = .high
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
  let side = CGFloat(size)
  image.draw(in: NSRect(x: 0, y: 0, width: side, height: side).insetBy(dx: -side * inset, dy: -side * inset))
  let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
  try! data.write(to: URL(fileURLWithPath: path))
}

let assets = "ios/Runner/Assets.xcassets"
png("icon", 1024, opaque: true, to: "\(assets)/AppIcon.appiconset/AppIcon.png")
for (scale, name) in [(1, ""), (2, "@2x"), (3, "@3x")] {
  // 둘레의 빈 곳을 잘라 그림만 남긴다.
  png("mark", 120 * scale, inset: 0.25, opaque: false, to: "\(assets)/LaunchImage.imageset/LaunchImage\(name).png")
}
for (name, size) in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)] {
  png("icon", size, opaque: true, to: "android/app/src/main/res/mipmap-\(name)/ic_launcher.png")
}
