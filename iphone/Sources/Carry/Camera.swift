import AVFoundation
import CoreImage
import ImageIO
import UIKit

struct Snap: Identifiable {
  static let most = 8
  let id = UUID()
  let jpeg: Data
  let image: UIImage
  // Small and round-cornered, to sit inside the transcript.
  let stamp: UIImage
  let time: Double?
  var notes: String?

  init?(jpeg: Data, time: Double?) {
    guard let image = UIImage(data: jpeg) else { return nil }
    self.jpeg = jpeg
    self.image = image
    self.time = time
    let size = CGSize(width: 24, height: 24)
    stamp = UIGraphicsImageRenderer(size: size).image { _ in
      UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 5).addClip()
      let scale = max(size.width / image.size.width, size.height / image.size.height)
      let fill = CGSize(width: image.size.width * scale, height: image.size.height * scale)
      image.draw(
        in: CGRect(
          x: (size.width - fill.width) / 2, y: (size.height - fill.height) / 2, width: fill.width,
          height: fill.height))
    }
  }
}

// A photo from the library in the same form as one from the camera. Encoding it again also
// leaves out the location and other details stored with the original.
enum LibraryPhoto {
  static func jpeg(_ data: Data) -> Data? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: Camera.edge,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
  }
}

// The back camera, sharing the microphone's capture session. Photos are preview frames, so
// there is no shutter sound for the microphone to hear and no pause between them.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
  static let edge: CGFloat = 1024
  // Joins the session before it starts. Attaching it later would interrupt the sound.
  let preview: AVCaptureVideoPreviewLayer?
  let still: UIImage?
  private let lock = NSLock()
  private var waiting: [@Sendable (Data?) -> Void] = []
  private let context = CIContext()

  static func allowed() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }

  // Nil leaves the session as it was, so dictation carries on without a camera.
  init?(joining session: AVCaptureSession) {
    let preview = AVCaptureVideoPreviewLayer()
    self.preview = preview
    still = nil
    super.init()
    let kinds: [AVCaptureDevice.DeviceType] = [
      .builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera,
    ]
    // The multi-lens cameras switch to the close-up lens for nutrition labels by themselves.
    guard
      let device = kinds.lazy.compactMap({
        AVCaptureDevice.default($0, for: .video, position: .back)
      }).first, let input = try? AVCaptureDeviceInput(device: device)
    else { return nil }
    let frames = AVCaptureVideoDataOutput()
    frames.alwaysDiscardsLateVideoFrames = true
    frames.setSampleBufferDelegate(self, queue: DispatchQueue(label: "carry.frames"))
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    guard session.canAddInput(input) else { return nil }
    session.addInput(input)
    guard session.canAddOutput(frames) else {
      session.removeInput(input)
      return nil
    }
    session.addOutput(frames)
    preview.session = session
    preview.videoGravity = .resizeAspectFill
    for connection in [frames.connection(with: .video), preview.connection].compactMap({ $0 })
    where connection.isVideoRotationAngleSupported(90) {
      connection.videoRotationAngle = 90
    }
    guard (try? device.lockForConfiguration()) != nil else { return }
    defer { device.unlockForConfiguration() }
    // The same 4:3 shape as the Camera app, and enough pixels for small label print.
    if let format = device.formats.first(where: {
      let size = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
      return size.width == 1920 && size.height == 1440
        && CMFormatDescriptionGetMediaSubType($0.formatDescription)
          == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    }) {
      device.activeFormat = format
    }
    if let wide = device.virtualDeviceSwitchOverVideoZoomFactors.first {
      let zoom = CGFloat(truncating: wide)
      device.videoZoomFactor = min(
        max(zoom, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
    }
    if device.isFocusModeSupported(.continuousAutoFocus) {
      device.focusMode = .continuousAutoFocus
    }
  }

  init(still: UIImage) {
    self.still = still
    preview = nil
  }

  func shoot(_ done: @escaping @Sendable (Data?) -> Void) {
    if let still { return done(still.jpegData(compressionQuality: 0.8)) }
    lock.withLock { waiting.append(done) }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    let ready = lock.withLock {
      defer { waiting = [] }
      return waiting
    }
    guard !ready.isEmpty, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
    let frame = CIImage(cvPixelBuffer: pixels)
    let scale = min(1, Self.edge / max(frame.extent.width, frame.extent.height))
    let quality = CIImageRepresentationOption(
      rawValue: kCGImageDestinationLossyCompressionQuality as String)
    let jpeg = context.jpegRepresentation(
      of: frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
      colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [quality: 0.8])
    for done in ready { done(jpeg) }
  }
}

// Photos of saved meals, kept on the phone after the first look.
enum PhotoShelf {
  private static let folder = FileManager.default.urls(
    for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("photos")
  private static func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id).jpg") }

  static func keep(_ jpeg: Data, id: UUID) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? jpeg.write(to: file(id), options: [.atomic, .completeFileProtection])
  }
  static func photo(_ id: UUID, from api: API) async -> UIImage? {
    if let saved = try? Data(contentsOf: file(id)), let image = UIImage(data: saved) {
      return image
    }
    guard let jpeg = try? await api.photo(id), let image = UIImage(data: jpeg) else { return nil }
    if !api.demo { keep(jpeg, id: id) }
    return image
  }
}
