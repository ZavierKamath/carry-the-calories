import AVFoundation
import AVKit
import SwiftUI

private struct Preview: UIViewRepresentable {
  let preview: AVCaptureVideoPreviewLayer
  final class Surface: UIView {
    override func layoutSubviews() {
      super.layoutSubviews()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layer.sublayers?.forEach { $0.frame = bounds }
      CATransaction.commit()
    }
  }
  func makeUIView(context: Context) -> Surface {
    let view = Surface()
    view.layer.addSublayer(preview)
    return view
  }
  func updateUIView(_ view: Surface, context: Context) {}
}

// Fills the space above the dictation panel. Anywhere on it is the shutter.
struct Viewfinder: View {
  let camera: Camera
  @Environment(Diary.self) private var d
  @State private var flash = false

  var body: some View {
    GeometryReader { space in
      ZStack(alignment: .bottom) {
        Color.black
        if let preview = camera.preview {
          Preview(preview: preview)
        } else if let still = camera.still {
          Image(uiImage: still).resizable().scaledToFill()
            .frame(width: space.size.width, height: space.size.height).clipped()
        }
        Color.white.opacity(flash ? 0.75 : 0)
        ZStack {
          Circle().fill(Color.white).frame(width: 58, height: 58)
          Circle().stroke(Color.white, lineWidth: 4).frame(width: 72, height: 72)
        }.shadow(color: .black.opacity(0.35), radius: 5)
          .padding(.bottom, 48)
        Prints(snaps: d.snaps, height: 74)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.leading, 26).padding(.bottom, 50)
      }
      .contentShape(Rectangle())
      .onTapGesture { d.snap() }
    }
    .ignoresSafeArea(edges: .top)
    .onCameraCaptureEvent(
      isEnabled: d.stage == .listening && !d.choosing, defaultSoundDisabled: true
    ) { event in
      if event.phase == .began { d.snap() }
    }
    .onChange(of: d.shutter) { _, _ in
      flash = true
      withAnimation(.easeOut(duration: 0.28)) { flash = false }
    }
    .sensoryFeedback(.impact(weight: .medium), trigger: d.shutter)
    .accessibilityElement(children: .ignore).accessibilityLabel("Take a photo")
    .accessibilityAddTraits(.isButton).accessibilityAction { d.snap() }
    .overlay(alignment: .bottomTrailing) {
      Button {
        d.choosePhotos()
      } label: {
        LibraryIcon(size: 26).foregroundStyle(Color.white)
          .frame(width: 54, height: 54).background(Color.black.opacity(0.45), in: Circle())
          .contentShape(Circle())
      }
      .disabled(d.photoRoom == 0).opacity(d.photoRoom == 0 ? 0.4 : 1)
      .accessibilityLabel("Choose from your photos")
      .padding(.trailing, 26).padding(.bottom, 57)
    }
  }
}

struct LibraryIcon: View {
  var size: CGFloat = 21
  @Environment(Diary.self) private var d
  var body: some View {
    if d.arriving > 0 {
      ProgressView().tint(nil).frame(width: size, height: size)
    } else {
      NotebookIcon(mark: .photos, size: size)
    }
  }
}

struct Print: View {
  let image: UIImage
  let height: CGFloat
  var tilt = -2.5
  var body: some View {
    Image(uiImage: image).resizable().scaledToFill()
      .frame(width: height * 0.82, height: height).clipped()
      .padding(height * 0.05).background(Color.white)
      .overlay(alignment: .top) {
        Color.highlighter.opacity(0.85).frame(width: height * 0.36, height: height * 0.13)
          .rotationEffect(.degrees(-4)).offset(y: -height * 0.06)
      }
      .shadow(color: .black.opacity(0.22), radius: 4, y: 2).rotationEffect(.degrees(tilt))
      .accessibilityHidden(true)
  }
}

// The newest three, fanned like prints on a desk.
struct Prints: View {
  let snaps: [Snap]
  let height: CGFloat
  var body: some View {
    let shown = Array(snaps.suffix(3))
    ZStack {
      ForEach(Array(shown.enumerated()), id: \.element.id) { i, snap in
        Print(image: snap.image, height: height, tilt: Double(i * 6 - 4))
          .offset(x: CGFloat(i) * height * 0.2)
          .transition(.scale(scale: 2.2).combined(with: .opacity))
      }
    }.animation(.spring(duration: 0.38, bounce: 0.25), value: snaps.count)
  }
}

// The transcript, with each photo where it was taken.
struct SpokenText: View {
  let text: String
  let snaps: [Snap]
  var body: some View {
    PhotoMark.parts(text).reduce(Text("")) { line, part in
      switch part {
      case .words(let words): Text("\(line)\(words)")
      case .photo(let n):
        if snaps.indices.contains(n - 1) {
          Text("\(line)\(Image(uiImage: snaps[n - 1].stamp).renderingMode(.original))")
        } else {
          line
        }
      }
    }
    .accessibilityLabel(text)
  }
}

struct SavedPrint: View {
  let id: UUID
  let height: CGFloat
  @Environment(Diary.self) private var d
  @State private var image: UIImage?
  var body: some View {
    ZStack {
      if let image { Print(image: image, height: height).transition(.opacity) }
    }
    .frame(width: height * 0.92, height: height * 1.1)
    .task(id: id) {
      let found = await PhotoShelf.photo(id, from: d.api)
      withAnimation(.easeOut(duration: 0.2)) { image = found }
    }
  }
}
