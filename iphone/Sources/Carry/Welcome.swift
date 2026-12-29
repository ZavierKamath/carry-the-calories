import SwiftUI

struct Welcome: View {
  let finish: () -> Void
  @State var page = 0
  @Environment(\.accessibilityReduceMotion) private var still

  private func advance(_ next: Int) {
    withAnimation(still ? nil : .easeInOut(duration: 0.32)) { page = next }
  }
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        if page > 0 {
          Button {
            advance(page - 1)
          } label: {
            NotebookIcon(mark: .back).frame(width: 40, height: 44)
          }.accessibilityLabel("Back")
        }
        Spacer()
        if page < 3 {
          Button("Skip", action: finish).frame(height: 44).foregroundStyle(Color.muted)
        }
      }.font(.gramLabel).frame(height: 48)
      GeometryReader { geo in
        ScrollView(.vertical) {
          VStack(spacing: geo.size.height < 530 ? 12 : 20) {
            switch page {
            case 0: Cover()
            case 1: VoiceExample()
            case 2: BatchExample()
            default:
              // He nods off beside the midnight snack. A touch wakes him.
              Gram(life: GramLife(sleep: .soon)).frame(height: geo.size.height < 530 ? 76 : 100)
              Text("One last thing.").font(.pantry(36))
              Text(
                "A day runs from 4 a.m. to 4 a.m. That midnight snack still goes on yesterday’s page."
              )
              .font(.gram(19)).multilineTextAlignment(.center)
              Divider()
              VStack(alignment: .leading, spacing: 14) {
                LogControls().padding(.horizontal, 8)
                Text(
                  "Private Supabase logs keep transcripts, AI results and edits for debugging. Audio saves up to 3 minutes per finished dictation. Logs rotate at 14 days or 64 MiB. Change this anytime in Settings."
                )
                .font(.gramNote).foregroundStyle(Color.muted).fixedSize(
                  horizontal: false, vertical: true)
              }
            }
          }.padding(.vertical, page == 0 ? 18 : 10).padding(.horizontal, 6)
            .frame(width: geo.size.width).frame(minHeight: geo.size.height)
        }.scrollBounceBehavior(.basedOnSize)
      }.id(page).transition(
        still
          ? .opacity
          : .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)))
      HStack(spacing: 7) {
        ForEach(0..<4, id: \.self) { i in
          Capsule().fill(i == page ? Color.pencil : Color.rule).frame(
            width: i == page ? 23 : 6, height: 6)
        }
      }.accessibilityElement().accessibilityLabel("Page \(page+1) of 4").padding(.vertical, 12)
      Action(title: ["Meet Gram", "Next", "Next", "Open my notebook"][page]) {
        if page == 3 { finish() } else { advance(page + 1) }
      }.padding(.bottom, 16)
    }.padding(.horizontal, 24).background {
      ZStack {
        Color.paper
        Canvas { ctx, size in
          for y in stride(from: 23.5, to: size.height, by: 38) {
            ctx.fill(
              Path(CGRect(x: 0, y: y, width: size.width, height: 0.65)),
              with: .color(.rule.opacity(0.45)))
          }
          ctx.fill(
            Path(CGRect(x: 19, y: 0, width: 0.7, height: size.height)),
            with: .color(.rust.opacity(0.22)))
        }
      }.ignoresSafeArea()
    }.foregroundStyle(Color.ink).tint(.pencil).buttonStyle(.plain)
      .sensoryFeedback(.selection, trigger: page)
  }
}

private struct Cover: View {
  @Environment(\.accessibilityReduceMotion) private var still
  @State private var entered = false
  @State private var gram = GramMotion()
  var body: some View {
    VStack(spacing: 0) {
      Text("Carry the").font(.pantry(53))
      Text("Calories").font(.pantry(70)).foregroundStyle(Color.pencil).offset(
        y: -6)
    }.lineLimit(1).minimumScaleFactor(0.73).padding(.horizontal, 10).rotationEffect(.degrees(-4))
      .padding(.top, 12)
      .opacity(entered || still ? 1 : 0).offset(y: entered || still ? 0 : -16)
    GeometryReader { box in
      let travel = max(0, box.size.width - 194)
      let x = gram.travel
      ZStack(alignment: .topLeading) {
        Path { p in
          p.move(to: CGPoint(x: 7, y: 167))
          p.addCurve(
            to: CGPoint(x: travel + 31, y: 167), control1: CGPoint(x: travel * 0.45, y: 149),
            control2: CGPoint(x: travel * 0.64, y: 178))
        }.trim(from: 0, to: (24 + travel * x) / (24 + travel)).stroke(  // meets his pencil
          Color.pencil, style: StrokeStyle(lineWidth: 2.7, lineCap: .round))
        Gram(motion: gram).frame(width: 180, height: 160).rotationEffect(
          .degrees(still ? 0 : entered ? 0 : -14)
        )
        .offset(x: 7 + travel * x, y: 25).opacity(entered || still ? 1 : 0)
      }
    }.frame(height: 192)
    Text("A food diary you can talk to.").font(.gram(20)).multilineTextAlignment(.center)
      .opacity(entered || still ? 1 : 0)
      .onAppear {
        withAnimation(.spring(duration: 0.72, bounce: 0.28)) { entered = true }
        gram.appear(GramLife(opening: .ride, fidget: .pencil))
      }
  }
}

