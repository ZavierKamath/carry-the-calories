import AVFoundation
import SwiftUI

// Launched explicitly with --showcase. Captures only this app's window, never system UI.
@MainActor final class WindowCapture: NSObject {
  let window: UIWindow
  let writer: AVAssetWriter
  let input: AVAssetWriterInput
  let adapter: AVAssetWriterInputPixelBufferAdaptor
  let width: Int, height: Int
  var link: CADisplayLink?
  var start = 0.0
  var elapsed: Double { CACurrentMediaTime() - start }
  static let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
  init(window: UIWindow) throws {
    self.window = window
    let url = Self.directory.appendingPathComponent("Carry.mp4")
    try? FileManager.default.removeItem(at: url)
    width = Int(window.bounds.width) * 2
    height = Int(window.bounds.height) * 2
    writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_500_000],
      ])
    input.expectsMediaDataInRealTime = true
    adapter = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
      ])
    super.init()
    writer.add(input)
    guard writer.startWriting() else { throw Problem("Video unavailable") }
    writer.startSession(atSourceTime: .zero)
    start = CACurrentMediaTime()
    link = CADisplayLink(target: self, selector: #selector(frame))
    link?.preferredFramesPerSecond = 30
    link?.add(to: .main, forMode: .common)
  }
  @objc func frame() {
    guard input.isReadyForMoreMediaData, let pool = adapter.pixelBufferPool else { return }
    var pixel: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel)
    guard let pixel else { return }
    CVPixelBufferLockBaseAddress(pixel, [])
    let context = CGContext(
      data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 2, y: -2)
    UIGraphicsPushContext(context)
    window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
    UIGraphicsPopContext()
    CVPixelBufferUnlockBaseAddress(pixel, [])
    adapter.append(pixel, withPresentationTime: CMTime(seconds: elapsed, preferredTimescale: 600))
  }
  func finish() async {
    link?.invalidate()
    input.markAsFinished()
    await writer.finishWriting()
  }
}

// `--showcase --photos` replaces the camera and microphone with files copied into Documents,
// to check the photo flow on a phone nobody is holding. `--showcase --live` uses the real ones.
@MainActor enum Showcase {
  static let live = ProcessInfo.processInfo.arguments.contains("--live")
  static let photos = ProcessInfo.processInfo.arguments.contains("--photos")
  // Adds `photo.jpg` as if chosen from the library, or with `--live` opens the real library
  // for a few seconds to check that the microphone keeps going.
  static let library = ProcessInfo.processInfo.arguments.contains("--library")
  static func chosen() async -> Data? {
    file("photo.jpg").flatMap { try? Data(contentsOf: $0) }.flatMap(LibraryPhoto.jpeg)
  }
  // Visits every screen where Gram moves, without speech or the network session.
  static let gram = ProcessInfo.processInfo.arguments.contains("--gram")
    && ProcessInfo.processInfo.arguments.contains("--showcase")
  enum Stop: Equatable { case home, recipes, settings, intro(Int) }
  static func tour(_ go: (Stop) -> Void) async {
    UIApplication.shared.isIdleTimerDisabled = true
    defer { UIApplication.shared.isIdleTimerDisabled = false }
    let status = WindowCapture.directory.appendingPathComponent("capture.txt")
    func mark(_ message: String) {
      try? message.write(to: status, atomically: true, encoding: .utf8)
    }
    mark("Touring")
    guard
      let window = UIApplication.shared.connectedScenes.compactMap({
        ($0 as? UIWindowScene)?.keyWindow
      }).first, let capture = try? WindowCapture(window: window)
    else { return mark("Failed: no window") }
    for (stop, seconds) in [
      (Stop.home, 3.0), (.recipes, 4), (.home, 1), (.settings, 24), (.home, 1), (.intro(0), 4),
      (.intro(1), 4), (.intro(2), 3), (.intro(3), 14), (.home, 1),
    ] {
      go(stop)
      try? await Task.sleep(for: .seconds(seconds))
    }
    await capture.finish()
    mark("Complete 0 \(capture.elapsed)")
  }
  private static func file(_ name: String) -> URL? {
    let url = WindowCapture.directory.appendingPathComponent(name)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }
  static var voice: URL? { file("photo.m4a") }
  static var plate: UIImage? {
    file("photo.jpg").flatMap { UIImage(contentsOfFile: $0.path) }
  }
}

extension Diary {
  func showcase() async {
    guard api.demo else { return }
    UIApplication.shared.isIdleTimerDisabled = true
    defer { UIApplication.shared.isIdleTimerDisabled = false }
    let status = WindowCapture.directory.appendingPathComponent("capture.txt")
    func mark(_ message: String) {
      try? message.write(to: status, atomically: true, encoding: .utf8)
    }
    func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    var movie: WindowCapture?
    do {
      mark("Connecting")
      for row in try await api.all() { try await api.remove(row) }
      var seed = [
        Entry(
          datetime: Date().addingTimeInterval(-120), name: "Blueberries · 80 g", calories: 46,
          protein: 0.6),
        Entry(
          datetime: Date().addingTimeInterval(-60), name: "Iced latte", calories: 125, protein: 8),
      ]
      for i in 1...7 {
        let foods = [
          ("Greek yogurt", 165.0, 18.0), ("Chicken & rice", 615, 48), ("Sourdough toast", 210, 8),
          ("Salmon bowl", 640, 41), ("Almonds", 170, 6), ("Protein shake", 220, 32),
        ]
        for (index, f) in foods.enumerated() where index != (i * 3) % 7 {
          let factor = Double(78 + (i * 13) % 45) / 100
          seed.append(
            Entry(
              datetime: date(i).addingTimeInterval(43200 + Double(index)), name: f.0,
              calories: (f.1 * factor).rounded(), protein: (f.2 * factor).rounded()))
        }
      }
      try await api.save(seed)
      await store(try await api.all())
      await wait(0.7)
      guard
        let window = UIApplication.shared.connectedScenes.compactMap({
          ($0 as? UIWindowScene)?.keyWindow
        }).first
      else { throw Problem("No window") }
      let capture = try WindowCapture(window: window)
      movie = capture
      await wait(1.4)
      mark("Starting speech")
      let meal = Task { await begin(sample: !Showcase.live) }
      await wait(0.05)
      while stage == .preparing { await wait(0.02) }
      let offset = capture.elapsed
      mark("Dictation \(offset)")
      if Showcase.photos || Showcase.live {
        await wait(2.2)
        if Showcase.library && !Showcase.live {
          attach([Showcase.chosen])
        } else {
          snap()
        }
      }
      await meal.value
      var heard = ""
      if Showcase.live {
        if Showcase.library {
          await wait(1)
          choosePhotos()
          await wait(7)
          choosing = false
        }
        await wait(9)
        heard = " photos \(snaps.count) heard \(text)"
        await finish()
      }
      guard stage == .review else { throw Problem((notice ?? "No review") + heard) }
      await wait(2.5)
      await commitDraft()
      guard stage == .idle else { throw Problem(notice ?? "Save failed") }
      await refresh()
      await wait(2.3)
      withAnimation { past = true }
      await wait(1.9)
      withAnimation { protein = true }
      await wait(1.5)
      withAnimation { select(date(1)) }
      await wait(1.7)
      withAnimation { select(date(0)) }
      await wait(1.8)
      await capture.finish()
      mark("Complete \(offset) \(capture.elapsed)\(heard)")
    } catch {
      await movie?.finish()
      notice = error.localizedDescription
      mark("Failed: \(error.localizedDescription)")
    }
  }
}
