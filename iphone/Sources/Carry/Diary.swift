import Foundation
import SwiftUI

struct Entry: Codable, Identifiable, Equatable {
  var id = UUID()
  var datetime = Date()
  var name: String
  var calories: Double
  var protein: Double
  var grams: Double?
  // Preserve the local 4 a.m. assignment when travelling, including NIT history.
  var diary_day: String?
}
struct Estimate: Codable {
  var name: String
  var calories: Double?
  var protein: Double?
  var grams: Double?
}
struct Extraction: Encodable {
  var text: String
  var mode: String
  var reference: String?
}
struct API {
  let demo: Bool
  var trace = UUID()
  var origin = "app"
  var logs: String { demo ? "/demo/logs" : "/logs" }
  func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
    var req = URLRequest(
      url: URL(string: Local.host + path)!, cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: path.hasSuffix("/interpret")
        ? 60 : path == "/extract" || path.hasSuffix("/check-recipe") ? 35 : 20)
    req.setValue("Bearer " + Local.token, forHTTPHeaderField: "Authorization")
    req.setValue(
      path == "/debug/audio" ? "audio/mp4" : "application/json", forHTTPHeaderField: "Content-Type")
    let track = !demo && Diagnostics.enabled && path != "/debug"
    if track {
      req.setValue(trace.uuidString, forHTTPHeaderField: "X-Carry-Session")
      req.setValue(origin, forHTTPHeaderField: "X-Carry-Origin")
      req.setValue(Diagnostics.build, forHTTPHeaderField: "X-Carry-Build")
      req.setValue(Diagnostics.audio ? "audio" : "text", forHTTPHeaderField: "X-Carry-Debug")
    }
    req.httpMethod = method
    req.httpBody = body
    let start = Date()
    let operation = method + " " + (path.hasPrefix("/logs/") ? "/logs/:id" : path)
    var status = "failed"
    defer {
      if track && path != "/debug/event" {
        Diagnostics.record(
          "\(operation) · \(status) · \(Int(Date().timeIntervalSince(start) * 1000)) ms", id: trace)
      }
    }
    let data: Data
    let response: URLResponse
    do { (data, response) = try await URLSession.shared.data(for: req) } catch {
      status = "error \((error as NSError).code)"
      throw error
    }
    status = String((response as? HTTPURLResponse)?.statusCode ?? 0)
    if (response as? HTTPURLResponse)?.statusCode == 401 {
      throw Problem("This phone's access key is out of date.")
    }
    guard let res = response as? HTTPURLResponse, 200..<300 ~= res.statusCode else {
      throw Problem(
        String(data: data, encoding: .utf8).flatMap { $0.isEmpty ? nil : $0 }
          ?? "Check your Tailscale connection.")
    }
    return data
  }
  func all() async throws -> [Entry] {
    let decoder = JSONDecoder()
    let formatter = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let seconds = Date.ISO8601FormatStyle()
    decoder.dateDecodingStrategy = .custom { d in
      let text = try d.singleValueContainer().decode(String.self)
      guard let value = (try? formatter.parse(text)) ?? (try? seconds.parse(text)) else {
        throw Problem("Invalid log date")
      }
      return value
    }
    return try decoder.decode([Entry].self, from: await request(logs))
  }
  func save(_ rows: [Entry], batch: Recipe? = nil) async throws {
    struct Commit: Encodable {
      let rows: [Entry]
      let batch: Recipe?
    }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .custom { date, e in
      let f = ISO8601DateFormatter()
      f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      var c = e.singleValueContainer()
      try c.encode(f.string(from: date))
    }
    let stamped = rows.map { entry in
      var row = entry
      if row.diary_day == nil { row.diary_day = Calendar.current.diaryStamp(for: row.datetime) }
      return row
    }
    let body = try encoder.encode(Commit(rows: stamped, batch: batch))
    _ = try await request(demo ? "/demo/commit" : "/commit", method: "POST", body: body)
  }
  func remove(_ row: Entry) async throws {
    _ = try await request(logs + "/" + row.id.uuidString, method: "DELETE")
  }
  func extract(_ text: String, mode: String, reference: String? = nil) async throws -> [Estimate] {
    let body = try JSONEncoder().encode(Extraction(text: text, mode: mode, reference: reference))
    return try JSONDecoder().decode(
      [Estimate].self, from: await request("/extract", method: "POST", body: body))
  }
}

