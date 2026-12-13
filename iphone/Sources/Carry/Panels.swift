import SwiftUI

struct Action: View {
  let title: String
  let perform: () -> Void
  var body: some View {
    Button(action: perform) {
      Text(title).font(.headline).multilineTextAlignment(.center).foregroundStyle(.white).padding(
        .horizontal, 16
      ).padding(.vertical, 10).frame(maxWidth: .infinity).frame(
        minHeight: 53
      ).background(Color.pencil, in: Capsule())
    }
  }
}
struct PanelTitle: View {
  var name: String
  var close: () -> Void
  var body: some View {
    HStack {
      Text(name).font(written(30)).minimumScaleFactor(0.8).lineLimit(1)
      Spacer()
      Button(action: close) {
        NotebookIcon(mark: .close, size: 18).frame(width: 44, height: 44)
          .background(
            Color.ink.opacity(0.07), in: Circle())
      }.accessibilityLabel("Cancel")
    }
  }
}
extension View {
  func panel() -> some View {
    padding(.horizontal, 24).padding(.vertical, 24).frame(maxWidth: .infinity).background(
      Color.paper, in: UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30)
    ).background(alignment: .bottom) { Color.paper.frame(height: 32).ignoresSafeArea() }
  }
}
struct Editor: View {
  @Environment(Diary.self) private var d
  @State var entry: Entry
  @State private var confirm = false
  @FocusState private var focus: Bool
  var existing: Bool {
    d.index?.ids.contains(entry.id) == true || d.draft.contains { $0.id == entry.id }
  }
  var valid: Bool {
    !entry.name.trimmingCharacters(in: .whitespaces).isEmpty && entry.calories >= 0
      && entry.protein >= 0 && !d.saving
  }
  func field(_ label: String, _ color: Color, _ amount: Binding<Double>) -> some View {
    VStack(alignment: .leading) {
      Text(label).font(.footnote).foregroundStyle(color)
      TextField("0", value: amount, format: .number.precision(.fractionLength(0...1))).keyboardType(
        .decimalPad
      ).font(.title3).padding(.vertical, 6)
      Divider()
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      PanelTitle(name: existing ? "Edit entry" : "Add food") {
        d.edit = nil
        d.notice = nil
      }
      VStack(alignment: .leading) {
        Text("Food and portion").font(.footnote).foregroundStyle(Color.muted)
        TextField("e.g. Two eggs", text: $entry.name).font(.title3).focused($focus).padding(
          .vertical, 6)
        Divider()
      }
      HStack(spacing: 20) {
        field("Calories (kcal)", .pencil, $entry.calories)
        field("Protein (g)", .rust, $entry.protein)
      }
      if let notice = d.notice { Text(notice).font(.footnote).foregroundStyle(Color.rust) }
      Action(title: d.saving ? "Saving…" : existing ? "Save changes" : "Add to note") {
        Task { await d.applyEdit(entry, delete: false) }
      }.disabled(!valid).opacity(valid ? 1 : 0.55)
      if existing {
        Button("Delete entry", role: .destructive) { confirm = true }.foregroundStyle(Color.rust)
          .frame(maxWidth: .infinity).font(.subheadline).confirmationDialog(
            "Remove entry?", isPresented: $confirm
          ) {
            Button("Delete entry", role: .destructive) {
              Task { await d.applyEdit(entry, delete: true) }
            }
          }
      }
    }.panel().disabled(d.saving).onAppear { if !existing { focus = true } }
  }
}
struct VoicePanel: View {
  @Environment(Diary.self) private var d
  @State private var editingRecipe: Recipe?
  @State private var correction: String?
  @FocusState private var typing: ReviewField?
  @State private var invalid = false
  var saveTitle: String {
    if d.saving { return "Saving…" }
    if d.draft.isEmpty { return "Save recipe" }
    let action = d.batch == nil ? "Add to note" : "Save recipe & log"
    return "\(action) · \(number(sum(d.draft))) kcal"
  }
  var title: String {
    switch d.stage {
    case .preparing: return "Preparing speech…"
    case .listening: return "Listening…"
    case .checking: return d.recipeMode ? "Checking recipe…" : "Checking portions…"
    case .review: return d.batch != nil ? "Check your batch" : "Check estimates"
    default: return "Describe your meal"
    }
  }
  var body: some View {
    @Bindable var d = d
    VStack(spacing: 10) {
      PanelTitle(name: title) {
        d.dismiss()
        d.notice = nil
      }
      if d.stage == .failed {
        TextField("Describe your meal", text: $d.text, axis: .vertical).lineLimit(1...4).padding(12)
          .background(Color.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
      } else if d.stage == .preparing {
        ProgressView().padding()
        Text("English dictation runs on your iPhone. The first use may need a download.").font(
          .subheadline
        ).foregroundStyle(Color.muted)
      } else if d.stage != .review {
        Text(
          d.text.isEmpty
            ? (d.recipeMode
              ? "Name your dish and its ingredients, or tell me what changed…"
              : "Tell me what you ate or made…") : d.text
        ).font(written(21)).italic()
          .lineLimit(4).truncationMode(.head).frame(
            maxWidth: .infinity, minHeight: 64, alignment: .leading)
        PencilLine(transcript: d.text, checking: d.stage == .checking, role: .listening)
          .frame(height: 90)
      } else if typing == nil {
        PencilLine(role: d.batch == nil ? .review : .chef, corrected: correction != nil)
          .frame(height: 82)
      }
      if d.stage == .review, typing == nil, let batch = d.batch {
        Button {
          editingRecipe = batch
        } label: {
          HStack {
            RecipeSummary(recipe: batch)
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Color.pencil)
          }.padding(14).background(
            Color.pencil.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        }
        Text(
          d.draft.isEmpty
            ? "Tap to review ingredients. Nothing will be logged as eaten."
            : "Only the portions below go in your diary."
        )
        .font(.footnote).foregroundStyle(Color.muted)
      }
      if !d.draft.isEmpty {
        let review = d.stage == .review
        VStack(spacing: 0) {
          if review { Labels() }
          ScrollViewReader { proxy in
            ScrollView {
              VStack(spacing: 0) {
                ForEach(d.draft) { row in
                  if review {
                    ReviewRow(row: row, correction: $correction, invalid: $invalid, typing: $typing)
                      .id(row.id)
                  } else {
                    HStack {
                      Text(row.name).lineLimit(1)
                      Spacer()
                      NotebookIcon(mark: .pencil).foregroundStyle(Color.pencil)
                    }.frame(height: 39)
                  }
                  Divider()
                }
              }
            }
            .frame(
              height: min(
                review ? (typing != nil ? 126 : d.batch == nil ? 252 : 126) : 120,
                CGFloat(d.draft.count) * (review ? 63 : 40))
            )
            .onChange(of: typing) { _, field in
              if let field { proxy.scrollTo(field.id, anchor: .center) } else { invalid = false }
            }
            .onChange(of: d.draft.count) { _, _ in
              if !review { proxy.scrollTo(d.draft.last?.id, anchor: .bottom) }
            }
          }
        }
      }
      if let notice = d.notice { Text(notice).font(.footnote).foregroundStyle(Color.rust) }
      switch d.stage {
      case .listening: Action(title: "Finish & review") { Task { await d.finish() } }
      case .failed: Action(title: "Check again") { Task { await d.finish() } }
      case .review:
        if !d.draft.isEmpty || d.batch != nil {
          if invalid {
            Text("Enter a positive number or zero.").font(.footnote).foregroundStyle(Color.rust)
          } else if let correction {
            Text(correction).font(written(16)).italic().lineLimit(2).foregroundStyle(Color.pencil)
          } else if d.batch == nil {
            Text("\(number(sum(d.draft, true)))g protein · Tap a name or number to edit").font(
              .footnote
            )
            .foregroundStyle(Color.muted)
          }
          Action(title: saveTitle) {
            typing = nil
            Task { await d.commit(d.draft, recipe: d.batch) }
          }.disabled(invalid).opacity(invalid ? 0.55 : 1)
        }
        Button("Revise transcript") {
          correction = nil
          invalid = false
          d.stage = .failed
        }.font(.subheadline).foregroundStyle(
          Color.pencil
        ).frame(minHeight: 36)
      default: EmptyView()
      }
      if d.stage == .listening {
        Text(
          Diagnostics.audio && !d.api.demo
            ? "Audio & text saved for diagnostics" : "Only text leaves your phone"
        ).font(.footnote).foregroundStyle(Color.muted)
      }
    }.panel().disabled(d.saving)
      .toolbar {
        ToolbarItemGroup(placement: .keyboard) {
          if typing != nil {
            Spacer()
            Button("Done") { typing = nil }
          }
        }
      }
      .onChange(of: d.edit?.id) { _, id in
        if id != nil {
          correction = nil
          invalid = false
        }
      }
      .sheet(item: $editingRecipe) { recipe in
        RecipeEditor(recipe: recipe, review: true) { updated in
          correction = nil
          d.reviseBatch(updated)
          editingRecipe = nil
        }
      }
  }
}
