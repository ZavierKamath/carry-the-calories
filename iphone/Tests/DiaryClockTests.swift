// swiftc Sources/Carry/DiaryClock.swift Tests/DiaryClockTests.swift -o /tmp/carry-clock && /tmp/carry-clock
import Foundation

@main struct DiaryClockTests {
  static func main() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Denver")!
    func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
      calendar.date(
        from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    // Local clock, including both changes in daylight saving time.
    for (month, day) in [(12, 12), (3, 8), (11, 1)] {
      let boundary = at(month, day, 4)
      let previous = calendar.date(byAdding: .day, value: -1, to: at(month, day, 0))!
      for time in [at(month, day, 0), at(month, day, 1, 30), at(month, day, 3, 59)] {
        precondition(calendar.diaryDay(containing: time) == previous)
        precondition(calendar.nextDiaryDay(after: time) == boundary)
      }
      precondition(calendar.diaryDay(containing: boundary) == at(month, day, 0))
      precondition(calendar.nextDiaryDay(after: boundary) == at(month, day + 1, 4))
    }
    precondition(calendar.diaryStamp(for: at(12, 12, 3, 59)) == "2026-12-11")
    precondition(calendar.diaryStamp(for: at(12, 12, 4)) == "2026-12-12")
    print("Diary clock checks passed")
  }
}
