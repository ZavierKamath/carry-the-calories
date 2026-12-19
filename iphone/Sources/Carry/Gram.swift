import SwiftUI

enum GramRole { case idle, chef, listening, review }

struct Gram: View {
  private static let illustration = UIImage(data: Local.gram)!
  private static let darkIllustration = UIImage(data: Local.gramDark)!
  @Environment(\.colorScheme) private var colorScheme
  var smiling = false
  var saved = false
  var role: GramRole = .idle
  var corrected = false
  @Environment(\.accessibilityReduceMotion) private var still
  @State private var wink = false
  @State private var taps = 0

  var body: some View {
    Image(uiImage: colorScheme == .dark ? Self.darkIllustration : Self.illustration)
      .resizable().scaledToFit()
      .overlay {
        // Cover just the eyes in the 460 × 400 illustration, leaving the cheeks intact.
        Canvas { ctx, size in
          ctx.scaleBy(x: size.width / 460, y: size.height / 400)
          // Match the artwork, not the notebook's changing ink and paper colors.
          let outline = GraphicsContext.Shading.color(Color(red: 0.19, green: 0.17, blue: 0.15))
          let blue = GraphicsContext.Shading.color(Color(red: 0.2, green: 0.36, blue: 0.76))
          for eye in [CGPoint(x: 195, y: 195), CGPoint(x: 278, y: 205)] {
            if smiling || saved || ((wink || corrected) && eye.x < 220) {
              ctx.fill(
                Path(ellipseIn: CGRect(x: eye.x - 13, y: eye.y - 16, width: 26, height: 32)),
                with: .color(Color(red: 0.94, green: 0.9, blue: 0.83)))
              var lid = Path()
              lid.move(to: CGPoint(x: eye.x - 10, y: eye.y + 3))
              lid.addQuadCurve(
                to: CGPoint(x: eye.x + 10, y: eye.y + 4), control: CGPoint(x: eye.x, y: eye.y - 10))
              ctx.stroke(lid, with: outline, style: StrokeStyle(lineWidth: 8, lineCap: .round))
            }
          }
          let stroke = StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round)
          // Replace the artwork’s plus in place so the save check stays clear of the title.
          if saved || role == .chef {
            ctx.fill(Path(CGRect(x: 364, y: 76, width: 56, height: 56)), with: .color(.paper))
          }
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
          case .idle:
            if saved {
              var check = Path()
              check.move(to: CGPoint(x: 365, y: 104))
              check.addLine(to: CGPoint(x: 383, y: 122))
              check.addQuadCurve(to: CGPoint(x: 426, y: 78), control: CGPoint(x: 403, y: 94))
              ctx.stroke(check, with: blue, style: stroke)
            }
          }
        }
      }
      .rotationEffect(.degrees(!still && wink ? -8 : 0), anchor: .bottomLeading)
      .animation(.spring(duration: 0.3), value: wink)
      .onTapGesture { taps += 1 }
      .task(id: taps) {
        guard taps > 0 else { return }
        wink = true
        do { try await Task.sleep(for: .milliseconds(390)) } catch { return }
        wink = false
      }
      .accessibilityLabel("Gram").accessibilityHint("Tap for a wink")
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
      Path { p in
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
      }.stroke(lineColor, style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
      Gram(saved: saved, role: role, corrected: corrected).frame(width: width)
        .opacity(hideGram ? 0 : 1)
        .rotationEffect(.degrees(!still && corrected ? -12 : 0), anchor: nib)
        .animation(.spring(duration: 0.34), value: corrected)
        .rotationEffect(.degrees(still ? 0 : working ? -9 : writing ? 6 : 0), anchor: nib)
        .scaleEffect(saved && !still ? 1.09 : 1, anchor: nib)
        .animation(.spring(duration: 0.42, bounce: 0.45), value: saved)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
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
