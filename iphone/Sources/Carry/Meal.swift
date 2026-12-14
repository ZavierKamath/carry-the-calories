import Foundation

struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

func number(_ value: Double) -> String {
  value.formatted(.number.precision(.fractionLength(0...1)))
}

struct Estimate: Codable {
  var name: String
  var calories: Double?
  var protein: Double?
  var grams: Double?
}

extension Portion {
  func entry(at date: Date, id: UUID = UUID()) -> Entry {
    let label =
      batch.variant.isEmpty || batch.variant == "From cal"
      ? batch.name : "\(batch.name) (\(batch.variant))"
    return Entry(
      id: id, datetime: date, name: "\(label) · \(number(weight)) g",
      calories: calories.rounded(), protein: (protein * 10).rounded() / 10, grams: weight)
  }
}

struct Meal: Decodable {
  var batch: Recipe?
  let portions: [Portion]
  let foods: [Estimate]

  func draft(at time: Date) throws -> (entries: [Entry], portions: [UUID: Portion]) {
    var entries = [Entry]()
    var linked: [UUID: Portion] = [:]
    for portion in portions {
      let row = portion.entry(at: time.addingTimeInterval(Double(entries.count) * 0.01))
      entries.append(row)
      linked[row.id] = portion
    }
    for item in foods {
      guard let calories = item.calories, let protein = item.protein else {
        throw Problem("I couldn't estimate that meal. Nothing was saved.")
      }
      entries.append(
        Entry(
          datetime: time.addingTimeInterval(Double(entries.count) * 0.01),
          name: item.name, calories: calories, protein: protein, grams: item.grams))
    }
    guard batch != nil || !entries.isEmpty else { throw Problem("No food or recipe found.") }
    return (entries, linked)
  }
}

struct Commit: Encodable {
  struct Link: Encodable {
    let id: UUID
    let batch_id: UUID
  }
  let rows: [Entry]
  let batch: Recipe?
  let links: [Link]?

  init(rows: [Entry], batch: Recipe?, portions: [UUID: Portion]) {
    self.batch = batch
    let matches = rows.compactMap { row -> Link? in
      guard let portion = portions[row.id], portion.entry(at: row.datetime, id: row.id) == row
      else { return nil }
      return Link(id: row.id, batch_id: portion.batch.id)
    }
    links = matches.isEmpty ? nil : matches
    self.rows = rows.map { entry in
      var row = entry
      if row.diary_day == nil { row.diary_day = Calendar.current.diaryStamp(for: row.datetime) }
      return row
    }
  }
}
