import Foundation

struct Entry: Codable, Identifiable, Equatable, Sendable {
  var id = UUID()
  var datetime = Date()
  var name: String
  var calories: Double
  var protein: Double
  var grams: Double?
  // Preserve the local 4 a.m. assignment when travelling, including NIT history.
  var diary_day: String?
}

struct DiaryIndex: Sendable {
  let rows: [Entry]
  let ids: Set<UUID>
  let calendar: Calendar
  let byDay: [Date: [Entry]]
  let totals: [Date: DayTotal]
  let loggedDays: [Date]

  init(sorted rows: [Entry], calendar: Calendar) {
    self.rows = rows
    self.calendar = calendar
    ids = Set(rows.map(\.id))
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.dateFormat = "yyyy-MM-dd"
    date.timeZone = calendar.timeZone
    var dates: [String: Date] = [:]
    byDay = Dictionary(grouping: rows) { row in
      if let stamp = row.diary_day {
        if let day = dates[stamp] { return day }
        if let day = date.date(from: stamp) {
          dates[stamp] = day
          return day
        }
      }
      return calendar.diaryDay(containing: row.datetime)
    }
    totals = byDay.mapValues { entries in
      DayTotal(
        calories: entries.reduce(0) { $0 + $1.calories },
        protein: entries.reduce(0) { $0 + $1.protein })
    }
    loggedDays = byDay.keys.sorted(by: >)
  }

  func history(today: Date, period: Int, calendar: Calendar) -> HistorySummary {
    var logs: [Int: DayTotal] = [:]
    var older = 0
    for date in loggedDays {
      guard let total = totals[date],
        let offset = calendar.dateComponents([.day], from: date, to: today).day
      else { continue }
      logs[offset] = total
      // Once we have seven complete days before the chart, nothing older can be nearer.
      if offset > period && total.complete {
        older += 1
        if older == HistorySummary.neighborCount { break }
      }
    }
    return HistorySummary(logs: logs, period: period)
  }
}

// Keep file access, JSON coding and full-diary indexing off the main actor.
actor DiaryStorage {
  private let cache: URL
  private var retryWrite = false

  init(
    cache: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("carry.json")
  ) {
    self.cache = cache
  }

  func load() -> DiaryIndex? {
    guard let data = try? Data(contentsOf: cache),
      let saved = try? JSONDecoder().decode([Entry].self, from: data)
    else { return nil }
    return DiaryIndex(sorted: saved, calendar: .current)
  }

  func prepare(_ items: [Entry], replacing current: DiaryIndex?, calendar: Calendar = .current)
    -> DiaryIndex?
  {
    let rows = items.sorted { $0.datetime < $1.datetime }
    if !retryWrite, let current, calendar == current.calendar, rows == current.rows { return nil }
    return DiaryIndex(sorted: rows, calendar: calendar)
  }

  func save(_ rows: [Entry]) throws {
    retryWrite = true
    try FileManager.default.createDirectory(
      at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(rows).write(to: cache, options: [.atomic, .completeFileProtection])
    retryWrite = false
  }
}
