import SwiftUI

enum GramRole { case idle, chef, listening, review }

struct Gram: View {
  var saved = false
  var role: GramRole = .idle
  var corrected = false
  var life = GramLife()
  /// Pass one to share his movement with the page around him.
  var motion: GramMotion? = nil
  @State private var own = GramMotion()
  @Environment(\.accessibilityReduceMotion) private var still
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let motion = motion ?? own
    Color.clear.aspectRatio(460 / 400, contentMode: .fit)
      .overlay {
        GramFigure(
          motion: motion, saved: saved, role: role,
          corrected: corrected, dark: colorScheme == .dark)
      }
      .background { GramSenses(motion: motion) }
      .contentShape(Rectangle())
      .onTapGesture { motion.poke() }
      .onAppear {
        motion.still = still
        if self.motion == nil { motion.appear(life) }
      }
      .onChange(of: still) { _, still in motion.still = still }
      .accessibilityElement().accessibilityLabel("Gram").accessibilityHint("Tap for a wink")
  }
}

/// Gram.png redrawn in parts, so each can move. Coordinates match the 460 × 400 original.
private struct GramFigure: View {
  let motion: GramMotion
  let saved: Bool
  let role: GramRole
  let corrected: Bool, dark: Bool
  /// Room outside the artwork for his hat, his landing and the ends of a lean.
  private static let margin: CGFloat = 0.12

  var body: some View {
    let pose = motion.pose
    GeometryReader { geo in
      let spare = geo.size.width * Self.margin
      Canvas { ctx, _ in
        let scale = geo.size.width / 460
        ctx.translateBy(x: spare, y: spare)
        ctx.scaleBy(x: scale, y: scale)
        draw(pose, in: ctx)
      }.padding(-spare)
    }
  }

  private enum Ink {
    static let outline = GraphicsContext.Shading.color(Color(red: 0.19, green: 0.17, blue: 0.15))
    static let blue = GraphicsContext.Shading.color(Color(red: 0.2, green: 0.36, blue: 0.76))
    static let skin = GraphicsContext.Shading.color(Color(red: 0.94, green: 0.9, blue: 0.824))
    static let strap = GraphicsContext.Shading.color(Color(red: 0.91, green: 0.87, blue: 0.796))
    static let shade = GraphicsContext.Shading.color(Color(red: 0.87, green: 0.808, blue: 0.694))
    static let shine = GraphicsContext.Shading.color(Color(red: 1, green: 0.98, blue: 0.94))
    static let cheek = GraphicsContext.Shading.color(Color(red: 0.914, green: 0.6, blue: 0.463))
    static let yellow = GraphicsContext.Shading.color(Color(red: 1, green: 0.796, blue: 0.38))
    static let rubber = GraphicsContext.Shading.color(Color(red: 0.937, green: 0.541, blue: 0.435))
  }
  private enum Part {
    static let feet = Path(
      svg: "M160 345C162 335 178 329 195 326L219 332C212 350 195 357 178 357C166 357 160 353 160 345Z M314 341C321 354 332 358 342 358C354 358 363 352 367 340Z")
    static let loop = Path(
      svg: "M243 126C238 116 234 110 231 103C206 54 236 23 279 23C316 24 328 48 323.5 75C321 94 313 104 299 114L290 126Z M262 105C236 80 238 53 281 51.5C294 52 300 60 299 68C297 88 276 97 262 105Z")
    static let body = Path(
      svg: "M214 109C250 108 290 114 321 123C362 142 386 186 389 235L391.5 280C391 318 386 340 365 340C290 338.5 210 329 130 312C116 308 114 296 115 283C116 255 122 240 126 230C138 185 160 135 214 109Z")
    static let shade = Path(
      svg: "M355.5 171Q374 192 380 228L385 290C386 325 380 333 365 333C290 331 200 322 130 304C260 312 348 270 355.5 171Z")
    static let shine = Path(svg: "M194 135Q215 119 248 125")
    static let cheeks = Path(svg: "M164.5 216.5L180.5 214.2M292 227.5L307 233")
    static let mouth = Path(svg: "M216.5 218C226 234 240 232 252.5 220.5")
    static let arm = Path(
      svg: "M385 223C396 241 399 250 399 261C397 279 378 285 352 288.5C334 288.5 328 281 331 270C337 256 342 255 357 255")
    static let barrel = Path(
      svg: "M47.5 306L104 173Q111 155 124 160Q141 167 136 182L77 317L47 347Z")
    static let rubber = Path(svg: "M104 173Q111 155 124 160Q141 167 136 182L128 200L97 187Z")
    static let lead = Path(svg: "M47 326L60 331L47 347Z")
    static let bands = Path(svg: "M97 192.5L125 204M90 210.5L117 222M50 307L76 318")
    static let palm = Path(
      svg: "M144 240L128 243L97 236C86 236 83 249 84 257C85 270 98 275 115 276C132 285 147 281 160 268Z")
    static let hand = Path(
      svg: "M104 235.5C118 236 130 238 144 240M128 252C113 240 103 236 97 236C86 236 83 249 84 257C85 270 98 275 115 276C132 285 147 281 160 268")
    static let curl = Path(svg: "M112 352C75 360 33 364 31 349C31 340 48 334 68 332")
    static let marks = ["M76 132L52 116", "M103.5 107L96 80", "M371.5 104L411.5 104", "M392 84L392 123.5"]
      .map { Path(svg: $0) }
    static let eye = Path(ellipseIn: CGRect(x: -10.4, y: -14.2, width: 20.8, height: 28.4))
  }

