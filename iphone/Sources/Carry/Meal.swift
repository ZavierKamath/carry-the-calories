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
  // A food in the photo that nobody has mentioned yet. Live previews only.
  var seen: Bool?
}

extension Entry {
  // The editor displays the portion in the name. Never retain the old estimated
  // weight after a portion change, especially a change from grams to a count.
  func edited(from previous: Entry) -> Entry {
    var item = self
    if name == previous.name {
      if calories != previous.calories,
        let suffix = name.firstMatch(of: #/(?i) · [0-9.,]+\s*(?:k?cals?|calories?)$/#)
      {
        item.name = String(name[..<suffix.range.lowerBound]) + " · \(number(calories)) calories"
        item.grams = nil
      }
      return item
    }
    item.grams = nil
    if let match = name.firstMatch(
      of: #/(?i)(?:^|[ ·])~?([0-9]+(?:[.,][0-9]+)?)\s*(?:g|grams?)\s*$/#),
      let g = try? Double(String(match.1), format: .number, lenient: false), g > 0, g <= 100000
    {
      item.grams = g
    }
    return item
  }
}

struct DraftEdit: Decodable {
  let index: Int
  let remove: Bool
  let grams: Double?
  let calories: Double?
  let protein: Double?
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
  var edits: [DraftEdit]?

  // Indices always refer to the pre-reply draft, including manual corrections.
  func revising(_ rows: [Entry], linked: [UUID: Portion], at time: Date) throws -> (
    [Entry], [UUID: Portion]
  ) {
    var result = rows
    var links = linked
    var touched = Set<Int>()
    for edit in (edits ?? []).sorted(by: { $0.index > $1.index }) {
      guard edit.index > 0, edit.index <= rows.count, touched.insert(edit.index).inserted else {
        throw Problem("Which food should I change?")
      }
      let i = edit.index - 1
      var row = rows[i]
      if edit.remove {
        links[row.id] = nil
        result.remove(at: i)
        continue
      }
      if let grams = edit.grams {
        if var portion = links[row.id] {
          portion.grams = grams
          portion.fraction = nil
          links[row.id] = portion
          row = portion.entry(at: row.datetime, id: row.id)
        } else {
          if let old = row.grams, old > 0 {
            row.calories = (row.calories * grams / old).rounded()
            row.protein = (row.protein * grams / old * 10).rounded() / 10
          } else if edit.calories == nil || edit.protein == nil {
            throw Problem(
              "I don't know the original weight. Give the new calories and protein too.")
          }
          row.name =
            (row.name.components(separatedBy: " · ").first ?? row.name) + " · \(number(grams)) g"
          row.grams = grams
        }
      }
      if let kcal = edit.calories {
        row.calories = kcal
        links[row.id] = nil
      }
      if let protein = edit.protein {
        row.protein = protein
        links[row.id] = nil
      }
      result[i] = edit.grams == nil ? row.edited(from: rows[i]) : row
    }
    if !foods.isEmpty || !portions.isEmpty {
      let start = max(time, result.last?.datetime.addingTimeInterval(0.01) ?? time)
      let (new, portions) = try draft(at: start)
      result.append(contentsOf: new)
      links.merge(portions) { _, new in new }
    }
    guard !result.isEmpty else { throw Problem("No foods left. Close the review to discard it.") }
    return (result, links)
  }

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
    let batchID: UUID
    enum CodingKeys: String, CodingKey {
      case id
      case batchID = "batch_id"
    }
  }
  let rows: [Entry]
  let batch: Recipe?
  let links: [Link]?
  let reviewID: UUID?
  let photos: [UUID]?
  enum CodingKeys: String, CodingKey {
    case rows, batch, links, photos
    case reviewID = "review_id"
  }

  init(
    rows: [Entry], batch: Recipe?, portions: [UUID: Portion], reviewID: UUID? = nil,
    photos: [UUID] = []
  ) {
    self.photos = photos.isEmpty ? nil : photos
    self.reviewID = reviewID
    self.batch = batch
    let matches = rows.compactMap { row -> Link? in
      guard let portion = portions[row.id], portion.entry(at: row.datetime, id: row.id) == row
      else { return nil }
      return Link(id: row.id, batchID: portion.batch.id)
    }
    links = matches.isEmpty ? nil : matches
    self.rows = rows.map { entry in
      var row = entry
      if row.diary_day == nil { row.diary_day = Calendar.current.diaryStamp(for: row.datetime) }
      return row
    }
  }
}
