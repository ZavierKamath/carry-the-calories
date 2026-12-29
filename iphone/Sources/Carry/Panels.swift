import PhotosUI
import SwiftUI

struct Action: View {
  let title: String
  let perform: () -> Void
  var body: some View {
    Button(action: perform) {
      Text(title).font(.gramAction).multilineTextAlignment(.center).foregroundStyle(Color.paper)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 53).background(Color.pencil, in: Capsule())
    }
  }
}
struct PanelTitle: View {
  var name: String
  var notebook = false
  var corrected = false
  var role = GramRole.review
  var close: () -> Void
  var body: some View {
    HStack {
      if notebook {
        PencilLine(role: role, corrected: corrected, compactReview: true)
          .frame(height: 58)
          .overlay(alignment: .leading) {
            Text(name).font(.pantry(26)).minimumScaleFactor(0.6).lineLimit(1)
              .padding(.trailing, 66).padding(.bottom, 8)
          }
      } else {
        Text(name).font(.pantry(32)).minimumScaleFactor(0.8).lineLimit(1)
        Spacer()
      }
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
      Text(label).font(.gramNote).foregroundStyle(color)
      TextField("0", value: amount, format: .number.precision(.fractionLength(0...1))).keyboardType(
        .decimalPad
      ).font(.gramField).padding(.vertical, 6)
      Divider()
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      PanelTitle(name: existing ? "Edit entry" : "Add food") {
        d.edit = nil
        d.notice = nil
      }
      if let photos = d.prints[entry.id] {
        ScrollView(.horizontal) {
          HStack(spacing: 14) {
            ForEach(photos, id: \.self) { SavedPrint(id: $0, height: 170) }
          }.padding(.horizontal, 6)
        }.scrollIndicators(.hidden).scrollClipDisabled()
      }
      VStack(alignment: .leading) {
        Text("Food and portion").font(.gramNote).foregroundStyle(Color.muted)
        TextField("e.g. Two eggs", text: $entry.name).font(.gramField).focused($focus).padding(
          .vertical, 6)
        Divider()
      }
      HStack(spacing: 20) {
        field("Calories (kcal)", .pencil, $entry.calories)
        field("Protein (g)", .rust, $entry.protein)
      }
      if let notice = d.notice { Text(notice).font(.gramNote).foregroundStyle(Color.rust) }
      Action(title: d.saving ? "Saving…" : existing ? "Save changes" : "Add to note") {
        Task { await d.applyEdit(entry, delete: false) }
      }.disabled(!valid).opacity(valid ? 1 : 0.55)
      if existing {
        Button("Delete entry", role: .destructive) { confirm = true }.foregroundStyle(Color.rust)
          .frame(maxWidth: .infinity).font(.gramLabel).confirmationDialog(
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
private struct VoiceChanges: View {
  let review: VoiceReview

  var content: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let answer = review.answer { Text(answer).font(.gramField) }
      ForEach(review.lines.indices, id: \.self) { index in
        let lines = review.lines[index].components(separatedBy: "\n")
        ForEach(lines.indices, id: \.self) { part in
          if let item = ReviewNutrition(lines[part]) {
            VStack(alignment: .leading, spacing: 5) {
              Text(item.title)
              HStack(spacing: 8) {
                ReviewAmount(protein: false) { Text(item.calories) }
                ReviewAmount(protein: true) { Text(item.protein) }
              }
            }
          } else {
            Text(lines[part]).monospacedDigit()
          }
        }
        Divider()
      }
      if let question = review.question {
        Text(question).font(.gramField).foregroundStyle(Color.pencil)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
      .textSelection(.enabled)
  }

  var body: some View {
    ViewThatFits(in: .vertical) {
      content.fixedSize(horizontal: false, vertical: true)
      ScrollView { content }
    }.frame(maxHeight: 360)
  }
}

private struct VoiceActions: View {
  @Environment(Diary.self) private var d
  let review: VoiceReview
  @State private var confirm = false

  var body: some View {
    if let id = review.id {
      Action(title: d.saving ? "Saving…" : review.destructive ? "Save changes…" : "Save changes") {
        if review.destructive { confirm = true } else { Task { await d.applyVoice(id: id) } }
      }.confirmationDialog("Save these changes?", isPresented: $confirm, titleVisibility: .visible)
      {
        Button("Save changes", role: .destructive) {
          Task { await d.applyVoice(id: id, confirmed: true) }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Check the entries and dates before saving the whole change.")
      }
    }
    Button {
      d.followUp()
    } label: {
      Label(review.question == nil ? "Follow up" : "Reply", systemImage: "mic")
        .font(.gramAction).foregroundStyle(Color.pencil).frame(minHeight: 44)
    }
  }
}

private struct FollowUp: View {
  @Environment(Diary.self) private var d

  var body: some View {
    @Bindable var d = d
    if let question = d.voice?.question {
      ScrollView {
        Text(question).frame(maxWidth: .infinity, alignment: .leading)
      }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 100)
    }
    TextField("Type a reply or correction", text: $d.text, axis: .vertical)
      .lineLimit(1...4).padding(12)
      .background(Color.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    if let notice = d.notice { Text(notice).font(.gramNote).foregroundStyle(Color.rust) }
    if d.text.isEmpty {
      Action(title: "Dictate reply") { Task { await d.dictateFollowUp() } }
    } else {
      Action(title: "Review again") { Task { await d.finish() } }
        .disabled(d.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    Button("Back to review") { d.cancelFollowUp() }
      .font(.gramLabel).foregroundStyle(Color.pencil).frame(minHeight: 44)
  }
}

struct VoicePanel: View {
  @Environment(Diary.self) private var d
  @State private var editingRecipe: Recipe?
  @State private var chosen: [PhotosPickerItem] = []
  @State private var correction: String?
  @FocusState private var typing: ReviewField?
  @State private var invalid = false
  var saveTitle: String {
    if d.saving { return "Saving…" }
    if d.draft.isEmpty { return "Save recipe" }
    if d.batch == nil { return "Add to note" }
    return "Save recipe & log · \(number(sum(d.draft))) kcal"
  }
  var title: String {
    switch d.stage {
    case .preparing: return "Preparing speech…"
    case .listening: return "Listening…"
    case .checking: return d.recipeMode ? "Checking recipe…" : "Checking portions…"
    case .followUp: return d.voice?.question == nil ? "Follow up" : "Your reply"
    case .review:
      if let voice = d.voice {
        if voice.id != nil { return "Review changes" }
        return voice.question == nil ? "Your answer" : "One question"
      }
      return d.batch != nil ? "Check your batch" : "Check estimates"
    default: return "Describe your meal"
    }
  }
  private var prompt: String {
    if d.followingUp { return "Tell me what to change…" }
    if d.recipeMode { return "Name your dish and its ingredients, or tell me what changed…" }
    if d.camera != nil { return "Tell me what you're eating…" }
    return "Tell me what you ate, ask a question or change an entry…"
  }
  private var privacy: String {
    if !d.snaps.isEmpty { return "Photos go to AI and stay in your diary" }
    return Diagnostics.audio && !d.api.demo
      ? "Audio & text saved for diagnostics" : "Only text leaves your phone"
  }
  var body: some View {
    @Bindable var d = d
    let shooting = d.camera != nil
    let notebook = d.stage == .review && d.voice == nil && d.batch == nil
    VStack(spacing: 10) {
      PanelTitle(
        name: title, notebook: shooting || (notebook && typing == nil),
        corrected: correction != nil, role: shooting ? .listening : .review
      ) {
        d.dismiss()
        d.notice = nil
      }
      if d.stage == .followUp {
        FollowUp()
      } else if d.stage == .review, let voice = d.voice {
        VoiceChanges(review: voice)
      } else if d.stage == .failed {
        TextField("Describe your meal", text: $d.text, axis: .vertical).lineLimit(1...4).padding(12)
          .background(Color.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
      } else if d.stage == .preparing {
        ProgressView().padding()
        Text("English dictation runs on your iPhone. The first use may need a download.").font(
          .gramLabel
        ).foregroundStyle(Color.muted)
      } else if shooting {
        // A fixed height, so the picture above never jumps while you aim.
        ScrollView {
          SpokenText(text: d.text.isEmpty ? prompt : d.text, snaps: d.snaps).font(.gram(20))
            .frame(maxWidth: .infinity, alignment: .leading)
        }.defaultScrollAnchor(d.text.isEmpty ? .top : .bottom).scrollIndicators(.hidden)
          .frame(height: 78)
        if d.draft.isEmpty {
          Text("Tap the picture or press a volume button to take a photo, or choose one you already have.")
            .font(.gramLabel).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).frame(height: 120)
        }
      } else if d.stage != .review {
        SpokenText(text: d.text.isEmpty ? prompt : d.text, snaps: d.snaps).font(.gram(22))
          .lineLimit(4).truncationMode(.head).frame(
            maxWidth: .infinity, minHeight: 64, alignment: .leading)
        PencilLine(transcript: d.text, checking: d.stage == .checking, role: .listening)
          .frame(height: 90)
        // The camera view has its own button.
        if d.canAttach {
          Button {
            d.choosePhotos()
          } label: {
            HStack(spacing: 6) {
              LibraryIcon()
              Text("Choose from your photos")
            }.font(.gramLabel).foregroundStyle(Color.pencil).frame(minHeight: 44)
          }.disabled(d.photoRoom == 0).opacity(d.photoRoom == 0 ? 0.4 : 1)
        }
      } else if typing == nil && !notebook {
        PencilLine(role: .chef, corrected: correction != nil)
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
        .font(.gramNote).foregroundStyle(Color.muted)
      }
      if !d.draft.isEmpty, !d.followingUp {
        let review = d.stage == .review
        let rowHeight: CGFloat = notebook ? 51 : review ? 63 : 40
        let visibleRows = typing != nil || d.batch != nil ? 2 : review ? 5 : 3
        VStack(spacing: 0) {
          if notebook { Labels() }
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
                      NotebookIcon(mark: d.seen.contains(row.id) ? .camera : .pencil)
                        .foregroundStyle(Color.pencil)
                    }.frame(height: 39)
                  }
                  Divider()
                }
              }
            }
            .frame(
              maxHeight: rowHeight * CGFloat(min(visibleRows, d.draft.count))
            )
            .frame(height: shooting ? rowHeight * 3 : nil, alignment: .top)
            .onChange(of: typing) { _, field in
              if let field { proxy.scrollTo(field.id, anchor: .center) } else { invalid = false }
            }
            .onChange(of: d.draft.count) { _, _ in
              if !review { proxy.scrollTo(d.draft.last?.id, anchor: .bottom) }
            }
          }
          if notebook { ReviewTotal(entries: d.draft) }
        }
      }
      if d.stage != .followUp, let notice = d.notice {
        Text(notice).font(.gramNote).foregroundStyle(Color.rust)
      }
      switch d.stage {
      case .listening: Action(title: "Finish & review") { Task { await d.finish() } }
      case .failed: Action(title: "Check again") { Task { await d.finish() } }
      case .review:
        if let voice = d.voice {
          VoiceActions(review: voice)
        } else if !d.draft.isEmpty || d.batch != nil {
          if invalid {
            Text("Enter a positive number or zero.").font(.gramNote).foregroundStyle(Color.rust)
          } else if let correction {
            Text(correction).font(.gramLabel).lineLimit(2).foregroundStyle(Color.pencil)
          } else if notebook && typing == nil {
            HStack(spacing: 5) {
              NotebookIcon(mark: .pencil, size: 16)
              Text(
                d.draft.contains { $0.name.contains(" · ~") }
                  ? "~ is a guess · tap a number to edit" : "Tap a number to edit"
              ).font(.gramNote)
            }.foregroundStyle(Color.muted)
          }
          Action(title: saveTitle) {
            typing = nil
            Task { await d.commitDraft() }
          }.disabled(invalid).opacity(invalid ? 0.55 : 1)
        }
        if d.voice == nil {
          HStack(spacing: 24) {
            Button("Revise transcript") {
              typing = nil
              correction = nil
              invalid = false
              d.stage = .failed
            }
            if d.context != nil {
              Button {
                typing = nil
                correction = nil
                invalid = false
                d.followUp()
              } label: {
                Label("Follow up", systemImage: "mic")
              }
            }
          }.font(.gramLabel).foregroundStyle(Color.pencil).frame(minHeight: 44)
        }
      default: EmptyView()
      }
      if d.stage == .listening {
        Text(privacy).font(.gramNote).foregroundStyle(Color.muted)
      }
    }.panel().disabled(d.saving)
      .photosPicker(
        isPresented: $d.choosing, selection: $chosen, maxSelectionCount: max(1, d.photoRoom),
        selectionBehavior: .ordered, matching: .images
      )
      .onChange(of: chosen) { _, items in
        guard !items.isEmpty else { return }
        chosen = []
        d.attach(
          items.map { item in
            { (try? await item.loadTransferable(type: Data.self)).flatMap(LibraryPhoto.jpeg) }
          })
      }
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
