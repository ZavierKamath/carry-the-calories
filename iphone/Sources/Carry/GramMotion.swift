import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// Runs Gram's rig with the display while he is on screen, and stops when he rests.
@MainActor @Observable final class GramMotion {
  private(set) var pose = GramPose()
  /// The page's own strokes, kept apart so they only redraw while he draws them.
  private(set) var line = 1.0
  private(set) var travel = 1.0
  @ObservationIgnored private var rig = GramRig()
  @ObservationIgnored private var life = GramLife()
  @ObservationIgnored private var appeared = false
  @ObservationIgnored private var link: CADisplayLink?
  @ObservationIgnored private var last: CFTimeInterval?
  /// Off while something covers him. An entrance waits until he can be seen.
  @ObservationIgnored var awake = true { didSet { resume() } }
  @ObservationIgnored var still = false {
    didSet {
      rig.still = still
      show()
      resume()
    }
  }

  /// Starts this screen's life once, even if he scrolls away and back.
  func appear(_ life: GramLife) {
    guard !appeared else { return }
    appeared = true
    self.life = life
    begin(life.opening)
  }
  func begin(_ opening: GramLife.Opening) {
    rig.fidget = life.fidget
    rig.sleepAfter = life.sleep == .soon ? 1.6 : 6
    switch life.sleep {
    case .never: rig.sleepy = false
    // The tour shows him awake at any hour, and asleep on the introduction's last page.
    case .late: rig.sleepy = !Showcase.gram && GramLife.late(Calendar.current.component(.hour, from: Date()))
    case .soon: rig.sleepy = true
    }
    rig.begin(opening)
    show()
    resume()
  }
  func skipOpening() {
    rig.skipOpening()
    show()
  }
  func poke() {
    rig.poke()
    resume()
  }
  func nudge() {
    rig.nudge()
    resume()
  }
  func look(x: Double, y: Double) {
    rig.look(x: x, y: y)
    resume()
  }

  // MARK: What GramSenses reports

  fileprivate func start() {
    guard link == nil else { return }
    let link = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick))
    link.add(to: .main, forMode: .common)
    self.link = link
    resume()
  }
  fileprivate func stop() {
    link?.invalidate()
    link = nil
    last = nil
  }
  /// `offset` runs from his face to the finger, in points.
  fileprivate func touched(_ offset: CGPoint, moved: CGFloat) {
    guard awake else { return }
    let distance = max(1, hypot(offset.x, offset.y))
    let reach = min(1, distance / 60)
    rig.touch(x: offset.x / distance * reach, y: offset.y / distance * reach)
    if moved != 0 { rig.pull(moved) }
    resume()
  }
  fileprivate func tick(_ link: CADisplayLink) {
    rig.step(last.map { link.timestamp - $0 } ?? 0)
    last = link.timestamp
    show()
    let rate: Float = rig.lively ? 60 : 30
    if link.preferredFrameRateRange.preferred != rate {
      link.preferredFrameRateRange = CAFrameRateRange(
        minimum: 24, maximum: rate, preferred: rate)
    }
    if rig.resting {
      link.isPaused = true
      last = nil
    }
  }
  private func show() {
    let next = rig.pose
    if next != pose { pose = next }
    if next.line != line { line = next.line }
    if next.travel != travel { travel = next.travel }
  }
  private func resume() {
    let paused = !awake || rig.resting
    if paused { last = nil }
    link?.isPaused = paused
  }
}

/// A display link keeps its target alive, so it must not own the motion.
@MainActor private final class Ticker: NSObject {
  private weak var motion: GramMotion?
  init(_ motion: GramMotion) { self.motion = motion }
  @objc func tick(_ link: CADisplayLink) {
    if let motion { motion.tick(link) } else { link.invalidate() }
  }
}

/// Lets Gram notice touches anywhere in the window without taking them from the app.
struct GramSenses: UIViewRepresentable {
  let motion: GramMotion
  func makeUIView(context: Context) -> Anchor { Anchor(motion) }
  func updateUIView(_ view: Anchor, context: Context) {}

  final class Anchor: UIView {
    private let motion: GramMotion
    private let watcher = TouchWatcher(target: nil, action: nil)
    init(_ motion: GramMotion) {
      self.motion = motion
      super.init(frame: .zero)
      isUserInteractionEnabled = false
      watcher.report = { [weak self] point, moved in
        guard let self else { return }
        let face = convert(CGPoint(x: bounds.width * 0.51, y: bounds.height * 0.5), to: nil)
        self.motion.touched(CGPoint(x: point.x - face.x, y: point.y - face.y), moved: moved)
      }
    }
    required init?(coder: NSCoder) { nil }
    override func willMove(toWindow next: UIWindow?) {
      super.willMove(toWindow: next)
      watcher.view?.removeGestureRecognizer(watcher)
      if let next {
        next.addGestureRecognizer(watcher)
        motion.start()
      } else {
        motion.stop()
      }
    }
  }
}

/// Watches without ever recognizing, delaying or cancelling anything.
private final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
  var report: ((_ point: CGPoint, _ moved: CGFloat) -> Void)?
  override init(target: Any?, action: Selector?) {
    super.init(target: target, action: action)
    cancelsTouchesInView = false
    delaysTouchesBegan = false
    delaysTouchesEnded = false
    delegate = self
  }
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    if let touch = touches.first { report?(touch.location(in: nil), 0) }
  }
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    guard let touch = touches.first else { return }
    let point = touch.location(in: nil)
    report?(point, point.y - touch.previousLocation(in: nil).y)
  }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(event) }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(event) }
  private func finish(_ event: UIEvent) {
    let down = event.touches(for: self)?.contains { ![.ended, .cancelled].contains($0.phase) }
    if down != true { state = .failed }
  }
  override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
  override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
  func gestureRecognizer(
    _ recognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
  ) -> Bool { true }
}

/// When Gram last saw you, to choose between his entrance and a glance.
enum GramVisits {
  private static let key = "gramSeen"
  private static let recording = ProcessInfo.processInfo.arguments.contains("--showcase")
  static func stamp() {
    // A recording isn't you.
    if !recording { UserDefaults.standard.set(Date(), forKey: key) }
  }
  static func greeting() -> GramLife.Opening {
    if recording { return .arrive }
    let last = UserDefaults.standard.object(forKey: key) as? Date
    defer { stamp() }
    return GramLife.greeting(now: Date(), last: last, calendar: .current)
  }
}
