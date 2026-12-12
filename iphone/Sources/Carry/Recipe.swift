import Foundation

struct Ingredient: Codable {
  var name = ""
  var grams: Double = 0
  var basis_g: Double = 100
  var calories: Double = 0
  var protein_g: Double = 0
  var source: String?
  var state: String?
  var kcalPer100: Double { calories * 100 / basis_g }
  var proteinPer100: Double { protein_g * 100 / basis_g }
  var estimated: Bool { source == nil || source == "" || source == "Estimated by Carry" }
  var link: URL? {
    guard let source, source.hasPrefix("https://") else { return nil }
    return URL(string: source)
  }
  var valid: Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && grams > 0 && basis_g > 0
      && calories >= 0 && calories <= 10 * basis_g && protein_g >= 0 && protein_g <= 1.1 * basis_g
  }
}

struct Recipe: Codable, Identifiable {
  var id = UUID()
  var name = ""
  var variant = ""
  var weight_g: Double?
  var ingredients: [Ingredient] = []
  var saved_at: String?
  var weight: Double { weight_g ?? ingredients.reduce(0) { $0 + $1.grams } }
  var calories: Double { ingredients.reduce(0) { $0 + $1.grams * $1.calories / $1.basis_g } }
  var protein: Double { ingredients.reduce(0) { $0 + $1.grams * $1.protein_g / $1.basis_g } }
  var valid: Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && weight > 0
      && !ingredients.isEmpty && ingredients.allSatisfy(\.valid)
  }
  var date: Date? { saved_at.flatMap { ISO8601DateFormatter().date(from: $0) } }
  func remake() -> Recipe { Recipe(name: name, ingredients: ingredients) }
}

struct Portion: Codable {
  var batch: Recipe
  var grams: Double?
  var fraction: Double?
  var weight: Double { grams ?? batch.weight * (fraction ?? 0) }
  var calories: Double { batch.calories * weight / batch.weight }
  var protein: Double { batch.protein * weight / batch.weight }
}
