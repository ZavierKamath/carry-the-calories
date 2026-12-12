import Foundation

extension Calendar {
  // Day keys are local midnights. Compare the wall clock rather than subtracting
  // four elapsed hours, which would move the cutoff on DST weekends.
  func diaryDay(containing instant: Date) -> Date {
    let midnight = startOfDay(for: instant)
    return component(.hour, from: instant) < 4
      ? date(byAdding: .day, value: -1, to: midnight)! : midnight
  }
  func nextDiaryDay(after instant: Date) -> Date {
    nextDate(
      after: instant, matching: DateComponents(hour: 4, minute: 0, second: 0),
      matchingPolicy: .nextTime)!
  }
  func diaryStamp(for instant: Date) -> String {
    let style = Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
    return diaryDay(containing: instant).formatted(style)
  }
}
