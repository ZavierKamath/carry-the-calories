struct DayTotal {
  let calories: Double
  let protein: Double
  var estimated = false
}

struct HistorySummary {
  // Index zero is yesterday. A nil day predates tracking or lacks any reference days.
  let days: [DayTotal?]
  let average: DayTotal?

  init(logs: [Int: DayTotal], period: Int) {
    let oldest = logs.keys.max() ?? 0
    let complete = logs.filter { $0.key > 0 && $0.value.calories >= 1000 }
    days = (1...period).map { day in
      guard day <= oldest, !complete.isEmpty else { return nil }
      if let actual = complete[day] { return actual }
      // For equal distances prefer the earlier date (larger days-ago offset).
      let nearby = complete.sorted {
        (abs($0.key - day), -$0.key) < (abs($1.key - day), -$1.key)
      }.prefix(7)
      let count = Double(nearby.count)
      return DayTotal(
        calories: nearby.reduce(0) { $0 + $1.value.calories } / count * 1.2,
        protein: nearby.reduce(0) { $0 + $1.value.protein } / count, estimated: true)
    }
    let totals = days.compactMap { $0 }
    let count = Double(totals.count)
    average =
      totals.isEmpty
      ? nil
      : DayTotal(
        calories: totals.reduce(0) { $0 + $1.calories } / count,
        protein: totals.reduce(0) { $0 + $1.protein } / count)
  }
}
