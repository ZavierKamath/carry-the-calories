import Foundation
import SwiftUI

struct Extraction: Encodable {
  var text: String
  var mode: String
  var reference: String?
  var photos: [String]?
}
struct PhotoLink: Decodable {
  let id: UUID
  let logs: [UUID]
}
struct API {
  let demo: Bool
  var trace = UUID()
  var origin = "app"
  private var prefix: String { demo ? "/demo" : "" }
  var logs: String { prefix + "/logs" }
  func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
    let photo = path.contains("/photo/")
    var req = URLRequest(
      url: URL(string: Local.host + path)!, cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: path.hasSuffix("/interpret")
        ? 60 : path == "/extract" || photo || path.hasSuffix("/check-recipe") ? 35 : 20)
    req.setValue("Bearer " + Local.token, forHTTPHeaderField: "Authorization")
    req.setValue(
      path == "/debug/audio"
        ? "audio/mp4" : method == "POST" && photo ? "image/jpeg" : "application/json",
      forHTTPHeaderField: "Content-Type")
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
    let operation = method + " " + (path.hasPrefix("/logs/") ? "/logs/:id" : photo ? "/photo/:id" : path)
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
  private func diaryDecoder() -> JSONDecoder {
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
    return decoder
  }
  func all() async throws -> [Entry] {
    return try diaryDecoder().decode([Entry].self, from: await request(logs))
  }
  func save(
    _ rows: [Entry], batch: Recipe? = nil, portions: [UUID: Portion] = [:], reviewID: UUID? = nil,
    photos: [UUID] = []
  ) async throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .custom { date, e in
      let f = ISO8601DateFormatter()
      f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      var c = e.singleValueContainer()
      try c.encode(f.string(from: date))
    }
    let body = try encoder.encode(
      Commit(rows: rows, batch: batch, portions: portions, reviewID: reviewID, photos: photos))
    _ = try await request(prefix + "/commit", method: "POST", body: body)
  }
  func editRecipe(before: Recipe, after: Recipe) async throws {
    let body = try JSONEncoder().encode(["before": before, "after": after])
    _ = try await request(prefix + "/recipes", method: "PUT", body: body)
  }
  func checkRecipe(_ recipe: Recipe) async throws -> [Ingredient] {
    let body = try JSONEncoder().encode(recipe)
    let data = try await request(prefix + "/check-recipe", method: "POST", body: body)
    return try JSONDecoder().decode(Recipe.self, from: data).ingredients
  }
  func recipes() async throws -> [Recipe] {
    try JSONDecoder().decode([Recipe].self, from: await request(prefix + "/recipes"))
  }
  func interpret(
    _ text: String, recipe: Bool = false, context: VoiceContext? = nil, draft: [Entry]? = nil,
    photos: [UUID] = []
  ) async throws
    -> Interpretation
  {
    let body = try JSONEncoder().encode(
      Transcript(text: text, recipe: recipe, context: context, draft: draft, photos: photos))
    return try diaryDecoder().decode(
      Interpretation.self, from: await request(prefix + "/interpret", method: "POST", body: body))
  }
  func applyVoice(_ id: UUID) async throws {
    let body = try JSONEncoder().encode(["id": id])
    _ = try await request(prefix + "/voice/apply", method: "POST", body: body)
  }
  func remove(_ row: Entry) async throws {
    _ = try await request(logs + "/" + row.id.uuidString, method: "DELETE")
  }
  // Returns the server's notes on the photo, which live previews send back.
  func look(at jpeg: Data, id: UUID) async throws -> String {
    let data = try await request(prefix + "/photo/\(id)", method: "POST", body: jpeg)
    return try JSONDecoder().decode([String: String].self, from: data)["notes"] ?? ""
  }
  func photo(_ id: UUID) async throws -> Data { try await request(prefix + "/photo/\(id)") }
  func photos() async throws -> [PhotoLink] {
    try JSONDecoder().decode([PhotoLink].self, from: await request(prefix + "/photos"))
  }
  func extract(
    _ text: String, mode: String, reference: String? = nil, photos: [String] = []
  ) async throws -> [Estimate] {
    let body = try JSONEncoder().encode(
      Extraction(
        text: text, mode: mode, reference: reference, photos: photos.isEmpty ? nil : photos))
    return try JSONDecoder().decode(
      [Estimate].self, from: await request("/extract", method: "POST", body: body))
  }
}

