// swiftc Sources/Carry/Recipe.swift Tests/RecipeTests.swift -o /tmp/carry-recipe && /tmp/carry-recipe
import Foundation

@main struct RecipeTests {
  static func main() {
    var recipe = Recipe(
      name: "Dip",
      ingredients: [
        Ingredient(name: "Yogurt", grams: 200, basis_g: 100, calories: 70, protein_g: 12),
        Ingredient(name: "Cheese", grams: 60, basis_g: 30, calories: 100, protein_g: 4),
      ])
    precondition(recipe.weight == 260 && recipe.calories == 340 && recipe.protein == 32)
    let cheese = recipe.ingredients[1]
    precondition(abs(cheese.kcalPer100 - 333.333333) < 0.001)
    precondition(abs(cheese.proteinPer100 - 13.333333) < 0.001)
    recipe.weight_g = 200
    let portion = Portion(batch: recipe, grams: 50)
    precondition(portion.calories == 85 && portion.protein == 8)
    precondition(Portion(batch: recipe, fraction: 0.25).weight == 50)
    let next = recipe.remake()
    precondition(next.weight_g == nil && next.id != recipe.id && recipe.weight_g == 200)
    print("Recipe checks passed")
  }
}
