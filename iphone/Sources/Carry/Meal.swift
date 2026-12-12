import Foundation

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

  func entries(at time: Date) throws -> [Entry] {
    var entries = portions.enumerated().map { i, portion in
      portion.entry(at: time.addingTimeInterval(Double(i) * 0.01))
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
    return entries
  }
}

extension API {
  private var prefix: String { demo ? "/demo" : "" }
  func editRecipe(before: Recipe, after: Recipe) async throws {
    let body = try JSONEncoder().encode(["before": before, "after": after])
    _ = try await request(prefix + "/recipes", method: "PUT", body: body)
  }
  func checkRecipe(_ recipe: Recipe) async throws -> [Ingredient] {
    let body = try JSONEncoder().encode(recipe)
    let data = try await request(prefix + "/check-recipe", method: "POST", body: body)
    return try JSONDecoder().decode(Recipe.self, from: data).ingredients
  }
  func recipes() async throws -> [Recipe] {
    try JSONDecoder().decode([Recipe].self, from: await request(prefix + "/recipes"))
  }
  func interpret(_ text: String, recipe: Bool = false) async throws -> Meal {
    struct Transcript: Encodable {
      let text: String
      let recipe: Bool
    }
    let body = try JSONEncoder().encode(Transcript(text: text, recipe: recipe))
    return try JSONDecoder().decode(
      Meal.self,
      from: await request(prefix + "/interpret", method: "POST", body: body))
  }
}