enum Stage { case idle, preparing, listening, checking, review, followUp, failed }
enum DictationSource { case mainMic, recipe }
@MainActor @Observable final class Diary {
  private let demo = ProcessInfo.processInfo.arguments.contains("--showcase")
  var api: API { API(demo: demo, trace: session, origin: stage == .idle ? "app" : "dictation") }
  private let storage = DiaryStorage()
  private(set) var index: DiaryIndex?
  private var rows: [Entry] { index?.rows ?? [] }
  var day = Calendar.current.diaryDay(containing: Date())
  var past = false
  var period = 7
  var protein = false
  var edit: Entry?
  var stage = Stage.idle
  var dictationRequested = false
  var text = ""
  var draft: [Entry] = []
  var batch: Recipe?
  private(set) var camera: Camera?
  private(set) var snaps: [Snap] = []
  private(set) var shutter = 0
  // The photo library is open over the dictation, which carries on underneath.
  var choosing = false
  // Chosen photos still loading, perhaps from iCloud.
  private(set) var arriving = 0
  private var arrivals: [Task<Void, Never>] = []
  private var chosenAt: Double?
  var photoRoom: Int { max(0, Snap.most - snaps.count - arriving) }
  var canAttach: Bool { stage == .listening && source == .mainMic && !followingUp }
  // Live rows that come from a photo alone.
  private(set) var seen: Set<UUID> = []
  // Saved photos by the diary row that shows them.
  private(set) var prints: [UUID: [UUID]] = [:]
  private var spoken: [Word] = []
  private var uploads: [UUID: Task<Void, Error>] = [:]
  private var source = DictationSource.mainMic
  var recipeMode: Bool { source == .recipe }
  private(set) var voice: VoiceReview?
  private(set) var context: VoiceContext?
  private var original: String?
  private var reviewID: UUID?
  var followingUp: Bool { original != nil }
  var showingBook = false
  var freshEntries: [UUID] = []
  private(set) var undoable: [Entry] = []
  var confirmation: String?
  private var linked: [UUID: Portion] = [:]
  var syncNotice: String?
  var notice: String?
  var saving = false
  private var refreshCount = 0
  var loading: Bool { refreshCount > 0 }
  private var currentDay = Calendar.current.diaryDay(containing: Date())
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
  var today: Bool { day == currentDay }
  var selectingPast: Bool { !today || past }
  func history() -> HistorySummary {
    index?.history(today: currentDay, period: period, calendar: dayCalendar)
      ?? HistorySummary(logs: [:], period: period)
  }
  func on(_ date: Date) -> [Entry] {
    index?.byDay[dayCalendar.startOfDay(for: date)] ?? []
  }
  func date(_ ago: Int) -> Date {
    dayCalendar.date(byAdding: .day, value: -ago, to: currentDay)!
  }
  func select(_ date: Date) {
    day = date
    past = false
  }
  func rollDay() {
    let current = dayCalendar.diaryDay(containing: Date())
    if day == currentDay && day != current { day = current }
    currentDay = current
  }
  func entryDate(on selected: Date? = nil) -> Date {
    let day = selected ?? self.day
    let calendar = dayCalendar
    let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)!
    let last = on(day).last { calendar.diaryDay(containing: $0.datetime) == day }?.datetime
    let appended = last?.addingTimeInterval(0.01) ?? day
    let target = max(appended, day == currentDay ? Date() : noon)
    return calendar.diaryDay(containing: target) == day ? target : noon
  }
  private func loadCache() async {
    guard !demo, index == nil else { return }
    let cached = await storage.load()
    if index == nil { index = cached }
  }
  func store(_ items: [Entry], refreshVersion: Int? = nil) async {
    // Invalidate in-flight refreshes before yielding for a local save or undo.
    if refreshVersion == nil { generation += 1 }
    guard let prepared = await storage.prepare(items, replacing: index) else { return }
    if let refreshVersion, refreshVersion != generation { return }
    index = prepared
    if !demo { try? await storage.save(prepared.rows) }
  }
  func refresh(afterApply: Bool = false) async {
    // A fetch started before /voice/apply can neither stand in for nor overwrite this one.
    guard afterApply || !loading else { return }
    if afterApply { generation += 1 }
    let version = generation
    rollDay()
    refreshCount += 1
    defer { refreshCount -= 1 }
    await loadCache()
    do {
      let fresh = try await api.all()
      if version == generation { await store(fresh, refreshVersion: version) }
      if version == generation { syncNotice = nil }
      if let links = try? await api.photos(), version == generation { arrange(links) }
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
  // One print per photo, on the first row of its meal that still exists.
  private func arrange(_ links: [PhotoLink]) {
    var next: [UUID: [UUID]] = [:]
    for link in links {
      if let row = link.logs.first(where: { index?.ids.contains($0) == true }) {
        next[row, default: []].append(link.id)
      }
    }
    if prints != next { prints = next }
  }
  func snap() {
    guard stage == .listening, !choosing, let camera, let speech, photoRoom > 0 else { return }
    let current = session
    let time = speech.moment
    shutter += 1
    camera.shoot { [weak self] jpeg in
      Task { @MainActor in
        guard let self, let jpeg, self.session == current, let snap = Snap(jpeg: jpeg, time: time)
        else { return }
        self.keep(snap)
      }
    }
  }
  func choosePhotos() {
    guard canAttach, photoRoom > 0 else { return }
    // Mark the word that prompted it, however long the choice takes.
    chosenAt = speech?.moment
    choosing = true
  }
  func attach(_ loads: [@Sendable () async -> Data?]) {
    let loads = loads.prefix(photoRoom)
    guard canAttach, !loads.isEmpty else { return }
    let current = session
    let time = chosenAt
    arriving += loads.count
    arrivals.append(
      Task {
        for load in loads {
          let snap = await load().flatMap { Snap(jpeg: $0, time: time) }
          guard session == current else { return }
          arriving -= 1
          if let snap {
            keep(snap)
          } else {
            notice = "A photo couldn't be opened, so it was left out."
          }
        }
      })
  }
  private func keep(_ snap: Snap) {
    // A tap on Finish can beat the frame by a few milliseconds.
    guard stage == .listening || stage == .checking else { return }
    // A chosen photo can load after a later one was taken. Marks follow the order of the words.
    let place = snaps.firstIndex { ($0.time ?? .infinity) > (snap.time ?? .infinity) }
    snaps.insert(snap, at: place ?? snaps.endIndex)
    text = PhotoMark.text(spoken, photos: snaps.map(\.time))
    uploads[snap.id] = upload(snap)
  }
  private func upload(_ snap: Snap) -> Task<Void, Error> {
    let api = api
    let current = session
    return Task {
      let notes = try await api.look(at: snap.jpeg, id: snap.id)
      guard session == current, let i = snaps.firstIndex(where: { $0.id == snap.id }) else {
        return
      }
      snaps[i].notes = notes
      lastSent = ""
      preview()
    }
  }
  // The server waits for a photo in flight, so only failed uploads cost time here.
  private func interpret(_ request: String, patch: Bool) async throws -> Interpretation {
    let photos = patch ? [] : snaps.map(\.id)
    let ask = { [api, recipeMode, context, draft] in
      try await api.interpret(
        request, recipe: recipeMode, context: context, draft: patch ? draft : nil, photos: photos)
    }
    do { return try await ask() } catch {
      let unsent = snaps.filter { $0.notes == nil }
      guard !patch, !unsent.isEmpty else { throw error }
      let current = session
      for snap in unsent {
        if (try? await uploads[snap.id]?.value) != nil { continue }
        guard session == current else { throw CancellationError() }
        let again = upload(snap)
        uploads[snap.id] = again
        do { try await again.value } catch {
          throw Problem("Your photo couldn't be sent. Check your connection, then check again.")
        }
      }
      guard session == current else { throw CancellationError() }
      return try await ask()
    }
  }
  func applyVoice(id: UUID, confirmed: Bool = false) async {
    guard !saving, stage == .review, voice?.canApply(id, confirmed: confirmed) == true else {
      return
    }
    saving = true
    // A timeout can happen after the server has already changed these rows.
    undoable = []
    freshEntries = []
    defer { saving = false }
    do {
      try await api.applyVoice(id)
      notice = nil
      dismiss()
      showConfirmation("Changes saved")
      await refresh(afterApply: true)
    } catch { notice = error.localizedDescription }
  }
  private func showConfirmation(_ message: String) {
    confirmation = message
    Task {
      try? await Task.sleep(for: .seconds(2))
      if confirmation == message { confirmation = nil }
    }
  }
  func commitDraft() async {
    guard stage == .review, voice == nil else { return }
    await commit(draft, recipe: batch, portions: linked, reviewID: reviewID, photos: snaps)
  }
  func commit(
    _ items: [Entry], delete: Bool = false, recipe: Recipe? = nil, portions: [UUID: Portion] = [:],
    reviewID: UUID? = nil, photos: [Snap] = []
  ) async {
    guard !saving, voice == nil, !items.isEmpty || recipe != nil else { return }
    saving = true
    defer { saving = false }
    do {
      if delete {
        try await api.remove(items[0])
      } else {
        try await api.save(
          items, batch: recipe, portions: portions, reviewID: reviewID, photos: photos.map(\.id))
        if let first = items.first, !photos.isEmpty {
          if !demo { for photo in photos { PhotoShelf.keep(photo.jpeg, id: photo.id) } }
          prints[first.id] = photos.map(\.id)
        }
      }
      if !items.isEmpty {
        await loadCache()
        let added = items.filter { index?.ids.contains($0.id) != true }
        undoable = delete ? [] : added
        if !delete { celebrate(added.map(\.id)) }
        let changed = Set(items.map(\.id))
        await store(rows.filter { !changed.contains($0.id) } + (delete ? [] : items))
      }
      if let recipe { showConfirmation("Saved \(recipe.name)") }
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
        await store(rows.filter { $0.id != entry.id })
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
    let previous = draft[i]
    draft[i][keyPath: field] = value
    draft[i] = draft[i].edited(from: previous)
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
      guard var portion = linked[row.id], portion.batch.id == recipe.id else { continue }
      portion.batch = recipe
      linked[row.id] = portion
      draft[i] = portion.entry(at: row.datetime, id: row.id)
    }
  }
  func applyEdit(_ item: Entry, delete: Bool) async {
    if stage == .review, let i = draft.firstIndex(where: { $0.id == item.id }) {
      let item = item.edited(from: draft[i])
      if delete || item != draft[i] { linked[item.id] = nil }
      if delete { draft.remove(at: i) } else { draft[i] = item }
      edit = nil
    } else {
      let edited = rows.first(where: { $0.id == item.id }).map { item.edited(from: $0) } ?? item
      await commit([edited], delete: delete)
    }
  }
  func dismiss() {
    if !api.demo { UIApplication.shared.isIdleTimerDisabled = false }
    if stage != .idle { api.event(saving ? "dictation.saved" : "dictation.dismissed") }
    session = UUID()
    speech?.cancel()
    speech = nil
    camera = nil
    snaps = []
    spoken = []
    seen = []
    for upload in uploads.values { upload.cancel() }
    uploads = [:]
    for arrival in arrivals { arrival.cancel() }
    arrivals = []
    arriving = 0
    choosing = false
    chosenAt = nil
    tick?.cancel()
    stage = .idle
    text = ""
    draft = []
    source = .mainMic
    voice = nil
    context = nil
    reviewID = nil
    original = nil
    batch = nil
    linked = [:]
    reference = nil
    lastSent = ""
    revision = 0
    latest = 0
    referenceRevision = 0
  }
  func begin(sample: Bool = false, source: DictationSource = .mainMic) async {
    guard stage == .idle, !saving else { return }
    self.source = source
    rollDay()
    if past { select(date(0)) }
    await listen(sample: sample)
  }
  func followUp() {
    guard stage == .review, !saving, context != nil || voice?.question != nil else { return }
    original = text
    text = ""
    notice = nil
    stage = .followUp
  }
  func cancelFollowUp() {
    guard stage == .followUp, let original else { return }
    text = original
    self.original = nil
    notice = nil
    stage = .review
  }
  func dictateFollowUp() async {
    guard stage == .followUp, text.isEmpty else { return }
    session = UUID()
    await listen(sample: false)
  }
  private func listen(sample: Bool) async {
    UIApplication.shared.isIdleTimerDisabled = true
    notice = nil
    stage = .preparing
    let current = session
    api.event(recipeMode ? "recipe.listening" : "meal.listening")
    let mic = Dictation()
    if !sample && !demo && Diagnostics.audio { mic.clip = VoiceClip() }
    speech = mic
    do {
      // Corrections and recipes are spoken only. A review already has its photos.
      let photos = source == .mainMic && !followingUp && (!sample || Showcase.photos)
      mic.heard = { [weak self] ms in
        guard let self, session == current else { return }
        api.event("\(camera == nil ? "mic" : "camera").ready.\(ms)")
        notice = nil
      }
      try await mic.prepare(sample: sample, photos: photos) { [weak self] words in
        guard let self, session == current else { return }
        if followingUp {
          text = PhotoMark.text(words, photos: [])
        } else {
          spoken = words
          text = PhotoMark.text(words, photos: snaps.map(\.time))
        }
      }
      guard session == current else { return }
      camera = mic.camera
      stage = .listening
      Task {
        try? await Task.sleep(for: .seconds(3))
        guard session == current, stage == .listening, mic.moment == nil else { return }
        api.event("mic.silent")
        notice = "No sound is coming from the microphone. Close this and try again."
      }
      if followingUp { return }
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
        if followingUp {
          mic.cancel()
          speech = nil
          UIApplication.shared.isIdleTimerDisabled = false
          stage = .followUp
        } else {
          dismiss()
        }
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
    let photos = snaps.map { $0.notes ?? "" }
    for check in seq.isMultiple(of: 3) ? [false, true] : [false] {
      let order = seq * 2 + (check ? 1 : 0)
      Task {
        guard
          let result = try? await api.extract(
            snapshot, mode: check ? "check" : "live", reference: check ? nil : ref,
            photos: photos),
          session == current, stage == .listening
        else { return }
        if check && seq > referenceRevision {
          referenceRevision = seq
          reference = result.map(\.name).joined(separator: ", ")
        }
        guard order > latest else { return }
        latest = order
        let rows = keepingRows(
          result.map { Entry(name: $0.name, calories: 0, protein: 0) }, from: draft)
        withAnimation {
          seen = Set(zip(rows, result).filter { $0.1.seen == true }.map(\.0.id))
          draft = rows
        }
      }
    }
  }
  func finish() async {
    guard stage == .listening || stage == .failed || stage == .followUp else { return }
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
        camera = nil
      }
      for arrival in arrivals { await arrival.value }
      guard session == current else { return }
      arrivals = []
      if !followingUp { text = PhotoMark.complete(text, count: snaps.count) }
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw Problem("I didn't hear anything. Type it below or try again.")
      }
      api.event("speech.final", text: text)
      if source == .mainMic && context == nil {
        rollDay()
        context = VoiceContext(selected: day)
      }
      let request =
        original.map {
          VoiceContext.following($0, question: voice?.question, with: text)
        } ?? text
      let patch = followingUp && voice == nil && batch == nil && !draft.isEmpty
      let result = try await interpret(patch ? text : request, patch: patch)
      guard session == current else { return }
      switch result {
      case .voice(let review):
        if patch { throw Problem(review.question ?? "Which food should I change?") }
        guard context != nil || (review.question != nil && review.id == nil) else {
          throw Problem("Unexpected response. Nothing was saved.")
        }
        if let additions = review.additions, !additions.isEmpty, let id = review.id,
          !review.destructive
        {
          reviewID = id
          voice = nil
          draft = additions
        } else {
          reviewID = nil
          voice = review
          draft = []
        }
        batch = nil
        linked = [:]
      case .meal(let meal):
        let time = entryDate(on: context?.selected)
        if patch {
          (draft, linked) = try meal.revising(draft, linked: linked, at: time)
        } else {
          (draft, linked) = try meal.draft(at: time)
          reviewID = nil
        }
        batch = meal.batch
        voice = nil
      }
      text = request
      original = nil
      stage = .review
    } catch {
      if session == current {
        api.event("dictation.failed.\((error as NSError).code)", text: text)
        notice = error.localizedDescription
        stage = followingUp ? .followUp : .failed
      }
    }
  }
}
