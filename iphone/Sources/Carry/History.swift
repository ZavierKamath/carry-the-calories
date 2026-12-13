struct DayTotal {
  let calories: Double
  let protein: Double
  var estimated = false
  var complete: Bool { calories >= 1000 }
}

struct HistorySummary {
  static let neighborCount = 7

  // Index zero is yesterday. A nil day predates tracking or lacks any reference days.
  let days: [DayTotal?]
  let average: DayTotal?

  init(logs: [Int: DayTotal], period: Int) {
    let oldest = logs.keys.max() ?? 0
    let complete = logs.filter { $0.key > 0 && $0.value.complete }
    let offsets = complete.keys.sorted()
    days = (1...period).map { day in
      guard day <= oldest, !complete.isEmpty else { return nil }
      if let actual = complete[day] { return actual }
      // Walk out from the gap instead of sorting the entire diary for each estimate.
      // Prefer the older day (larger offset) for equal distances.
      var older = offsets.firstIndex { $0 > day } ?? offsets.count
      var newer = older - 1
      let count = min(Self.neighborCount, offsets.count)
      var calories = 0.0, protein = 0.0
      for _ in 0..<count {
        let offset: Int
        if newer < 0 || (older < offsets.count && offsets[older] - day <= day - offsets[newer]) {
          offset = offsets[older]
          older += 1
        } else {
          offset = offsets[newer]
          newer -= 1
        }
        let total = complete[offset]!
        calories += total.calories
        protein += total.protein
      }
      return DayTotal(
        calories: calories / Double(count) * 1.2,
        protein: protein / Double(count), estimated: true)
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