  private func round(_ width: CGFloat) -> StrokeStyle {
    StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
  }

  private func draw(_ pose: GramPose, in ctx: GraphicsContext) {
    var shadow = ctx
    shadow.translateBy(x: 236, y: 351)
    shadow.scaleBy(x: 1 - pose.lift * 0.005, y: 1 - pose.lift * 0.005)
    shadow.fill(
      Path(ellipseIn: CGRect(x: -168, y: -17, width: 336, height: 34)),
      with: .color(
        dark ? .black.opacity(0.467) : Color(red: 0.875, green: 0.843, blue: 0.773).opacity(0.6)))

    var figure = ctx
    figure.translateBy(x: 0, y: -pose.lift)
    figure.fill(Part.feet, with: Ink.outline)

    // Everything above his feet leans and squashes from the ground.
    var upper = figure
    upper.translateBy(x: 236, y: 345)
    upper.concatenate(
      CGAffineTransform(a: 1, b: 0, c: tan(-pose.lean * .pi / 180), d: 1, tx: 0, ty: 0))
    upper.scaleBy(x: pose.width, y: pose.height)
    upper.translateBy(x: -236, y: -345)
    if role != .chef {
      var loop = upper
      loop.turn(pose.loop, around: CGPoint(x: 266, y: 112))
      loop.fill(Part.loop, with: Ink.strap, style: FillStyle(eoFill: true))
      loop.stroke(Part.loop, with: Ink.outline, style: round(10))
    }
    upper.fill(Part.body, with: Ink.skin)
    upper.stroke(Part.body, with: Ink.outline, style: round(10))
    upper.fill(Part.shade, with: Ink.shade)
    upper.stroke(Part.shine, with: Ink.shine, style: round(12))
    upper.stroke(Part.cheeks, with: Ink.cheek, style: round(16.5))
    upper.stroke(Part.mouth, with: Ink.outline, style: round(10))
    eye(CGPoint(x: 195, y: 195), wink: corrected ? 1 : pose.wink, pose, in: upper)
    eye(CGPoint(x: 278.5, y: 205.5), wink: 0, pose, in: upper)
    upper.fill(Part.arm, with: Ink.skin)
    upper.stroke(Part.arm, with: Ink.outline, style: round(10))

    var pencil = upper
    pencil.translateBy(x: pose.pencilX, y: pose.pencilY)
    pencil.turn(pose.pencilTurn, around: CGPoint(x: 96, y: 255))
    pencil.fill(Part.barrel, with: Ink.yellow)
    pencil.fill(Part.rubber, with: Ink.rubber)
    pencil.fill(Part.lead, with: Ink.outline)
    pencil.stroke(Part.bands, with: Ink.outline, style: StrokeStyle(lineWidth: 9))
    pencil.stroke(
      Part.barrel, with: Ink.outline, style: StrokeStyle(lineWidth: 10, lineJoin: .round))
    upper.fill(Part.palm, with: Ink.skin)
    upper.stroke(Part.hand, with: Ink.outline, style: round(10))
    wear(pose, in: upper)

    // The curl and the little marks are on the paper, so they stay put.
    ctx.stroke(
      Part.curl.trimmedPath(from: 0, to: pose.curl),
      with: .color(
        dark
          ? Color(red: 143 / 255, green: 186 / 255, blue: 1)
          : Color(red: 50 / 255, green: 90 / 255, blue: 197 / 255)), style: round(7))
    for (index, mark) in Part.marks.enumerated() {
      // The save check replaces the plus. The hat needs its corner.
      guard index < 2 || (!saved && role != .chef), pose.marks[index] > 0 else { continue }
      var flick = ctx
      if index == 0 { flick.translateBy(x: -7 * pose.pop, y: -5 * pose.pop) }
      if index == 1 { flick.translateBy(x: -3 * pose.pop, y: -8 * pose.pop) }
      flick.stroke(
        mark.trimmedPath(from: 0, to: pose.marks[index]), with: Ink.blue, style: round(9))
    }
    if saved, role == .idle {
      var check = Path()
      check.move(to: CGPoint(x: 365, y: 104))
      check.addLine(to: CGPoint(x: 383, y: 122))
      check.addQuadCurve(to: CGPoint(x: 426, y: 78), control: CGPoint(x: 403, y: 94))
      ctx.stroke(check, with: Ink.blue, style: round(11))
    }
  }

