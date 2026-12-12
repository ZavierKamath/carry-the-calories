import SwiftUI

struct InkSweep: ViewModifier {
  var delay: Double?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var progress: CGFloat = 0

  func body(content: Content) -> some View {
    if let delay, !reduceMotion {
      content.overlay {
        GeometryReader { geo in
          let x = (geo.size.width + 100) * progress - 50
          LinearGradient(
            colors: [.clear, .pencil, .cyan, .white, .orange, .clear],
            startPoint: .leading, endPoint: .trailing
          )
          .frame(width: 96).offset(x: x - 48)
        }.mask(content)
      }.overlay {
        GeometryReader { geo in
          let x = (geo.size.width + 100) * progress - 50
          Image(systemName: "sparkle").font(.system(size: 13)).foregroundStyle(Color.orange)
            .rotationEffect(.degrees(160 * progress))
            .position(x: x, y: 6)
        }.clipped().accessibilityHidden(true)
      }.task {
        try? await Task.sleep(for: .seconds(delay))
        withAnimation(.easeInOut(duration: 0.54)) { progress = 1 }
      }
    } else {
      content
    }
  }
}

struct NumberPop: ViewModifier {
  var delay: Double?
  let beat: Double
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var landed = false

  func body(content: Content) -> some View {
    if let delay, !reduceMotion {
      content.scaleEffect(landed ? 1 : 0.38, anchor: .trailing)
        .offset(y: landed ? 0 : 9).opacity(landed ? 1 : 0)
        .task {
          try? await Task.sleep(for: .seconds(delay + beat))
          withAnimation(.spring(duration: 0.48, bounce: 0.54)) { landed = true }
        }
    } else {
      content
    }
  }
}
