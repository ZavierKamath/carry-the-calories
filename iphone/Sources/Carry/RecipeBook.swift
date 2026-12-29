import SwiftUI

struct RecipeSummary: View {
  let recipe: Recipe
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(recipe.name).font(.pantry(22)).foregroundStyle(Color.ink)
      if !recipe.variant.isEmpty {
        Text(recipe.variant).font(.gramLabel).foregroundStyle(Color.muted)
      }
      HStack(spacing: 10) {
        Text((recipe.weight_g == nil ? "≈ " : "") + number(recipe.weight) + " g").foregroundStyle(
          Color.muted)
        Text(number(recipe.calories.rounded()) + " kcal").foregroundStyle(Color.pencil)
        Text(number(recipe.protein) + "g protein").foregroundStyle(Color.rust)
      }.font(.gram(14, relativeTo: .footnote)).monospacedDigit().lineLimit(1).minimumScaleFactor(
        0.8)
    }
  }
}

private struct IngredientRow: View {
  let item: Ingredient
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline) {
        Text(item.name).foregroundStyle(Color.ink)
        Spacer()
        Text(number(item.grams) + " g").foregroundStyle(Color.muted)
      }
      HStack(spacing: 8) {
        Text("Per 100 g").foregroundStyle(Color.muted)
        Text(number(item.kcalPer100) + " kcal").foregroundStyle(Color.pencil)
        Text(number(item.proteinPer100) + "g protein").foregroundStyle(Color.rust)
      }.font(.gramCaption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
      if let link = item.link {
        Text(link.host() ?? "Web label").foregroundStyle(Color.muted).font(.gramCaption)
      } else if item.estimated {
        Text("Estimated").font(.gramCaption).foregroundStyle(Color.muted)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
  }
}

struct RecipeBook: View {
  @Environment(Diary.self) private var d
  @State private var recipes: [Recipe] = []
  @State private var editing: Recipe?
  @State private var loading = true
  @State private var filter = ""
  func load() async {
    do {
      recipes = try await d.api.recipes()
      d.notice = nil
      if d.syncNotice != nil { await d.refresh() }
    } catch {
      if !Task.isCancelled { d.notice = error.localizedDescription }
    }
    loading = false
  }
  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 14) {
        ZStack(alignment: .top) {
          PencilLine(
            role: .chef, life: GramLife(opening: .sign, fidget: .pencil, sleep: .late)
          ).frame(height: 104).padding(.trailing, 42)
          PanelTitle(name: "Recipes") { d.showingBook = false }.padding(.top, 24)
        }
        HStack(spacing: 18) {
          Button {
            d.showingBook = false
            Task { await d.begin(source: .recipe) }
          } label: {
            NotebookLabel(title: "Dictate", mark: .mic)
          }
          Spacer()
          Button {
            editing = Recipe()
          } label: {
            NotebookLabel(title: "New by hand", mark: .pencil)
          }
        }.font(.gramLabel).foregroundStyle(Color.pencil).frame(height: 42)
        if !recipes.isEmpty {
          TextField("Find a recipe or variation", text: $filter).padding(12)
            .background(Color.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        }
        if let error = d.notice { Text(error).foregroundStyle(Color.rust).font(.gramNote) }
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            if loading {
              ProgressView()
            } else if recipes.isEmpty {
              Text("Tell me what you made. Next time, just tell me what changed.")
                .font(.gram(20)).foregroundStyle(Color.muted).padding(.vertical, 20)
            }
            ForEach(
              recipes.filter {
                filter.isEmpty
                  || ($0.name + " " + $0.variant).localizedCaseInsensitiveContains(filter)
              }
            ) { recipe in
              NavigationLink {
                BatchPage(recipe: recipe) { updated in
                  if let i = recipes.firstIndex(where: { $0.id == updated.id }) {
                    recipes[i] = updated
                  }
                }
              } label: {
                HStack {
                  VStack(alignment: .leading, spacing: 7) {
                    if let date = recipe.date {
                      Text(date.formatted(.dateTime.month().day().hour().minute())).font(
                        .gramCaption
                      )
                      .foregroundStyle(Color.muted)
                    }
                    RecipeSummary(recipe: recipe)
                  }
                  Spacer()
                  Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.muted)
                }.padding(.vertical, 16).contentShape(Rectangle())
              }.buttonStyle(.plain)
              Divider()
            }
          }
        }.refreshable { await load() }
      }.padding(22).background(Color.paper).task { await load() }
        .sheet(item: $editing) { recipe in
          RecipeEditor(recipe: recipe, review: false) { updated in
            Task { await d.commit([], recipe: updated) }
          }
        }
    }.tint(.pencil).foregroundStyle(Color.ink)
  }
}

