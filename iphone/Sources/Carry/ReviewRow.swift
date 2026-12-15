import SwiftUI

struct ReviewField: Hashable {
  let id: UUID
  let protein: Bool
}

struct ReviewAmount<Value: View>: View {
  let protein: Bool
  var active = false
  @ViewBuilder let value: () -> Value

  var body: some View {
    let color = protein ? Color.rust : Color.pencil
    VStack(spacing: 0) {
      value().font(.gramTotal).monospacedDigit()
      Text(protein ? "Protein (g)" : "Calories")
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .allowsHitTesting(false)
    }
    .lineLimit(1).minimumScaleFactor(0.72)
    .frame(maxWidth: .infinity, minHeight: 50)
    .foregroundStyle(color).tint(color)
    .background(color.opacity(active ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(color, lineWidth: active ? 2 : 0))
  }
}

struct ReviewRow: View {
  @Environment(Diary.self) private var d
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
    return ReviewAmount(protein: protein, active: active) {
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
      .focused(typing, equals: field).keyboardType(.decimalPad).multilineTextAlignment(.center)
      .accessibilityLabel(row.name + (protein ? " protein in grams" : " calories"))
      .onChange(of: active) { _, focused in
        if focused {
          input = ""
          original = value
          invalid = false
        }
      }
    }
    .frame(width: 78).contentShape(Rectangle())
    .onTapGesture { typing.wrappedValue = field }
  }
}