enum Stage { case idle, preparing, listening, checking, review, failed }
@MainActor final class Diary: ObservableObject {
  private let demo = ProcessInfo.processInfo.arguments.contains("--showcase")
  var api: API { API(demo: demo, trace: session, origin: stage == .idle ? "app" : "dictation") }
  @Published var rows: [Entry] = [] { didSet { indexDays() } }
  private var byDay: [Date: [Entry]] = [:]
  var loggedDays: [Date] { byDay.keys.sorted(by: >) }
  @Published var day = Calendar.current.diaryDay(containing: Date())
  @Published var past = false
  @Published var period = 7
  @Published var protein = false
  @Published var edit: Entry?
  @Published var stage = Stage.idle
  @Published var text = ""
  @Published var draft: [Entry] = []
  @Published var batch: Recipe?
  @Published var recipeMode = false
  @Published var showingBook = false
  @Published var freshEntries: [UUID] = []
  @Published private(set) var undoable: [Entry] = []
  @Published var confirmation: String?
  private var linked: [UUID: Portion] = [:]
  @Published var syncNotice: String?
  @Published var notice: String?
  @Published var saving = false
  @Published var loading = false
  private var lastDay = Calendar.current.diaryDay(containing: Date())
  private var speech: Dictation?
  private var tick: Task<Void, Never>?
  private var session = UUID()
  private var revision = 0
  private var latest = 0
  private var reference: String?
  private var referenceRevision = 0
  private var lastSent = ""
  private var generation = 0
  private var dayCalendar: Calendar { Calendar.current }
  var today: Bool { day == date(0) }
  var selectingPast: Bool { !today || past }
  var cache: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("carry.json")
  }
  private func indexDays() {
    let calendar = dayCalendar
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.dateFormat = "yyyy-MM-dd"
    date.timeZone = calendar.timeZone
    byDay = Dictionary(grouping: rows) { row in
      row.diary_day.flatMap { date.date(from: $0) } ?? calendar.diaryDay(containing: row.datetime)
    }
  }
  func history() -> HistorySummary {
    let calendar = dayCalendar
    let today = date(0)
    var logs: [Int: DayTotal] = [:]
    for (date, entries) in byDay {
      guard let offset = calendar.dateComponents([.day], from: date, to: today).day else {
        continue
      }
      logs[offset] = DayTotal(calories: sum(entries), protein: sum(entries, true))
    }
    return HistorySummary(logs: logs, period: period)
  }
  func on(_ date: Date) -> [Entry] {
    byDay[dayCalendar.startOfDay(for: date)] ?? []
  }
  func date(_ ago: Int) -> Date {
    dayCalendar.date(byAdding: .day, value: -ago, to: dayCalendar.diaryDay(containing: Date()))!
  }
  func select(_ date: Date) {
    day = date
    past = false
  }
  func rollDay() {
    let current = date(0)
    if day == lastDay && day != current { day = current }
    lastDay = current
  }
  func entryDate() -> Date {
    let calendar = dayCalendar
    let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)!
    let last = on(day).map(\.datetime).filter { calendar.diaryDay(containing: $0) == day }.max()
    let appended = last?.addingTimeInterval(0.01) ?? day
    let target = max(appended, today ? Date() : noon)
    return calendar.diaryDay(containing: target) == day ? target : noon
  }
  func store(_ items: [Entry]) {
    generation += 1
    rows = items.sorted { $0.datetime < $1.datetime }
    if !api.demo {
      try? FileManager.default.createDirectory(
        at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? JSONEncoder().encode(rows).write(to: cache, options: [.atomic, .completeFileProtection])
    }
  }
  func refresh() async {
    guard !loading else { return }
    rollDay()
    loading = true
    defer { loading = false }
    if !api.demo, rows.isEmpty, let data = try? Data(contentsOf: cache),
      let saved = try? JSONDecoder().decode([Entry].self, from: data)
    {
      rows = saved
    }
    let version = generation
    do {
      let fresh = try await api.all()
      if version == generation { store(fresh) }
      syncNotice = nil
    } catch {
      guard !Task.isCancelled, version == generation else { return }
      if let url = error as? URLError {
        guard url.code != .cancelled else { return }
        switch url.code {
        case .notConnectedToInternet, .cannotConnectToHost, .networkConnectionLost:
          syncNotice = "Can’t reach Carry. Retrying…"
        case .timedOut: syncNotice = "Diary sync timed out. Retrying…"
        default: syncNotice = url.localizedDescription + " Retrying…"
        }
      } else if error is DecodingError {
        syncNotice = "Couldn’t read the diary data. Tap to retry."
      } else {
        syncNotice = error.localizedDescription
      }
    }
  }
  func commit(_ items: [Entry], delete: Bool = false, recipe: Recipe? = nil) async {
    guard !saving, !items.isEmpty || recipe != nil else { return }
    saving = true
    defer { saving = false }
    do {
      if delete { try await api.remove(items[0]) } else { try await api.save(items, batch: recipe) }
      if !items.isEmpty {
        let added = items.filter { item in !rows.contains { $0.id == item.id } }.map(\.id)
        undoable = delete ? [] : items.filter { added.contains($0.id) }
        if !delete { celebrate(added) }
        store(rows.filter { old in !items.contains { $0.id == old.id } } + (delete ? [] : items))
      }
      if let recipe {
        confirmation = "Saved \(recipe.name)"
        Task {
          try? await Task.sleep(for: .seconds(2))
          confirmation = nil
        }
      }
      if syncNotice != nil { Task { await refresh() } }
      showingBook = false
      edit = nil
      notice = nil
      dismiss()
    } catch { notice = error.localizedDescription }
  }
  func undoAdditions() async {
    let added = undoable
    guard !saving, !added.isEmpty, added.allSatisfy({ rows.contains($0) }) else { return }
    saving = true
    undoable = []
    freshEntries = []
    defer { saving = false }
    do {
      for entry in added {
        try await api.remove(entry)
        store(rows.filter { $0.id != entry.id })
      }
    } catch {
      notice = "Couldn't undo all entries. Check your note."
      await refresh()
    }
  }
  func correct(_ id: UUID, field: WritableKeyPath<Entry, Double>, to value: Double) {
    guard stage == .review, let i = draft.firstIndex(where: { $0.id == id }),
      draft[i][keyPath: field] != value
    else { return }
    linked[id] = nil
    draft[i][keyPath: field] = value
  }
  func celebrate(_ ids: [UUID]) {
    guard !ids.isEmpty else { return }
    freshEntries = ids
    Task {
      try? await Task.sleep(for: .seconds(5))
      if freshEntries == ids {
        freshEntries = []
        undoable = []
      }
    }
  }
  func reviseBatch(_ recipe: Recipe) {
    batch = recipe
    for i in draft.indices {
      let row = draft[i]
      guard var portion = linked[row.id] else { continue }
      portion.batch = recipe
      draft[i] = portion.entry(at: row.datetime, id: row.id)
    }
  }
  func applyEdit(_ item: Entry, delete: Bool) async {
    if stage == .review, let i = draft.firstIndex(where: { $0.id == item.id }) {
      linked[item.id] = nil
      if delete { draft.remove(at: i) } else { draft[i] = item }
      edit = nil
    } else {
      await commit([item], delete: delete)
    }
  }
  func dismiss() {
    if !api.demo { UIApplication.shared.isIdleTimerDisabled = false }
    if stage != .idle { api.event(saving ? "dictation.saved" : "dictation.dismissed") }
    session = UUID()
    speech?.cancel()
    speech = nil
    tick?.cancel()
    stage = .idle
    text = ""
    draft = []
    recipeMode = false
    batch = nil
    linked = [:]
    reference = nil
    lastSent = ""
    revision = 0
    latest = 0
    referenceRevision = 0
  }
  func begin(sample: Bool = false, recipe: Bool = false) async {
    guard stage == .idle else { return }
    recipeMode = recipe
    if past { select(date(0)) }
    UIApplication.shared.isIdleTimerDisabled = true
    notice = nil
    stage = .preparing
    let current = session
    api.event(recipe ? "recipe.listening" : "meal.listening")
    let mic = Dictation()
    if !sample && !demo && Diagnostics.audio { mic.clip = VoiceClip() }
    speech = mic
    do {
      try await mic.prepare(sample: sample) { [weak self] str in
        guard let self, session == current else { return }
        text = str
      }
      guard session == current else { return }
      stage = .listening
      tick = Task { [weak self] in
        while !Task.isCancelled {
          let interval = UserDefaults.standard.object(forKey: "previewInterval") as? Double ?? 1.5
          try? await Task.sleep(for: .seconds(min(4, max(1, interval))))
          guard !Task.isCancelled else { return }
          self?.preview()
        }
      }
      if sample {
        try await mic.waitForSample()
        if current == session { await finish() }
      }
    } catch {
      if current == session {
        api.event("speech.prepare.failed.\((error as NSError).code)")
        dismiss()
        notice = error.localizedDescription
      }
    }
  }
  private func preview() {
    guard stage == .listening, !text.isEmpty, text != lastSent else { return }
    revision += 1
    lastSent = text
    let seq = revision
    let current = session
    let snapshot = text
    let ref = reference
    for check in seq.isMultiple(of: 3) ? [false, true] : [false] {
      let order = seq * 2 + (check ? 1 : 0)
      Task {
        guard
          let result = try? await api.extract(
            snapshot, mode: check ? "check" : "live", reference: check ? nil : ref),
          session == current, stage == .listening
        else { return }
        if check && seq > referenceRevision {
          referenceRevision = seq
          reference = result.map(\.name).joined(separator: ", ")
        }
        guard order > latest else { return }
        latest = order
        withAnimation { draft = result.map { Entry(name: $0.name, calories: 0, protein: 0) } }
      }
    }
  }
  func finish() async {
    guard stage == .listening || stage == .failed else { return }
    let current = session
    stage = .checking
    tick?.cancel()
    notice = nil
    defer {
      if !api.demo && session == current { UIApplication.shared.isIdleTimerDisabled = false }
    }
    do {
      if let mic = speech {
        speech = nil
        let recorder = api
        defer {
          if let clip = mic.clip, session == current {
            if let bytes = clip.finish() {
              recorder.upload(bytes)
            } else {
              recorder.event("audio.encoding.failed")
            }
          } else {
            mic.clip?.discard()
          }
        }
        try await mic.stop()
      }
      guard session == current else { return }
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw Problem("I didn't hear any food. Type it below or try again.")
      }
      api.event("speech.final", text: text)
      let meal = try await api.interpret(text, recipe: recipeMode)
      guard session == current else { return }
      draft = try meal.entries(at: entryDate())
      batch = meal.batch
      linked = [:]
      for (row, portion) in zip(draft, meal.portions) where portion.batch.id == batch?.id {
        linked[row.id] = portion
      }
      stage = .review
    } catch {
      if session == current {
        api.event("dictation.failed.\((error as NSError).code)", text: text)
        notice = error.localizedDescription
        stage = .failed
      }
    }
  }
}