private struct BatchPage: View {
  @Environment(Diary.self) private var d
  @State var recipe: Recipe
  let updated: (Recipe) -> Void
  @State private var editing: Recipe?
  func save(_ revised: Recipe) async {
    guard revised.id == recipe.id else {
      await d.commit([], recipe: revised)
      return
    }
    guard !d.saving else { return }
    d.saving = true
    defer { d.saving = false }
    do {
      try await d.api.editRecipe(before: recipe, after: revised)
      recipe = revised
      updated(revised)
      d.notice = nil
      editing = nil
    } catch { d.notice = error.localizedDescription }
  }
  @State private var byFraction = false
  @State private var amount = ""
  var portion: Portion? {
    let parts = amount.replacingOccurrences(of: ",", with: ".").split(
      separator: "/", omittingEmptySubsequences: false)
    guard let first = Double(parts[0]), first > 0 else { return nil }
    if !byFraction {
      return parts.count == 1 && first <= 100000 ? Portion(batch: recipe, grams: first) : nil
    }
    let denominator = parts.count == 1 ? 1 : Double(parts[1]) ?? 0
    guard parts.count <= 2, denominator.isFinite, denominator >= first else { return nil }
    return Portion(batch: recipe, fraction: first / denominator)
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        RecipeSummary(recipe: recipe)
        if recipe.weight_g == nil {
          Text("Batch weight estimated from ingredients.").font(.gramNote).foregroundStyle(
            Color.muted)
        }
        Button {
          editing = recipe.remake()
        } label: {
          NotebookLabel(title: "Make a new batch", mark: .recipes)
        }
        .foregroundStyle(Color.pencil)
        Divider()
        Picker("Portion", selection: $byFraction) {
          Text("Grams").tag(false)
          Text("Fraction of batch").tag(true)
        }.pickerStyle(.segmented).onChange(of: byFraction) { amount = "" }
        TextField(byFraction ? "e.g. 1/4" : "Grams eaten", text: $amount)
          .keyboardType(byFraction ? .numbersAndPunctuation : .decimalPad)
          .font(.gramField).frame(height: 38)
        if let p = portion {
          Columns(
            first: number(p.weight) + " g", kcal: number(p.calories.rounded()),
            protein: number(p.protein) + "g")
          Action(title: d.saving ? "Saving…" : "Add to note") {
            let row = p.entry(at: d.entryDate())
            Task { await d.commit([row], portions: [row.id: p]) }
          }
          .buttonStyle(.plain).disabled(d.saving)
        }
        if let notice = d.notice { Text(notice).font(.gramNote).foregroundStyle(Color.rust) }
        Text("Ingredients").font(.pantry(24))
        ForEach(recipe.ingredients.indices, id: \.self) { i in
          let item = recipe.ingredients[i]
          IngredientRow(item: item)
          if let link = item.link {
            Link("View source", destination: link).font(.gramCaption).foregroundStyle(Color.pencil)
          }
          Divider()
        }
      }.padding(22)
    }.scrollDismissesKeyboard(.interactively).background(Color.paper)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .primaryAction) {
          Button("Edit") {
            d.notice = nil
            editing = recipe
          }
        }
      }.disabled(d.saving)
      .sheet(item: $editing) { batch in
        RecipeEditor(recipe: batch, review: false) { revised in Task { await save(revised) } }
      }
  }
}