private struct VoiceExample: View {
  @State private var gram = GramMotion()
  @State private var corrected = false
  @Environment(\.accessibilityReduceMotion) private var still
  var body: some View {
    HStack(spacing: 10) {
      Gram(role: .listening, motion: gram).frame(width: 84, height: 78)
      Text("Hi, I’m Gram.").font(.pantry(30)).lineLimit(1).minimumScaleFactor(0.70)
    }
    Text("Tap Say & snap and tell me what you ate. You can correct yourself as you go.")
      .font(.gramBody).foregroundStyle(Color.muted).multilineTextAlignment(.center)
    VStack(alignment: .leading, spacing: 7) {
      Text("“Two eggs and toast…").font(.gram(22))
      Text("actually, three eggs.”").font(.gram(22)).foregroundStyle(Color.pencil)
        .opacity(corrected ? 1 : 0)
      VStack(spacing: 0) {
        Labels()
        FoodRow(
          row: Entry(
            name: corrected ? "Eggs · 3" : "Eggs · 2", calories: corrected ? 216 : 144,
            protein: corrected ? 18.9 : 12.6), reveal: 0.05
        ).id(corrected)
        Divider()
        FoodRow(row: Entry(name: "Toast · 1 slice", calories: 80, protein: 3), reveal: 0.12)
        Divider()
      }
    }
    Text("Check the numbers before you save.").font(.gramNote).foregroundStyle(Color.muted)
      .task {
        if !still { do { try await Task.sleep(for: .seconds(1.6)) } catch { return } }
        withAnimation(still ? nil : .easeOut(duration: 0.25)) { corrected = true }
        // He heard the correction, so he checks the row he just changed.
        gram.nudge()
        gram.look(x: 0.4, y: 1)
      }
  }
}

private struct BatchExample: View {
  @State private var gram = GramMotion()
  @State private var show = false
  @Environment(\.accessibilityReduceMotion) private var still
  var body: some View {
    HStack(spacing: 6) {
      Text("Same recipe,\nnew batch.").font(.pantry(32)).minimumScaleFactor(0.75).lineLimit(2)
      Gram(role: .chef, motion: gram).frame(width: 86, height: 82)
    }.padding(.top, 10)
    Text(
      "Tap Recipes to save a batch or log a portion. Next time, tell me what changed and I’ll keep both versions."
    )
    .foregroundStyle(Color.muted).multilineTextAlignment(.center)
    ZStack {
      RoundedRectangle(cornerRadius: 12).fill(Color.rule.opacity(0.85)).rotationEffect(.degrees(-5))
      VStack(alignment: .leading, spacing: 11) {
        NotebookLabel(title: "THIS WEEK", mark: .recipes).font(.caption.bold()).tracking(1)
          .foregroundStyle(Color.pencil)
        Text("Buffalo chicken").font(.pantry(25))
        Text("~~Light~~ *Full-fat* cream cheese").font(.gramBody).fixedSize(
          horizontal: false, vertical: true)
      }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(
        Color.paper, in: RoundedRectangle(cornerRadius: 12)
      )
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.rule))
      .rotationEffect(.degrees(show || still ? 3 : -5))
    }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.vertical, 10)
    Text("“I had 275 of that new buffalo chicken.”").font(.gram(21))
      .multilineTextAlignment(.center)
    Text("That’s 275 grams from the latest batch.").font(.gramLabel).multilineTextAlignment(
      .center
    ).foregroundStyle(Color.muted)
      .onAppear { withAnimation(.spring(duration: 0.75, bounce: 0.33).delay(0.25)) { show = true } }
      .task {
        do { try await Task.sleep(for: .seconds(0.45)) } catch { return }
        gram.nudge()
        gram.look(x: -0.5, y: 1)
      }
  }
}