  private func eye(_ center: CGPoint, wink: Double, _ pose: GramPose, in ctx: GraphicsContext) {
    var eye = ctx
    let happy = saved || wink > 0
    eye.translateBy(
      x: center.x + (happy ? 0 : pose.eyeX), y: center.y + (happy ? 0 : pose.eyeY))
    if happy || pose.lid > 0.72 || pose.doze > 0.86 {
      var lid = Path()
      lid.move(to: CGPoint(x: -10, y: happy ? 3 : 1))
      lid.addQuadCurve(
        to: CGPoint(x: 10, y: happy ? 4 : 1), control: CGPoint(x: 0, y: happy ? -10 : 8))
      eye.stroke(lid, with: Ink.outline, style: round(8))
      return
    }
    var ball = eye
    ball.rotate(by: .degrees(5))
    ball.scaleBy(x: 1 + pose.lid * 0.12, y: 1 - pose.lid * 0.9)
    ball.fill(Part.eye, with: Ink.outline)
    guard pose.doze > 0.05 else { return }
    // Half asleep: skin over the top of the eye, with the lid along its edge.
    let edge = -15 + 28 * pose.doze
    eye.fill(Path(CGRect(x: -12.5, y: -18, width: 25, height: edge + 18)), with: Ink.skin)
    var lid = Path()
    lid.move(to: CGPoint(x: -10, y: edge + 2))
    lid.addQuadCurve(to: CGPoint(x: 10, y: edge + 2), control: CGPoint(x: 0, y: edge - 5))
    eye.stroke(lid, with: Ink.outline, style: round(6))
  }

