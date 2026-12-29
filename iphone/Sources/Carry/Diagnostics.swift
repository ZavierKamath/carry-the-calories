import AVFoundation
import SwiftUI

// The phone keeps a small, shareable record of failures that couldn't reach the server.
// The local report contains operation names and timings only, never the request body.
enum Diagnostics {
  static var enabled: Bool { UserDefaults.standard.object(forKey: "debugEnabled") as? Bool ?? true }
  static var audio: Bool {
    enabled && (UserDefaults.standard.object(forKey: "debugAudio") as? Bool ?? true)
  }
  static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
  static func record(_ message: String, id: UUID) {
    guard enabled else { return }
    let prefix = String(id.uuidString.prefix(8))
    let line = "\(Date().formatted(.iso8601))  \(prefix)  \(message)"
    Task { @MainActor in
      guard enabled else { return }
      let old = UserDefaults.standard.string(forKey: "debugHistory") ?? ""
      let lines = ([line] + old.split(separator: "\n").prefix(79).map(String.init)).joined(
        separator: "\n")
      UserDefaults.standard.set(lines, forKey: "debugHistory")
    }
  }
}

extension API {
  func event(_ name: String, text: String? = nil) {
    guard !demo, Diagnostics.enabled else { return }
    Diagnostics.record(name, id: trace)
    Task {
      var event = ["event": name]
      event["transcript"] = text
      guard Diagnostics.enabled, let body = try? JSONEncoder().encode(event) else { return }
      _ = try? await request("/debug/event", method: "POST", body: body)
    }
  }
  func upload(_ clip: Data) {
    guard !demo, Diagnostics.audio else { return }
    Task {
      guard Diagnostics.audio else { return }
      _ = try? await request("/debug/audio", method: "POST", body: clip)
    }
  }
}

// Reuse the transcription buffers, never open a second microphone. Only Finish uploads.
@MainActor final class VoiceClip {
  private let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    "carry-\(UUID().uuidString).m4a")
  private var file: AVAudioFile?
  private var seconds: Double = 0
  private var failed = false
  func append(_ buffer: AVAudioPCMBuffer) {
    guard !failed, seconds < 180 else { return }
    let f = buffer.format
    do {
      if file == nil {
        let settings: [String: Any] = [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: f.sampleRate,
          AVNumberOfChannelsKey: Int(f.channelCount), AVEncoderBitRateKey: 32000,
        ]
        file = try AVAudioFile(
          forWriting: url, settings: settings, commonFormat: f.commonFormat,
          interleaved: f.isInterleaved)
        try FileManager.default.setAttributes(
          [.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
      }
      try file?.write(from: buffer)
      seconds += Double(buffer.frameLength) / f.sampleRate
    } catch {
      failed = true
      discard()
    }
  }
  func finish() -> Data? {
    file?.close()
    file = nil
    defer { discard() }
    guard !failed, let bytes = try? Data(contentsOf: url), bytes.count <= 1024 * 1024 else {
      return nil
    }
    return bytes
  }
  func discard() {
    file?.close()
    file = nil
    try? FileManager.default.removeItem(at: url)
  }
}

struct LogControls: View {
  @AppStorage("debugEnabled") private var enabled = true
  @AppStorage("debugAudio") private var audio = true
  var body: some View {
    Toggle(isOn: $enabled) {
      Text("Private diagnostics").fixedSize(horizontal: false, vertical: true)
    }
    .padding(.trailing, 6)
    if enabled {
      Toggle(isOn: $audio) {
        Text("Include dictation audio").fixedSize(horizontal: false, vertical: true)
      }
      .padding(.trailing, 6)
    }
  }
}

struct Preferences: View {
  @Binding var appearance: Appearance
  @Environment(Diary.self) private var d
  @AppStorage("debugHistory") private var history = ""
  @AppStorage("previewInterval") private var interval: Double = 1.5
  @State private var confirm = false
  @State private var result: String?
  @State private var busy = false
  @Environment(\.dismiss) private var dismiss
  let replay: () -> Void
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Text("Settings").font(.pantry(36)).padding(.bottom, 20)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .bottomLeading)
            .background { 
              PencilLine(
                role: .review, life: GramLife(opening: .sign, fidget: .glasses, sleep: .late))
            }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
        Section {
          Picker("Appearance", selection: $appearance) {
            Label("System", systemImage: "circle.lefthalf.filled").tag(Appearance.system)
            Label("Light", systemImage: "sun.max").tag(Appearance.light)
            Label("Dark", systemImage: "moon").tag(Appearance.dark)
          }.pickerStyle(.menu)
          Button(action: replay) { NotebookLabel(title: "Replay the introduction", mark: .replay) }
          LabeledContent("Day starts", value: "4:00 AM")
        }
        Section("Dictation") {
          Stepper(
            "Refresh draft every \(number(interval)) s", value: $interval, in: 1...4, step: 0.5)
        }
        Section {
          LogControls()
        } header: {
          Text("Diagnostics")
        } footer: {
          Text(
            "Save transcripts, AI results, edits and timings in private Supabase logs. Audio includes up to the first 3 minutes of finished in-app dictations. Siri provides text only. Logs rotate after 14 days or 64 MiB, whichever comes first."
          )
        }
        Section {
          LabeledContent("Build", value: Diagnostics.build)
          Button {
            Task {
              busy = true
              await d.refresh()
              busy = false
              result = d.syncNotice ?? "Diary synced."
            }
          } label: {
            Label(
              busy ? "Syncing…" : "Check connection", systemImage: "arrow.triangle.2.circlepath")
          }.disabled(busy)
          if !history.isEmpty {
            NavigationLink("Recent activity") {
              ScrollView {
                Text(history).font(.caption.monospaced()).textSelection(.enabled).frame(
                  maxWidth: .infinity, alignment: .leading
                ).padding()
              }
              .background(Color.paper).navigationTitle("Activity")
              .toolbar { ShareLink(item: history) }
            }
          }
          Button("Clear diagnostic logs", role: .destructive) { confirm = true }
            .confirmationDialog(
              "Clear private logs and recordings? Your diary and recipes will stay.",
              isPresented: $confirm, titleVisibility: .visible
            ) {
              Button("Clear logs", role: .destructive) {
                Task {
                  do {
                    _ = try await d.api.request("/debug", method: "DELETE")
                    history = ""
                    result = "Logs cleared."
                  } catch { result = error.localizedDescription }
                }
              }
            }
        } footer: {
          if let result { Text(result) }
        }
      }.scrollContentBackground(.hidden).background(Color.paper).navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }.tint(.pencil)
  }
}