struct RecipeEditor: View {
  @Environment(Diary.self) private var d
  @Environment(\.dismiss) private var dismiss
  @State var recipe: Recipe
  let review: Bool
  let save: (Recipe) -> Void
  private struct Selection: Identifiable {
    let id: Int
    let item: Ingredient
  }
  @State private var selected: Selection?
  @State private var checking = false
  @State private var checkNote: String?
  func check() async {
    checking = true
    defer { checking = false }
    do {
      let count = recipe.ingredients.filter(\.estimated).count
      recipe.ingredients = try await d.api.checkRecipe(recipe)
      let left = recipe.ingredients.filter(\.estimated).count
      checkNote = "Found sources for \(count - left) of \(count) estimates. Review before saving."
    } catch { checkNote = error.localizedDescription }
  }
  var body: some View {
    NavigationStack {
      Form {
        Section("Batch") {
          TextField("Recipe name", text: $recipe.name)
          TextField("Variation, e.g. full-fat cream cheese", text: $recipe.variant)
        }
        Section("Ingredients") {
          ForEach(recipe.ingredients.indices, id: \.self) { index in
            let ingredient = recipe.ingredients[index]
            Button {
              selected = Selection(id: index, item: ingredient)
            } label: {
              HStack {
                IngredientRow(item: ingredient)
                Image(systemName: "chevron.right").font(.caption)
              }
            }
          }.onDelete { recipe.ingredients.remove(atOffsets: $0) }
          Button {
            selected = Selection(id: recipe.ingredients.count, item: Ingredient())
          } label: {
            NotebookLabel(title: "Add ingredient", mark: .plus)
          }
        }
        if recipe.ingredients.contains(where: \.estimated) || checkNote != nil {
          Section {
            if recipe.ingredients.contains(where: \.estimated) {
              Button {
                Task { await check() }
              } label: {
                Label(
                  checking ? "Looking up labels…" : "Check estimates online", systemImage: "globe")
              }.disabled(!recipe.valid)
            }
            if let checkNote { Text(checkNote).font(.gramNote).foregroundStyle(Color.muted) }
          }
        }
        Section {
          HStack {
            Text("Finished weight")
            Spacer()
            TextField("Optional", value: $recipe.weight_g, format: .number).multilineTextAlignment(
              .trailing
            ).keyboardType(.decimalPad)
            Text("g").foregroundStyle(Color.muted)
          }
        } footer: {
          Text("Leave blank to use the sum of the ingredient weights.")
        }
        if recipe.valid { RecipeSummary(recipe: recipe) }
        if let error = d.notice { Text(error).foregroundStyle(Color.rust) }
      }.scrollContentBackground(.hidden).background(Color.paper).scrollDismissesKeyboard(
        .interactively
      )
      .navigationTitle(
        review ? "Review ingredients" : recipe.saved_at == nil ? "New batch" : "Edit recipe"
      ).navigationBarTitleDisplayMode(
        .inline
      )
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(review ? "Done" : "Save") { save(recipe) }.disabled(!recipe.valid)
        }
      }.disabled(d.saving || checking)
      .overlay(alignment: .top) {
        if checking {
          HStack {
            ProgressView()
            Text("Checking labels…").font(.gramLabel)
          }
          .padding(12).background(.regularMaterial, in: Capsule()).padding(.top, 8)
        }
      }
      .sheet(item: $selected) { selection in
        IngredientEditor(item: selection.item) { ingredient in
          if selection.id < recipe.ingredients.count {
            recipe.ingredients[selection.id] = ingredient
          } else {
            recipe.ingredients.append(ingredient)
          }
          checkNote = nil
          selected = nil
        }
      }
    }.tint(.pencil).interactiveDismissDisabled(d.saving || checking)
  }
}

private struct IngredientEditor: View {
  @Environment(Diary.self) private var d
  @Environment(\.dismiss) private var dismiss
  @State var item: Ingredient
  let save: (Ingredient) -> Void
  @State private var working = false
  @State private var error: String?
  func estimate() async {
    working = true
    defer { working = false }
    do {
      let query = Ingredient(name: item.name, grams: 100)
      let match = try await d.api.checkRecipe(Recipe(name: "Lookup", ingredients: [query])).first
      if let match, match.link != nil {
        item.basis_g = match.basis_g
        item.calories = match.calories
        item.protein_g = match.protein_g
        item.source = match.source
        error = nil
        return
      }
      guard item.calories == 0 && item.protein_g == 0 else {
        throw Problem("No matching label found. Kept the original numbers.")
      }
      let values = try await d.api.extract("100 grams of " + item.name, mode: "final")
      guard values.count == 1, let v = values.first, let kcal = v.calories, let protein = v.protein,
        let grams = v.grams, grams > 0
      else { throw Problem("Enter one ingredient at a time.") }
      item.basis_g = grams
      item.calories = kcal
      item.protein_g = protein
      item.source = "Estimated by Carry"
      error = nil
    } catch { self.error = error.localizedDescription }
  }
  var body: some View {
    NavigationStack {
      Form {
        Section("Ingredient") {
          TextField("Name and brand", text: $item.name)
          LabeledContent("Grams used") { amount($item.grams) }
        }
        Section {
          LabeledContent("Per (g)") { amount(label(\.basis_g)) }
          LabeledContent("Calories") { amount(label(\.calories)) }
          LabeledContent("Protein (g)") { amount(label(\.protein_g)) }
          if let link = item.link { Link(link.host() ?? "View source", destination: link) }
          Button(working ? "Checking labels…" : "Look up nutrition") { Task { await estimate() } }
            .disabled(item.name.isEmpty)
        } header: {
          Text("Nutrition label")
        } footer: {
          Text(
            error ?? (item.link == nil ? item.source : nil)
              ?? "Enter the serving weight and its nutrition, or look up a label.")
        }
      }.scrollContentBackground(.hidden).background(Color.paper)
        .navigationTitle("Ingredient").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") { save(item) }.disabled(!item.valid)
          }
        }.disabled(working)
    }.tint(.pencil)
  }
  func label(_ key: WritableKeyPath<Ingredient, Double>) -> Binding<Double> {
    Binding(
      get: { item[keyPath: key] },
      set: { value in
        if item[keyPath: key] != value { item.source = "Your label" }
        item[keyPath: key] = value
      })
  }
  func amount(_ value: Binding<Double>) -> some View {
    TextField("0", value: value, format: .number).multilineTextAlignment(.trailing).keyboardType(
      .decimalPad)
  }
}
