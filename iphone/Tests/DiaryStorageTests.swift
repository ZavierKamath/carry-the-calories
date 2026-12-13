// swiftc Sources/Carry/{DiaryClock,History,DiaryStorage}.swift Tests/DiaryStorageTests.swift -o /tmp/carry-storage && /tmp/carry-storage
import Foundation

@main struct DiaryStorageTests {
  static func main() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let storage = DiaryStorage(cache: dir.appendingPathComponent("carry.json"))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Denver")!
    let today = calendar.date(from: DateComponents(year: 2026, month: 3, day: 9))!
    func day(_ ago: Int) -> Date { calendar.date(byAdding: .day, value: -ago, to: today)! }

    // Stored day wins over the timestamp. Without a usable stamp, use the 4 a.m. cutoff.
    let early = Entry(datetime: today, name: "Milk", calories: 150, protein: 8)
    let late = Entry(
      datetime: today.addingTimeInterval(3600), name: "Toast", calories: 180,
      protein: 5, diary_day: "invalid")
    let imported = Entry(
      datetime: day(2), name: "Soup", calories: 250, protein: 10,
      diary_day: "2026-03-08")
    let items = [late, imported, early]
    let index = await storage.prepare(items, replacing: nil, calendar: calendar)!
    precondition(index.rows == [imported, early, late])
    precondition(index.ids == Set(items.map(\.id)))
    precondition(index.loggedDays == [day(1)] && index.byDay[day(1)] == index.rows)
    precondition(index.totals[day(1)]?.calories == 580 && index.totals[day(1)]?.protein == 23)
    try await storage.save(index.rows)
    let cached = await storage.load()!
    precondition(cached.rows == index.rows)
    let identical = await storage.prepare(items, replacing: cached)
    precondition(identical == nil)
    var changed = items
    changed[0].protein += 1
    let edited = await storage.prepare(changed, replacing: index, calendar: calendar)
    precondition(edited?.totals[day(1)]?.protein == 24)
    var other = calendar
    other.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    let moved = await storage.prepare(items, replacing: index, calendar: other)
    precondition(moved?.loggedDays.count == 2)

    // Compare the bounded history lookup with the full diary across DST and sparse periods.
    var logs = [Int: DayTotal]()
    var rows = [Entry]()
    for offset in (-1...150).reversed() where offset % 3 != 1 {
      let calories = offset % 5 == 0 ? 500.0 : 1800.0 + Double(offset)
      logs[offset] = DayTotal(calories: calories, protein: 80)
      rows.append(
        Entry(
          datetime: day(offset).addingTimeInterval(43200), name: "Meal",
          calories: calories, protein: 80))
    }
    let history = DiaryIndex(sorted: rows, calendar: calendar)
    for period in [7, 14, 30] {
      let actual = history.history(today: today, period: period, calendar: calendar)
      let full = HistorySummary(logs: logs, period: period)
      for (a, b) in zip(actual.days + [actual.average], full.days + [full.average]) {
        precondition(
          a?.calories == b?.calories && a?.protein == b?.protein && a?.estimated == b?.estimated)
      }
    }
    print("Diary storage checks passed")
  }
}
