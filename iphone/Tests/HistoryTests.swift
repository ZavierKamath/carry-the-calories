// swiftc Sources/Carry/History.swift Tests/HistoryTests.swift -o /tmp/carry-history && /tmp/carry-history
@main
struct HistoryTests {
  static func main() {
    // Day 5 is equally far from days 1 and 9. Prefer the older day (9).
    var logs = [Int: DayTotal]()
    for day in 1...9 {
      logs[day] = DayTotal(calories: Double(day) * 1000, protein: Double(day) * 10)
    }
    logs[0] = DayTotal(calories: 20000, protein: 800)
    logs[5] = DayTotal(calories: 999, protein: 200)
    let week = HistorySummary(logs: logs, period: 7)
    let expected = Double(2 + 3 + 4 + 6 + 7 + 8 + 9) / 7
    let estimate = week.days[4]!
    precondition(estimate.estimated)
    precondition(abs(estimate.calories - expected * 1200) < 0.00001)
    precondition(abs(estimate.protein - expected * 10) < 0.00001)
    precondition(week.days[0]!.calories == 1000 && !week.days[0]!.estimated)
    precondition(abs(week.average!.calories - (23000 + estimate.calories) / 7) < 0.00001)
    precondition(abs(week.average!.protein - (230 + estimate.protein) / 7) < 0.00001)
    logs.removeValue(forKey: 5)
    precondition(HistorySummary(logs: logs, period: 30).days[4]!.calories == estimate.calories)

    // A pair of consecutive gaps must not feed one estimate into the next.
    let gaps = HistorySummary(logs: [3: DayTotal(calories: 2000, protein: 100)], period: 7)
    precondition(gaps.days[0]!.calories == 2400 && gaps.days[1]!.calories == 2400)
    precondition(gaps.days[3] == nil && gaps.average!.protein == 100)
    precondition(
      HistorySummary(logs: [1: DayTotal(calories: 800, protein: 5)], period: 7).average == nil)
    print("History checks passed")
  }
}
