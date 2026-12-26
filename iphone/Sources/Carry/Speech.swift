import AVFoundation
import Foundation
import QuartzCore
import Speech

@MainActor final class Dictation {
  var clip: VoiceClip?
  // Milliseconds from starting the session to the first sound.
  var heard: ((Int) -> Void)?
  private var analyzer: SpeechAnalyzer?
  private var results: Task<Void, Error>?
  private var continuation: AsyncStream<AnalyzerInput>.Continuation?
  private var microphone: AVCaptureSession?
  private var capture: CaptureInputSequenceProvider?
  private var feed: Task<Void, Error>?
  private var cancelled = false
  private let queue = DispatchQueue(label: "carry.microphone")
  private(set) var camera: Camera?
  // Where the recording had got to, and when, to place a photo between two words.
  private var anchor: (audio: Double, clock: Double)?
  private var origin: Double?
  var moment: Double? {
    anchor.map { $0.audio + CACurrentMediaTime() - $0.clock }
  }

  private func follow(_ input: AnalyzerInput) {
    let start = input.bufferStartTime?.seconds ?? anchor?.audio ?? 0
    if origin == nil { origin = start }
    anchor = (start + input.bufferDuration.seconds, CACurrentMediaTime())
  }
  private func words(_ text: AttributedString) -> [Word] {
    text.runs.map { run in
      var start = run.audioTimeRange?.start.seconds
      // Tolerate word times counted from zero while the buffers use the device clock.
      if let time = start, let origin, time < origin - 1 { start = time + origin }
      return Word(text: String(text[run.range].characters), start: start)
    }
  }

  func prepare(sample: Bool, photos: Bool = false, update: @escaping ([Word]) -> Void) async throws {
    if !sample {
      guard await AVCaptureDevice.requestAccess(for: .audio) else {
        throw Problem("Allow microphone access in Settings to dictate.")
      }
    }
    guard
      let locale = await SpeechTranscriber.supportedLocale(
        equivalentTo: Locale(identifier: "en-US"))
    else { throw Problem("English speech recognition isn't available on this iPhone.") }
    let transcriber = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
      try await request.downloadAndInstall()
    }
    guard !cancelled else { throw CancellationError() }
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    self.analyzer = analyzer
    let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
    continuation = input
    results = Task {
      var fixed = [Word]()
      for try await result in transcriber.results {
        let all = fixed + [Word(text: " ")] + words(result.text)
        if result.isFinal { fixed = all }
        update(all)
      }
    }
    try await analyzer.start(inputSequence: stream)
    if sample {
      var url = FileManager.default.temporaryDirectory.appendingPathComponent("meal.m4a")
      if photos, let voice = Showcase.voice {
        url = voice
      } else {
        try Local.sample.write(to: url)
      }
      if photos { camera = Showcase.plate.map(Camera.init(still:)) }
      let file = try AVAudioFile(forReading: url)
      let converter = try await AnalyzerInputConverter.converter(compatibleWith: [transcriber])
      let frames = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
      feed = Task {
        while file.framePosition < file.length && !Task.isCancelled {
          guard
            let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
          else { break }
          try file.read(into: chunk)
          for item in try converter.convert(chunk, at: nil) {
            input.yield(item)
            follow(item)
          }
          try await Task.sleep(for: .milliseconds(100))
        }
        for item in try converter.flush() { input.yield(item) }
      }
    } else {
      guard let device = AVCaptureDevice.default(for: .audio) else {
        throw Problem("No microphone available.")
      }
      let allowed = photos ? await Camera.allowed() : false
      // This connects the microphone. provider(from:in:) leaves that to the caller.
      let provider = try await CaptureInputSequenceProvider.providerWithSession(
        from: device, compatibleWith: [transcriber])
      guard !cancelled else { throw CancellationError() }
      capture = provider
      // The camera joins the same session: a second would interrupt the microphone.
      let session = provider.captureSession
      microphone = session
      if allowed {
        camera = Camera(joining: session)
        // Without this the shutter tap can't be felt while the microphone is on.
        try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
      }
      let began = CACurrentMediaTime()
      feed = Task {
        for try await frame in provider.analyzerInputs {
          if Task.isCancelled { break }
          if anchor == nil {
            heard?(Int((CACurrentMediaTime() - began) * 1000))
          }
          follow(frame)
          input.yield(frame)
          clip?.append(frame.buffer)
        }
      }
      queue.async { session.startRunning() }
    }
  }
  func waitForSample() async throws { try await feed?.value }
  func stop() async throws {
    if let session = microphone {
      await withCheckedContinuation { done in
        queue.async {
          session.stopRunning()
          done.resume()
        }
      }
      microphone = nil
    }
    feed?.cancel()
    continuation?.finish()
    try await analyzer?.finalizeAndFinishThroughEndOfInput()
    try await results?.value
    capture = nil
  }
  func cancel() {
    cancelled = true
    clip?.discard()
    if let session = microphone { queue.async { session.stopRunning() } }
    microphone = nil
    feed?.cancel()
    results?.cancel()
    continuation?.finish()
    if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
  }
}
