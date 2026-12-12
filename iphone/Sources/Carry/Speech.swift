import AVFoundation
import Foundation
import Speech

struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

@MainActor final class Dictation {
  var clip: VoiceClip?
  private var analyzer: SpeechAnalyzer?
  private var results: Task<Void, Error>?
  private var continuation: AsyncStream<AnalyzerInput>.Continuation?
  private var microphone: AVCaptureSession?
  private var capture: CaptureInputSequenceProvider?
  private var feed: Task<Void, Error>?
  private var cancelled = false
  private let queue = DispatchQueue(label: "carry.microphone")

  func prepare(sample: Bool, update: @escaping (String) -> Void) async throws {
    if !sample {
      guard await AVCaptureDevice.requestAccess(for: .audio) else {
        throw Problem("Allow microphone access in Settings to dictate.")
      }
    }
    guard
      let locale = await SpeechTranscriber.supportedLocale(
        equivalentTo: Locale(identifier: "en-US"))
    else { throw Problem("English speech recognition isn't available on this iPhone.") }
    let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
      try await request.downloadAndInstall()
    }
    guard !cancelled else { throw CancellationError() }
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    self.analyzer = analyzer
    let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
    continuation = input
    results = Task {
      var fixed = ""
      for try await result in transcriber.results {
        let part = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        let text = [fixed, part].filter { !$0.isEmpty }.joined(separator: " ")
        if result.isFinal { fixed = text }
        update(text)
      }
    }
    try await analyzer.start(inputSequence: stream)
    if sample {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("meal.m4a")
      try Local.sample.write(to: url)
      let file = try AVAudioFile(forReading: url)
      let converter = try await AnalyzerInputConverter.converter(compatibleWith: [transcriber])
      let frames = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
      feed = Task {
        while file.framePosition < file.length && !Task.isCancelled {
          guard
            let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
          else { break }
          try file.read(into: chunk)
          for item in try converter.convert(chunk, at: nil) { input.yield(item) }
          try await Task.sleep(for: .milliseconds(100))
        }
        for item in try converter.flush() { input.yield(item) }
      }
    } else {
      guard let device = AVCaptureDevice.default(for: .audio) else {
        throw Problem("No microphone available.")
      }
      let provider = try await CaptureInputSequenceProvider.providerWithSession(
        from: device, compatibleWith: [transcriber])
      guard !cancelled else { throw CancellationError() }
      capture = provider
      let session = provider.captureSession
      microphone = session
      feed = Task {
        for try await frame in provider.analyzerInputs {
          if Task.isCancelled { break }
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
