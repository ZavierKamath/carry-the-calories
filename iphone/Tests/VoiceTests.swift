// swiftc Sources/Carry/{DiaryClock,History,DiaryStorage,Recipe,Meal,Voice}.swift Tests/VoiceTests.swift -o .build/carry-voice && .build/carry-voice
import Foundation

@main struct VoiceTests {
  static func json(_ value: some Encodable) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
  }

  static func main() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Denver")!
    let now = calendar.date(
      from: DateComponents(year: 2026, month: 3, day: 8, hour: 3, minute: 59))!
    let selected = calendar.date(from: DateComponents(year: 2026, month: 3, day: 6))!
    let context = VoiceContext(selected: selected, now: now, calendar: calendar)
    let request = try json(Transcript(text: "my toast", recipe: false, context: context))
    precondition(request["today"] as? String == "2026-03-07")
    precondition(request["day"] as? String == "2026-03-06")
    precondition(request["timezone"] as? String == "America/Denver")
    precondition(request["voice"] as? Bool == true && request["recipe"] as? Bool == false)
    for legacy in [
      Transcript(text: "my toast", recipe: false),
      Transcript(text: "my toast", recipe: true, context: context),
    ] {
      let body = try json(legacy)
      precondition(Set(body.keys) == ["text", "recipe"])
    }

    let decoder = JSONDecoder()
    let id = UUID()
    let plan = """
      {"voice":{"lines":["Delete toast", "Total: 130 kcal"],"destructive":true,"id":"\(id)"},
       "portions":"ignore me"}
      """
    guard case .voice(let review) = try decoder.decode(Interpretation.self, from: Data(plan.utf8))
    else { fatalError("Voice takes precedence over ordinary meal fields") }
    precondition(review.id == id && review.destructive && review.lines.count == 2)
    precondition(!review.canApply(id, confirmed: false))
    precondition(!review.canApply(UUID(), confirmed: true))
    precondition(review.canApply(id, confirmed: true))
    let change = "Change 2026-03-07 12:00 · Chicken · 150 g · 248 kcal, 46.5 g protein\nto 2026-03-07 12:00 · Chicken · 50 g · 83 kcal, 15.5 g protein"
    let rows = change.components(separatedBy: "\n").compactMap { ReviewNutrition($0) }
    precondition(rows.count == 2 && rows[0].title == "Change 2026-03-07 12:00 · Chicken · 150 g")
    precondition(rows[0].protein == "46.5" && rows[1].calories == "83")
    precondition(ReviewNutrition("Total · 2026-03-07: 330 kcal, 0.0 g protein")?.title == "Total · 2026-03-07")
    precondition(ReviewNutrition("Remove batch: Chicken") == nil)
    let clarify = #"{"voice":{"lines":[],"question":"Which day?","destructive":false}}"#
    guard
      case .voice(let question) = try decoder.decode(Interpretation.self, from: Data(clarify.utf8))
    else { fatalError("Missing question") }
    precondition(question.id == nil && question.question == "Which day?")
    precondition(!question.canApply(id, confirmed: true))
    let reply = VoiceContext.following(
      "Delete toast", question: question.question, with: "Yesterday")
    let correction = VoiceContext.following(reply, question: nil, with: "Actually, today")
    precondition(correction.hasPrefix(reply) && correction.hasSuffix("Actually, today"))
    precondition(
      reply.hasPrefix("Delete toast") && reply.contains("Which day?")
        && reply.hasSuffix("Yesterday"))
    let ordinary =
      #"{"voice":null,"portions":[],"foods":[{"name":"toast","calories":130,"protein":4}]}"#
    guard case .meal(let meal) = try decoder.decode(Interpretation.self, from: Data(ordinary.utf8))
    else { fatalError("Missing ordinary meal") }

    let saved = Recipe(name: "Oats", weight_g: 300)
    let made = Recipe(name: "Soup", weight_g: 400)
    let mixed = Meal(
      batch: made,
      portions: [
        Portion(batch: saved, grams: 120),
        Portion(batch: made, fraction: 0.5),
      ], foods: meal.foods)
    let (entries, portions) = try mixed.draft(at: now)
    precondition(entries.count == 3 && portions.count == 2)
    let all = Commit(rows: entries, batch: made, portions: portions)
    precondition(all.links?.map(\.batch_id) == [saved.id, made.id])
    let links = try json(all)["links"] as! [[String: String]]
    precondition(links[1] == ["id": entries[1].id.uuidString, "batch_id": made.id.uuidString])
    var edited = entries[0]
    edited.calories += 10
    let removed = Commit(rows: [entries[2], edited], batch: made, portions: portions)
    let body = try json(removed)
    precondition(body["links"] == nil)
    let manual = Commit(
      rows: [entries[0]], batch: nil, portions: [entries[0].id: mixed.portions[0]])
    precondition(
      manual.links?.first?.batch_id == saved.id && manual.links?.first?.id == entries[0].id)
    print("Voice and recipe link checks passed")
  }
}
