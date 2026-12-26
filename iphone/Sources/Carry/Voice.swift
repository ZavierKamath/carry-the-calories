import Foundation

// Keep relative dates anchored to the first request, even across the 4 a.m. cutoff.
struct VoiceContext {
  let today: String
  let day: String
  let timezone: String
  let selected: Date

  init(selected: Date, now: Date = Date(), calendar: Calendar = .current) {
    self.selected = selected
    today = calendar.diaryStamp(for: now)
    // The selected day is already a local midnight, not an instant to shift by four hours.
    day = selected.formatted(
      Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day())
    timezone = calendar.timeZone.identifier
  }

  static func following(_ original: String, question: String?, with reply: String) -> String {
    var text = original
    if let question, !question.isEmpty { text += "\nCarry asked: \(question)" }
    return text + "\nUser follow-up (corrections replace earlier requests): \(reply)"
  }
}

struct Transcript: Encodable {
  let text: String
  let recipe: Bool
  let voice: Bool?
  let today: String?
  let day: String?
  let timezone: String?
  let draft: [Estimate]?
  let photos: [UUID]?

  init(
    text: String, recipe: Bool, context: VoiceContext? = nil, draft rows: [Entry]? = nil,
    photos: [UUID] = []
  ) {
    self.photos = photos.isEmpty ? nil : photos
    draft = rows?.map {
      Estimate(name: $0.name, calories: $0.calories, protein: $0.protein, grams: $0.grams)
    }
    self.text = text
    self.recipe = recipe
    let context = recipe ? nil : context
    voice = context == nil ? nil : true
    today = context?.today
    day = context?.day
    timezone = context?.timezone
  }
}

// Voice entries and daily totals arrive as display strings from voice/resolve.rs.
struct ReviewNutrition {
  let title: String
  let calories: String
  let protein: String

  init?(_ line: String) {
    guard
      let match = line.wholeMatch(
        of: #/(.+)(?: · |: )([0-9]+) kcal, ([0-9]+(?:\.[0-9]+)?) g protein/#
      )
    else { return nil }
    title = String(match.1)
    calories = String(match.2)
    protein = String(match.3)
  }
}

struct VoiceReview: Decodable {
  let lines: [String]
  let additions: [Entry]?
  let answer: String?
  let question: String?
  let destructive: Bool
  let id: UUID?

  func canApply(_ ticket: UUID, confirmed: Bool) -> Bool {
    id == ticket && (!destructive || confirmed)
  }
}

enum Interpretation: Decodable {
  case meal(Meal)
  case voice(VoiceReview)

  private enum CodingKeys: String, CodingKey { case voice }
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if let review = try container.decodeIfPresent(VoiceReview.self, forKey: .voice) {
      self = .voice(review)
    } else {
      self = .meal(try Meal(from: decoder))
    }
  }
}