  private func wear(_ pose: GramPose, in upper: GraphicsContext) {
    var ctx = upper
    let outline = Ink.outline
    let blue = Ink.blue
    let stroke = round(11)
    switch role {
    case .listening:
      var band = Path()
      band.move(to: CGPoint(x: 119, y: 191))
      band.addCurve(
        to: CGPoint(x: 388, y: 202), control1: CGPoint(x: 123, y: 3),
        control2: CGPoint(x: 386, y: 13))
      ctx.stroke(band, with: outline, style: stroke)
      for point in [CGPoint(x: 101, y: 153), CGPoint(x: 354, y: 174)] {
        let pad = Path(
          roundedRect: CGRect(origin: point, size: CGSize(width: 55, height: 90)),
          cornerRadius: 24)
        ctx.fill(pad, with: blue)
        ctx.stroke(pad, with: outline, style: stroke)
      }
    case .review:
      ctx.translateBy(x: pose.glasses * 0.1, y: pose.glasses)
      var glasses = Path()
      glasses.addEllipse(in: CGRect(x: 152, y: 159, width: 78, height: 78))
      glasses.addEllipse(in: CGRect(x: 245, y: 168, width: 78, height: 78))
      for (a, b) in [
        (CGPoint(x: 130, y: 175), CGPoint(x: 152, y: 188)),
        (CGPoint(x: 230, y: 197), CGPoint(x: 245, y: 198)),
        (CGPoint(x: 323, y: 205), CGPoint(x: 365, y: 187)),
      ] {
        glasses.move(to: a)
        glasses.addLine(to: b)
      }
      ctx.stroke(glasses, with: blue, style: stroke)
    case .chef:
      ctx.translateBy(x: 0, y: -pose.hat)
      ctx.turn(pose.loop * 0.4, around: CGPoint(x: 270, y: 140))
      var hat = Path()
      hat.move(to: CGPoint(x: 154, y: 149))
      hat.addLine(to: CGPoint(x: 154, y: 104))
      hat.addCurve(
        to: CGPoint(x: 207, y: 35), control1: CGPoint(x: 96, y: 83),
        control2: CGPoint(x: 131, y: 1))
      hat.addCurve(
        to: CGPoint(x: 325, y: 48), control1: CGPoint(x: 235, y: -3),
        control2: CGPoint(x: 307, y: 7))
      hat.addCurve(
        to: CGPoint(x: 389, y: 130), control1: CGPoint(x: 393, y: 17),
        control2: CGPoint(x: 440, y: 108))
      hat.addLine(to: CGPoint(x: 382, y: 172))
      hat.addCurve(
        to: CGPoint(x: 154, y: 149), control1: CGPoint(x: 324, y: 143),
        control2: CGPoint(x: 215, y: 128))
      hat.closeSubpath()
      ctx.fill(hat, with: .color(Color(red: 1, green: 0.988, blue: 0.957)))
      hat.move(to: CGPoint(x: 154, y: 112))
      hat.addCurve(
        to: CGPoint(x: 388, y: 135), control1: CGPoint(x: 215, y: 91),
        control2: CGPoint(x: 328, y: 106))
      ctx.stroke(hat, with: outline, style: stroke)
    case .idle: break
    }
  }
}

extension GraphicsContext {
  fileprivate mutating func turn(_ degrees: Double, around point: CGPoint) {
    translateBy(x: point.x, y: point.y)
    rotate(by: .degrees(degrees))
    translateBy(x: -point.x, y: -point.y)
  }
}

extension Path {
  /// Absolute M, L, Q, C and Z commands, enough for Gram's artwork.
  fileprivate init(svg: String) {
    self.init()
    let scanner = Scanner(string: svg)
    func point() -> CGPoint {
      CGPoint(x: scanner.scanDouble() ?? 0, y: scanner.scanDouble() ?? 0)
    }
    while let command = scanner.scanCharacter() {
      switch command {
      case "M": move(to: point())
      case "L": addLine(to: point())
      case "Q":
        let control = point()
        addQuadCurve(to: point(), control: control)
      case "C":
        let first = point()
        let second = point()
        addCurve(to: point(), control1: first, control2: second)
      case "Z": closeSubpath()
      default: assertionFailure("Unexpected \(command) in Gram's artwork")
      }
    }
  }
}

