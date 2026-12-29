import AppIntents
import SwiftUI

func sum(_ items: [Entry], _ protein: Bool = false) -> Double {
  items.reduce(0) { $0 + (protein ? $1.protein : $1.calories) }
}

@main struct CarryApp: App {
  @State private var diary: Diary
  init() {
    let diary = Diary()
    _diary = State(initialValue: diary)
    AppDependencyManager.shared.add(dependency: diary)
    CarryShortcuts.updateAppShortcutParameters()
  }
  var body: some Scene {
    WindowGroup { Notebook().environment(diary).font(.gramBody) }
  }
}
struct Columns: View {
  let first: String
  let kcal: String
  let protein: String
  var reveal: Double? = nil
  var body: some View {
    HStack(spacing: 6) {
      Text(first).frame(maxWidth: .infinity, alignment: .leading).modifier(InkSweep(delay: reveal))
      Text(kcal).foregroundStyle(Color.pencil).frame(width: 66, alignment: .trailing)
        .modifier(NumberPop(delay: reveal, beat: 0.32))
      Text(protein).foregroundStyle(Color.rust).frame(width: 72, alignment: .trailing)
        .modifier(NumberPop(delay: reveal, beat: 0.45))
    }.lineLimit(1).minimumScaleFactor(0.76).monospacedDigit().contentShape(Rectangle())
  }
}
struct Labels: View {
  var name = "FOOD"
  var body: some View {
    Columns(first: name, kcal: "KCAL", protein: "PROTEIN").font(
      .system(size: 11, weight: .semibold)
    ).tracking(1.05).foregroundStyle(Color.muted).frame(height: 35)
    Divider().overlay(Color.muted.opacity(0.5))
  }
}
struct Notebook: View {
  @State private var showShortcuts = false
  @State private var showSettings = false
  @AppStorage("appearance") private var appearance = Appearance.system
  @AppStorage("sawIntroduction") private var sawIntro = false
  @State private var replay = false
  @State private var gram = GramMotion()
  @State private var away = false
  @State private var tourPage: Int?
  private var welcoming: Bool { (!d.api.demo && (!sawIntro || replay)) || tourPage != nil }
  @Environment(Diary.self) private var d
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.scenePhase) var phase
  @State private var showSyncNotice = false
  private var gramCovered: Bool {
    welcoming || showSettings || d.showingBook || d.edit != nil || d.stage != .idle
  }
  private var needsSyncRetry: Bool { phase == .active && d.syncNotice != nil }
  private var visibleNotice: String? {
    d.notice ?? (needsSyncRetry && showSyncNotice ? d.syncNotice : nil)
  }
  var body: some View {
    @Bindable var d = d
    ZStack(alignment: .bottom) {
      Color.paper.ignoresSafeArea()
      VStack(spacing: 0) {
        header
        if d.past { History() } else { page }
        if let notice = visibleNotice, d.stage == .idle, d.edit == nil {
          Button {
            d.notice = nil
            Task { await d.refresh() }
          } label: {
            Label(notice, systemImage: "arrow.clockwise").font(.gramNote).foregroundStyle(
              Color.rust)
          }.padding(.vertical, 6)
        }
        navigation
      }.padding(.horizontal, 21).disabled(
        d.saving || d.stage != .idle || d.edit != nil || welcoming
      )
      .accessibilityHidden(welcoming)
      if let confirmation = d.confirmation {
        Label(confirmation, systemImage: "checkmark.circle.fill").font(.gramLabel)
          .foregroundStyle(Color.paper).padding(.horizontal, 18).padding(.vertical, 12)
          .background(Color.ink, in: Capsule()).padding(.bottom, 108).transition(
            .scale.combined(with: .opacity))
      }
      if d.stage != .idle {
        Color.panelShade.ignoresSafeArea()
        VStack(spacing: 0) {
          ZStack {
            Color.clear
            if let camera = d.camera {
              // Runs under the panel's rounded corners.
              Viewfinder(camera: camera).padding(.bottom, -30).transition(.opacity)
            } else if !d.snaps.isEmpty, d.edit == nil {
              ViewThatFits(in: .vertical) {
                Prints(snaps: d.snaps, height: 120).padding(.bottom, 18).padding(.top, 10)
                Color.clear
              }.frame(maxHeight: .infinity, alignment: .bottom).allowsHitTesting(false)
            }
          }
          VoicePanel().layoutPriority(1)
        }.transition(.move(edge: .bottom))
      }
      if let entry = d.edit {
        Color.panelShade.ignoresSafeArea()
        Editor(entry: entry).id(entry.id).transition(.move(edge: .bottom))
      }
      if welcoming {
        Welcome(page: tourPage ?? 0) {
          withAnimation(.easeOut(duration: 0.38)) {
            sawIntro = true
            replay = false
          }
          gram.begin(.arrive)
          d.api.event("intro.finished")
        }.id(tourPage).transition(.opacity).zIndex(2)
      }
    }.foregroundStyle(Color.ink).tint(.pencil).buttonStyle(.plain)
      .animation(.easeOut(duration: 0.25), value: d.stage).animation(
        .easeOut(duration: 0.22), value: d.edit?.id
      )
      .preferredColorScheme(appearance.colorScheme)
      .sheet(isPresented: $d.showingBook) { RecipeBook() }
      .sheet(isPresented: $showSettings) {
        Preferences(appearance: $appearance) {
          showSettings = false
          replay = true
        }
        // A presented sheet can keep the old override when the preference returns to nil.
        .preferredColorScheme(colorScheme)
      }
      .sensoryFeedback(.success, trigger: d.freshEntries) { _, ids in !ids.isEmpty }
      .animation(.spring(duration: 0.35), value: d.confirmation)
      .task {
        if Showcase.gram {
          await Showcase.tour { stop in
            d.showingBook = stop == .recipes
            showSettings = stop == .settings
            tourPage = if case .intro(let page) = stop { page } else { nil }
            if stop == .home { gram.begin(.arrive) }
          }
        } else if d.api.demo { await d.showcase() } else { d.api.event("app.opened") }
      }
      .onAppear {
        gram.awake = !gramCovered
        gram.appear(GramLife(opening: GramVisits.greeting(), fidget: .pencil, sleep: .late))
      }
      .onChange(of: gramCovered) { _, covered in gram.awake = !covered }
      .onChange(of: d.stage) { _, stage in if stage != .idle { gram.skipOpening() } }
      .onChange(of: phase) { _, phase in
        if phase == .background {
          away = true
          GramVisits.stamp()
        } else if phase == .active, away {
          away = false
          if !welcoming { gram.begin(GramVisits.greeting()) }
          if d.stage != .idle { gram.skipOpening() }
        }
      }
      .onChange(of: d.past) { _, past in d.api.event(past ? "history.opened" : "note.opened") }
      .onChange(of: d.showingBook) { _, open in if open { d.api.event("recipes.opened") } }
      .task(id: needsSyncRetry) {
        // Give each foreground session one silent retry before moving the Total line.
        showSyncNotice = false
        guard !d.api.demo else { return }
        var delay = 2
        while needsSyncRetry {
          do { try await Task.sleep(for: .seconds(delay)) } catch { return }
          guard !d.loading else { continue }
          await d.refresh()
          guard !Task.isCancelled else { return }
          showSyncNotice = needsSyncRetry
          delay = min(delay * 2, 30)
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: .mealLogged)) { notification in
        if !d.api.demo {
          if let ids = notification.object as? [UUID] { d.celebrate(ids) }
          Task { await d.refresh() }
        }
      }
      .task(id: phase) {
        guard phase == .active else { return }
        while !Task.isCancelled {
          d.rollDay()
          let next = Calendar.current.nextDiaryDay(after: Date())
          do { try await Task.sleep(for: .seconds(max(0.1, next.timeIntervalSinceNow))) } catch {
            return
          }
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
      ) { _ in
        d.rollDay()
      }
      // The intent can arrive before the notebook first appears or becomes active.
      .onChange(of: phase == .active && d.dictationRequested, initial: true) { _, requested in
        guard requested else { return }
        d.dictationRequested = false
        guard !welcoming, !d.api.demo, !d.showingBook, d.edit == nil, !d.saving, d.stage == .idle
        else { return }
        showSettings = false
        showShortcuts = false
        d.rollDay()
        d.select(d.date(0))
        Task { await d.begin() }
      }
      .onChange(of: phase, initial: true) { old, new in
        if old != new && new == .background {
          d.dictationRequested = false
          if [.preparing, .listening].contains(d.stage) { d.dismiss() }
        }
        if new == .active && !d.api.demo && d.stage == .idle {
          Task { await d.refresh() }
        }
      }
  }
  var header: some View {
    @Bindable var d = d
    return VStack(alignment: .leading, spacing: -5) {
      HStack(spacing: 0) {
        if !d.today && !d.past {
          Button {
            d.past = true
          } label: {
            NotebookLabel(title: "Past", mark: .back).foregroundStyle(Color.pencil)
              .frame(minHeight: 44)
          }
        } else if d.past {
          Menu {
            Picker("Period", selection: $d.period) {
              ForEach([7, 14, 30], id: \.self) { Text("Last \($0) days").tag($0) }
            }
          } label: {
            HStack(spacing: 5) {
              Text("Last \(d.period) days")
              Image(systemName: "chevron.down").font(.caption2)
            }.font(.gramLabel).foregroundStyle(Color.muted).frame(minHeight: 44)
          }.accessibilityLabel("History period, \(d.period) days")
        } else {
          Text(d.day.formatted(.dateTime.weekday(.abbreviated).month(.wide).day()))
            .font(.gramLabel).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.75)
        }
        Spacer(minLength: 100)
        Button {
          showSettings = true
        } label: {
          NotebookIcon(mark: .settings, size: 20).foregroundStyle(Color.muted)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("Settings and introduction").padding(.trailing, -10)
      }.padding(.vertical, -5)
      Text(
        d.past ? "Past" : d.today ? "Today" : d.day.formatted(.dateTime.month(.abbreviated).day())
      )
      .font(.pantry(d.today || d.past ? 50 : 39)).lineLimit(1)
      .minimumScaleFactor(0.66).padding(.trailing, 134)
    }.padding(.bottom, 20)
      .background {
        PencilLine(
          saved: !d.past && d.on(d.day).contains { d.freshEntries.contains($0.id) },
          role: !d.past && d.on(d.day).isEmpty ? .chef : .idle, hideGram: d.stage != .idle,
          motion: gram
        ).padding(.trailing, 34)
      }
  }
  var page: some View {
    let items = d.on(d.day)
    return VStack(spacing: 0) {
      Labels()
      ScrollViewReader { proxy in
        GeometryReader { viewport in
          ScrollView {
            VStack(spacing: 0) {
              ForEach(items) { row in
                Button {
                  d.edit = row
                } label: {
                  FoodRow(
                    row: row, photo: d.prints[row.id]?.first,
                    reveal: d.freshEntries.firstIndex(of: row.id).map {
                      0.32 + 0.09 * Double(min($0, 8))
                    }
                  )
                  .background {
                    if d.freshEntries.contains(row.id) {
                      Color.highlighter.opacity(0.23).padding(.vertical, 4).rotationEffect(
                        .degrees(-0.4))
                    }
                  }
                }.id(row.id)
                Divider().overlay(Color.rule.opacity(0.6))
              }
              if items.isEmpty {
                Text(d.loading ? "Opening your note…" : "Say what you ate, and snap it if you like.").font(
                  .gramBody
                ).foregroundStyle(Color.muted).multilineTextAlignment(.center).frame(height: 104)
              }
            }.frame(minHeight: viewport.size.height, alignment: .top)
          }.refreshable { await d.refresh() }.scrollIndicators(.hidden)
            .task(id: items.last?.id) {
              guard let last = items.last, d.freshEntries.contains(last.id) else { return }
              // Wait for the editor to move out and the new rows to acquire their final frames.
              do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
              withAnimation(.easeOut(duration: 0.24)) {
                proxy.scrollTo(last.id, anchor: .bottom)
              }
            }
        }
      }
      Color.ink.opacity(0.65).frame(height: 1)
      HStack(spacing: 6) {
        Text("Total").font(.pantry(27))
        Spacer()
        Text(number(sum(items))).foregroundStyle(Color.pencil).frame(
          minWidth: 66, alignment: .trailing)
        Text(number(sum(items, true)) + "g").foregroundStyle(Color.rust).frame(
          minWidth: 72, alignment: .trailing)
      }.font(.gramTotal).monospacedDigit().lineLimit(1)
        .minimumScaleFactor(0.7).frame(height: 54)
      if !d.undoable.isEmpty && d.undoable.allSatisfy({ items.contains($0) }) {
        HStack {
          NotebookLabel(
            title: "Added \(d.undoable.count) " + (d.undoable.count == 1 ? "entry" : "entries"),
            mark: .check)
          Spacer()
          Button("Undo") { Task { await d.undoAdditions() } }
            .foregroundStyle(Color.pencil).frame(width: 64, height: 44).contentShape(Rectangle())
            .accessibilityHint("Removes only the added food entries, not saved recipes.")
        }.font(.gramLabel)
      } else {
        HStack {
          Button {
            d.edit = Entry(datetime: d.entryDate(), name: "", calories: 0, protein: 0)
          } label: {
            NotebookLabel(title: "Add manually", mark: .pencil).foregroundStyle(Color.muted)
              .frame(
                height: 44)
          }
          Spacer()
          Button {
            d.notice = nil
            d.showingBook = true
          } label: {
            NotebookLabel(title: "Recipes", mark: .recipes).foregroundStyle(Color.pencil).frame(
              height: 44)
          }
        }.font(.gramLabel)
      }
    }
  }
  func tab(_ title: String, _ icon: NotebookIcon.Mark, _ active: Bool, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      VStack(spacing: 5) {
        NotebookIcon(mark: icon, size: 25)
        Text(title).font(.gramTab)
      }.foregroundStyle(active ? Color.pencil : Color.muted).frame(width: 60, height: 65)
        .contentShape(Rectangle())
    }
  }
  var navigation: some View {
    HStack(spacing: 10) {
      tab("Today", .page, !d.selectingPast) { d.select(d.date(0)) }
      Button {
        Task { await d.begin() }
      } label: {
        NotebookLabel(title: "Say & snap", mark: .mic).font(.gramAction).lineLimit(1)
          .minimumScaleFactor(0.78).foregroundStyle(Color.paper)
          .frame(maxWidth: .infinity).frame(height: 56)
          .background(Color.pencil, in: Capsule())
          .shadow(color: Color.pencil.opacity(0.22), radius: 0, y: 4)
      }.accessibilityLabel("Say and snap a meal")
        .contextMenu {
          Button("Recipes", systemImage: "book.pages") {
            if d.past { d.select(d.date(0)) }
            d.notice = nil
            d.showingBook = true
          }
          Button("Say a recipe", systemImage: "mic.fill") {
            Task { await d.begin(source: .recipe) }
          }
          Button("Siri & Shortcuts", systemImage: "shortcuts") { showShortcuts = true }
        }
        .sheet(isPresented: $showShortcuts) {
          VStack(spacing: 18) {
            Text("Log with Siri").font(.pantry(30))
            SiriTipView(intent: DictateMeal())
            Text(
              "Say “Log food in Carry the Calories” or “Save a recipe in Carry the Calories.” Tell Siri what you ate, what you made, or what changed. Siri saves directly."
            )
            .font(.gramLabel).multilineTextAlignment(.center)
            Text("Use “Dictate food” to open Carry and review your meal before saving.")
              .font(.gramLabel).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            ShortcutsLink { CarryShortcuts.updateAppShortcutParameters() }
          }.padding(24).presentationDetents([.medium, .large]).presentationBackground(Color.paper)
        }
      tab("Past", .past, d.selectingPast) { d.past = true }
    }.frame(height: 80)
  }
}
struct FoodName: View {
  let row: Entry
  var body: some View {
    let parts = row.name.components(separatedBy: " · ")
    VStack(alignment: .leading, spacing: 1) {
      Text(parts.first ?? row.name)
      if parts.count > 1 {
        Text(parts.dropFirst().joined(separator: " · ")).font(.gramCaption).foregroundStyle(
          Color.muted)
      } else if let grams = row.grams, grams > 0 {
        Text(number(grams) + " g").font(.gramCaption).foregroundStyle(Color.muted)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct FoodRow: View {
  let row: Entry
  var photo: UUID? = nil
  var reveal: Double? = nil
  var body: some View {
    HStack(spacing: 6) {
      if let photo { SavedPrint(id: photo, height: 32) }
      FoodName(row: row).modifier(InkSweep(delay: reveal))
      Text(number(row.calories)).foregroundStyle(Color.ink.opacity(0.74)).frame(
        width: 66, alignment: .trailing
      )
      .modifier(NumberPop(delay: reveal, beat: 0.32))
      Text(number(row.protein) + "g").foregroundStyle(Color.ink.opacity(0.74)).frame(
        width: 72, alignment: .trailing
      )
      .modifier(NumberPop(delay: reveal, beat: 0.45))
    }.font(.gramBody).monospacedDigit().lineLimit(1).minimumScaleFactor(0.76)
      .frame(minHeight: 46).contentShape(Rectangle())
  }
}
