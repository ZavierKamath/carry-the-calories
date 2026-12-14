import AppIntents
import Foundation

// Siri phrase slots accept entities, not arbitrary String parameters. Resolve
// the spoken description on demand; never suggest the user's diary to Siri.
struct SpokenMeal: AppEntity {
  let id: String
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Meal"
  static let defaultQuery = MealQuery()
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct MealQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [SpokenMeal] {
    identifiers.map { SpokenMeal(id: $0) }
  }

  func entities(matching string: String) async throws -> [SpokenMeal] {
    let meal = string.trimmingCharacters(in: .whitespacesAndNewlines)
    return meal.isEmpty ? [] : [SpokenMeal(id: meal)]
  }
}

extension Notification.Name {
  static let mealLogged = Notification.Name("Carry.mealLogged")
}

private func logMeal(_ text: String, recipe: Bool = false) async throws -> IntentDialog {
  let api = API(demo: false, origin: "siri")
  let time = Date()
  guard case .meal(let meal) = try await api.interpret(text, recipe: recipe) else {
    throw Problem("Open Carry to review this request. Nothing was saved.")
  }
  let (entries, portions) = try meal.draft(at: time)
  try await api.save(entries, batch: meal.batch, portions: portions)
  await MainActor.run {
    NotificationCenter.default.post(name: .mealLogged, object: entries.map(\.id))
  }
  let calories = Int(sum(entries).rounded())
  let protein = Int(sum(entries, true).rounded())
  if let batch = meal.batch {
    if entries.isEmpty {
      return "Saved \(batch.name), about \(Int(batch.weight.rounded())) grams in the batch."
    }
    return "Saved \(batch.name) and logged \(calories) calories and \(protein) grams of protein."
  }
  if let portion = meal.portions.first, entries.count == 1 {
    return
      "Logged \(Int(portion.weight.rounded())) grams of \(portion.batch.name), about \(calories) calories and \(protein) grams of protein."
  }
  return "Logged about \(calories) calories and \(protein) grams of protein."
}

struct LogMeal: AppIntent {
  static let title: LocalizedStringResource = "Log a meal"
  static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
  @Parameter(title: "Meal", requestValueDialog: "What did you eat?") var meal: SpokenMeal
  func perform() async throws -> some IntentResult & ProvidesDialog {
    .result(dialog: try await logMeal(meal.id))
  }
}

struct DictateMeal: AppIntent {
  static let title: LocalizedStringResource = "Log food"
  static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
  @Parameter(title: "Food and portions", requestValueDialog: "What did you eat?") var food: String
  func perform() async throws -> some IntentResult & ProvidesDialog {
    .result(dialog: try await logMeal(food))
  }
}

struct StartFoodDictation: AppIntent {
  static let title: LocalizedStringResource = "Dictate food"
  static let description = IntentDescription(
    "Open Carry and start listening for a meal to review before saving.")
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let supportedModes: IntentModes = .foreground(.immediate)
  // The Linux metadata generator reads this flag to encode foreground mode.
  static let openAppWhenRun = true
  @Dependency private var diary: Diary

  @MainActor func perform() async throws -> some IntentResult {
    diary.dictationRequested = true
    return .result()
  }
}

struct MakeRecipe: AppIntent {
  static let title: LocalizedStringResource = "Save a recipe"
  static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
  @Parameter(
    title: "Ingredients or changes",
    requestValueDialog: "What did you make? Include amounts or tell me what changed.")
  var instructions: String
  func perform() async throws -> some IntentResult & ProvidesDialog {
    .result(dialog: try await logMeal(instructions, recipe: true))
  }
}

struct CarryShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: DictateMeal(),
      phrases: [
        "Log food in \(.applicationName)", "Log a meal in \(.applicationName)",
        "Log calories in \(.applicationName)", "In \(.applicationName) log food",
        "Log with \(.applicationName)", "Feed Gram in \(.applicationName)",
      ], shortTitle: "Log food", systemImageName: "mic.fill")
    AppShortcut(
      intent: StartFoodDictation(),
      phrases: ["Dictate food in \(.applicationName)"],
      shortTitle: "Dictate food", systemImageName: "waveform")
    AppShortcut(
      intent: MakeRecipe(),
      phrases: [
        "Save a recipe in \(.applicationName)", "New recipe in \(.applicationName)",
        "Make a new batch in \(.applicationName)", "Update a recipe in \(.applicationName)",
      ], shortTitle: "Save a recipe", systemImageName: "book.closed")
    AppShortcut(
      intent: LogMeal(),
      phrases: [
        "In \(.applicationName) log \(\.$meal)", "Log \(\.$meal) in \(.applicationName)",
      ], shortTitle: "Log a meal", systemImageName: "fork.knife")
  }
}