/// The line finishes at the pencil point, 10% across and 86% down Gram.png.
struct PencilLine: View {
  var transcript: String? = nil
  var checking = false
  var saved = false
  var role: GramRole = .idle
  var corrected = false
  var hideGram = false
  var compactReview = false
  var life = GramLife()
  /// Pass one to share his movement with the page around him.
  var motion: GramMotion? = nil
  @State private var own = GramMotion()
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var still
  // The curl is part of Gram's artwork. Match its ink where the underline meets it.
  private var lineColor: Color {
    colorScheme == .dark ? .pencil : Color(red: 50 / 255, green: 90 / 255, blue: 197 / 255)
  }
  @State private var working = false
  @State private var writing = false
  private var width: CGFloat { compactReview ? 66 : role == .review ? 86 : 100 }
  private var words: [Substring] {
    Array((transcript ?? "").split(whereSeparator: \.isWhitespace).suffix(12))
  }

  var body: some View {
    GeometryReader { geo in
      let end = geo.size.width - width * 0.9
      let y = geo.size.height - width * 0.12
      let nib = UnitPoint(x: 0.1, y: 0.86)
      let line = Path { p in
        p.move(to: CGPoint(x: 0, y: y + 2))
        if transcript != nil {
          let step = min(19, end / 12)
          for (index, word) in words.enumerated() {
            let x = CGFloat(index) * step
            let h = CGFloat(min(15, word.count * 2 + 3))
            p.addCurve(
              to: CGPoint(x: x + step, y: y), control1: CGPoint(x: x + step * 0.65, y: y - 2 * h),
              control2: CGPoint(x: x + step * 0.25, y: y + h))
          }
        } else {
          p.addQuadCurve(to: CGPoint(x: end + 1, y: y), control: CGPoint(x: end * 0.45, y: y - 5))
          if corrected && !compactReview {
            p.move(to: CGPoint(x: end - 44, y: y - 16))
            p.addLine(to: CGPoint(x: end - 36, y: y - 8))
            p.addQuadCurve(
              to: CGPoint(x: end - 15, y: y - 29), control: CGPoint(x: end - 27, y: y - 21))
          }
        }
        if transcript != nil { p.addLine(to: CGPoint(x: end + 2, y: y)) }
      }
      Underline(path: line, color: lineColor, motion: motion ?? own)
      Gram(saved: saved, role: role, corrected: corrected, motion: motion ?? own)
        .frame(width: width)
        .opacity(hideGram ? 0 : 1)
        .rotationEffect(.degrees(!still && corrected ? -12 : 0), anchor: nib)
        .animation(.spring(duration: 0.34), value: corrected)
        .rotationEffect(.degrees(still ? 0 : working ? -9 : writing ? 6 : 0), anchor: nib)
        .scaleEffect(saved && !still ? 1.09 : 1, anchor: nib)
        .animation(.spring(duration: 0.42, bounce: 0.45), value: saved)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
    .onAppear { if motion == nil { own.appear(life) } }
    .task(id: transcript) {
      guard !still, let transcript, !transcript.isEmpty else { return }
      withAnimation(.easeOut(duration: 0.09)) { writing = true }
      do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
      withAnimation(.spring(duration: 0.26)) { writing = false }
    }
    .task(id: checking && !still) {
      guard checking && !still else {
        working = false
        return
      }
      withAnimation(.easeInOut(duration: 0.27).repeatForever()) { working = true }
    }
  }
}

/// Separate from the page, so only the stroke redraws while Gram writes it.
private struct Underline: View {
  let path: Path
  let color: Color
  let motion: GramMotion
  var body: some View {
    path.trimmedPath(from: 0, to: motion.line).stroke(
      color, style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
  }
}
