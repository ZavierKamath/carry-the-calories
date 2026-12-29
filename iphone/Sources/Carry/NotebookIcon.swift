import SwiftUI

/// Draw in a 24-point square, with the same round pen ends as Gram's underline.
struct NotebookIcon: View {
  enum Mark { case page, past, pencil, recipes, mic, settings, close, check, replay, plus, back, camera, photos }
  let mark: Mark
  var size: CGFloat = 21
  @Environment(\.colorScheme) private var colorScheme
  var body: some View {
    Canvas { ctx, bounds in
      ctx.scaleBy(x: bounds.width / 24, y: bounds.height / 24)
      let ink = GraphicsContext.Shading.foreground
      let line = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
      func stroke(_ points: [(CGFloat, CGFloat)], with shade: GraphicsContext.Shading = ink) {
        var p = Path()
        p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        ctx.stroke(p, with: shade, style: line)
      }
      func round(_ rect: CGRect, _ radius: CGFloat) {
        ctx.stroke(Path(roundedRect: rect, cornerRadius: radius), with: ink, style: line)
      }
      switch mark {
      case .page:
        round(CGRect(x: 4, y: 3, width: 16, height: 18), 2.5)
        for y: CGFloat in [7, 12, 17] { stroke([(2.4, y), (5.5, y - 0.3)]) }
        stroke([(9, 8), (16, 7.6)])
        stroke([(9, 12), (14, 11.8)])
        ctx.rotate(by: .degrees(-10))
        ctx.fill(
          Path(roundedRect: CGRect(x: 8, y: 18, width: 6, height: 2.5), cornerRadius: 1),
          with: .color(.orange))
      case .past:
        round(CGRect(x: 2.5, y: 5, width: 19, height: 16), 3)
        stroke([(3, 10), (21, 9.6)])
        stroke([(7, 2), (7, 7)])
        stroke([(17, 2), (17, 7)])
        for x: CGFloat in [6, 11, 16] { stroke([(x, 14), (x + 1, 14)]) }
        stroke([(6, 17.5), (7, 17.5)])
        ctx.fill(Path(ellipseIn: CGRect(x: 10, y: 16, width: 4, height: 3.5)), with: .color(.rust))
      case .pencil:
        let shape = [(2.5, 20.5), (4.5, 14.5), (16.5, 2.5), (21, 7), (9, 19), (2.5, 20.5)]
        var body = Path()
        body.addLines(shape.map { CGPoint(x: $0.0, y: $0.1) })
        let gold = GraphicsContext.Shading.color(Color(red: 1, green: 0.81, blue: 0.36))
        let dark = colorScheme == .dark
        let detail: GraphicsContext.Shading = dark ? .color(.paper) : ink
        ctx.fill(body, with: gold)
        ctx.stroke(body, with: dark ? gold : ink, style: line)
        stroke([(4.5, 14.5), (9, 19)], with: detail)
        stroke([(14, 5), (18.5, 9.5)], with: detail)
        stroke([(12, 21), (21, 20.5)])
      case .recipes:
        for side: CGFloat in [-1, 1] {
          var leaf = Path()
          leaf.move(to: CGPoint(x: 12, y: 6))
          leaf.addQuadCurve(
            to: CGPoint(x: 12 + side * 10, y: 4), control: CGPoint(x: 12 + side * 4, y: 2.8))
          leaf.addLine(to: CGPoint(x: 12 + side * 10, y: 19))
          leaf.addQuadCurve(to: CGPoint(x: 12, y: 21), control: CGPoint(x: 12 + side * 4, y: 18))
          leaf.closeSubpath()
          ctx.stroke(leaf, with: ink, style: line)
        }
        stroke([(5, 9), (9, 9.5)])
        stroke([(5, 13), (8, 13.3)])
        var ribbon = Path()
        ribbon.addLines([
          CGPoint(x: 15, y: 4), CGPoint(x: 15, y: 13), CGPoint(x: 17, y: 11), CGPoint(x: 19, y: 13),
          CGPoint(x: 19, y: 4),
        ])
        ctx.fill(ribbon, with: .color(.rust))
      case .mic:
        round(CGRect(x: 8, y: 2, width: 8, height: 13), 4)
        stroke([(8, 7), (10, 7)])
        stroke([(8, 10), (10, 10)])
        var cradle = Path()
        cradle.move(to: CGPoint(x: 4.5, y: 11))
        cradle.addCurve(
          to: CGPoint(x: 19.5, y: 11), control1: CGPoint(x: 4.5, y: 21),
          control2: CGPoint(x: 19.5, y: 21))
        ctx.stroke(cradle, with: ink, style: line)
        stroke([(12, 19), (12, 22)])
        stroke([(8, 22), (16, 22)])
        stroke([(2, 5), (4, 6.5)])
        stroke([(20, 6.5), (22, 5)])
      case .settings:
        var cog = Path()
        for tooth in 0..<8 {
          for (offset, radius) in [(-0.34, 7.8), (-0.17, 10.2), (0.17, 10.2), (0.34, 7.8)] {
            let angle = Double(tooth) * Double.pi / 4 + offset
            let point = CGPoint(x: 12 + radius * cos(angle), y: 12 + radius * sin(angle))
            if cog.isEmpty { cog.move(to: point) } else { cog.addLine(to: point) }
          }
        }
        cog.closeSubpath()
        cog.addEllipse(in: CGRect(x: 8.5, y: 8.5, width: 7, height: 7))
        ctx.stroke(cog, with: ink, style: line)
      case .camera:
        round(CGRect(x: 2.5, y: 7, width: 19, height: 13.5), 3)
        stroke([(8, 7), (9.8, 3.8), (14.4, 3.6), (16, 7)])
        ctx.stroke(
          Path(ellipseIn: CGRect(x: 8.2, y: 9.8, width: 7.6, height: 7.6)), with: ink, style: line)
      case .photos:
        round(CGRect(x: 2.5, y: 6.5, width: 15.5, height: 14.5), 2.5)
        stroke([(6.5, 3), (19, 2.8), (21.5, 5), (21.5, 16.5)])
        stroke([(3.5, 18), (8, 12.8), (11.5, 16.4), (13.6, 14.4), (17, 17.6)])
        ctx.fill(Path(ellipseIn: CGRect(x: 12, y: 9, width: 3, height: 3)), with: ink)
      case .close:
        stroke([(5, 5), (19, 18.5)])
        stroke([(18, 4.5), (5, 19)])
      case .check: stroke([(3, 12), (9, 18), (21, 5)])
      case .back: stroke([(15.5, 4), (7.5, 12), (16, 20)])
      case .plus:
        stroke([(12.5, 4), (11.5, 20)])
        stroke([(4, 12.5), (20, 11.5)])
      case .replay:
        var arc = Path()
        arc.addArc(
          center: CGPoint(x: 12, y: 12), radius: 9, startAngle: .degrees(215),
          endAngle: .degrees(145), clockwise: false)
        ctx.stroke(arc, with: ink, style: line)
        stroke([(4.5, 2), (4.5, 7.5), (10, 7.5)])
        stroke([(10, 9), (15, 12), (10, 15), (10, 9)])
      }
    }.frame(width: size, height: size).accessibilityHidden(true)
  }
}

struct NotebookLabel: View {
  let title: String
  let mark: NotebookIcon.Mark
  var body: some View {
    HStack(spacing: 6) {
      NotebookIcon(mark: mark)
      Text(title)
    }
  }
}
