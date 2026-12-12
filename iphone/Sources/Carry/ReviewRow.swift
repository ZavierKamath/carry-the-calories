import SwiftUI

struct ReviewField: Hashable {
  let id: UUID
  let protein: Bool
}

struct ReviewRow: View {
  @EnvironmentObject private var d: Diary
  let row: Entry
  @Binding var correction: String?
  @Binding var invalid: Bool
  let typing: FocusState<ReviewField?>.Binding
  @State private var input = ""
  @State private var original = 0.0

  var body: some View {
    HStack(spacing: 6) {
      Button {
        typing.wrappedValue = nil
        d.edit = row
      } label: {
        HStack(spacing: 4) {
          NotebookIcon(mark: .pencil, size: 16).foregroundStyle(Color.muted)
          FoodName(row: row)
        }.frame(height: 60).contentShape(Rectangle())
      }
      amount(false)
      amount(true)
    }.lineLimit(1).minimumScaleFactor(0.76).frame(height: 62)
  }

  private func amount(_ protein: Bool) -> some View {
    let field = ReviewField(id: row.id, protein: protein)
    let active = typing.wrappedValue == field
    let value = protein ? row.protein : row.calories
    let unit = protein ? "g" : " kcal"
    let color = protein ? Color.rust : Color.pencil
    return HStack(spacing: 1) {
      TextField(
        number(value),
        text: Binding(
          get: { active ? input : number(value) },
          set: { text in
            guard typing.wrappedValue == field else { return }
            input = text
            guard let amount = Double(text.replacingOccurrences(of: ",", with: ".")),
              amount.isFinite, amount >= 0, amount <= 100000
            else {
              invalid = true
              return
            }
            invalid = false
            d.correct(row.id, field: protein ? \.protein : \.calories, to: amount)
            correction =
              amount == original
              ? nil : "\(row.name) · \(number(original)) → \(number(amount))\(unit)"
          })
      )
      .focused(typing, equals: field).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
      .accessibilityLabel(row.name + (protein ? " protein in grams" : " calories"))
      .onChange(of: active) { _, focused in
        if focused {
          input = ""
          original = value
          invalid = false
        }
      }
      if protein { Text("g") }
    }.monospacedDigit().frame(width: protein ? 72 : 66).frame(height: 44)
      .foregroundStyle(color).background(active ? Color.yellow.opacity(0.18) : .clear)
      .overlay(alignment: .bottom) { color.opacity(0.65).frame(height: active ? 2 : 0.7) }
  }
}
