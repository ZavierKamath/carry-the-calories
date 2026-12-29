import Foundation

/// How Gram's parts sit in one frame, in the units of his 460 × 400 artwork.
struct GramPose: Equatable {
  var width = 1.0, height = 1.0  // breath and squash, from his feet
  var lift = 0.0, lean = 0.0, loop = 0.0, hat = 0.0, glasses = 0.0
  var pencilTurn = 0.0, pencilX = 0.0, pencilY = 0.0
  var eyeX = 0.0, eyeY = 0.0, lid = 0.0, wink = 0.0, doze = 0.0
  var line = 1.0, curl = 1.0, travel = 1.0, pop = 0.0
  var marks = [1.0, 1.0, 1.0, 1.0]
}

/// What Gram does on one screen.
struct GramLife {
  enum Opening {
    case none, glance
    case sign  // finishes the underline
    case arrive  // drops in, then signs
    case ride  // draws a long line across the page
  }
  enum Fidget { case none, pencil, glasses }
  enum Sleep { case never, late, soon }
  var opening = Opening.none
  var fidget = Fidget.none
  var sleep = Sleep.never

  /// Late runs from 10 p.m. to the 4 a.m. page turn.
  static func late(_ hour: Int) -> Bool { hour >= 22 || hour < 4 }

  /// The full entrance is for the first look each day and after a few hours away.
  static func greeting(now: Date, last: Date?, calendar: Calendar) -> Opening {
    guard let last, now >= last, now.timeIntervalSince(last) < 3 * 3600,
      calendar.diaryDay(containing: now) == calendar.diaryDay(containing: last)
    else { return .arrive }
    return .glance
  }
}

private func ease(_ x: Double) -> Double {
  let x = min(1, max(0, x))
  return x * x * (3 - 2 * x)
}
private func settle(_ x: Double) -> Double { 1 - pow(1 - min(1, max(0, x)), 3) }
/// Rises, then falls.
private func hump(_ t: Double, at start: Double, up: Double, down: Double) -> Double {
  t < start ? 0 : t < start + up ? ease((t - start) / up) : 1 - ease((t - start - up) / down)
}

private struct Spring {
  var x = 0.0, v = 0.0, to = 0.0
  let k: Double, c: Double
  init(_ k: Double, _ c: Double) {
    self.k = k
    self.c = c
  }
  mutating func step(_ dt: Double) {
    v += (-k * (x - to) - c * v) * dt
    x += v * dt
  }
}

/// Gram's movement, without any drawing. Advance it with `step` and read `pose`.
struct GramRig {
  static let fidgetAfter = 20.0, restAfter = 60.0
  private(set) var opening = GramLife.Opening.none
  var fidget = GramLife.Fidget.none
  var sleepy = false
  var sleepAfter = 6.0
  var still = false  // Reduce Motion

  private var t = 0.0, quiet = 0.0
  private var poked = -9.0, blinked = -9.0, nextBlink = 2.4
  private var gazed = -9.0, gaze = (x: 0.0, y: 0.0)
  private var landed = true, greeted = true
  private var drag = 0.0, doze = 0.0, nodding = 0.0, breathing = 1.0
  private var eyeX = Spring(420, 34), eyeY = Spring(420, 34), squash = Spring(520, 17)
  private var lean = Spring(190, 15), loop = Spring(210, 8), hat = Spring(320, 13)

  mutating func begin(_ next: GramLife.Opening) {
    opening = next
    t = 0
    quiet = 0
    poked = -9
    blinked = -9
    gazed = -9
    nextBlink = 2.4 + signDelay
    doze = 0
    landed = next != .arrive
    greeted = next == .none
  }
  /// Skips the entrance, for example when dictation opens straight away.
  mutating func skipOpening() {
    guard opening != .none, t < 3 else { return }
    begin(.none)
  }

  /// Direction from his face, each part from -1 to 1.
  mutating func look(x: Double, y: Double) {
    if t - gazed > 0.5 { blink() }
    gaze = (x * 10, y * 8)
    gazed = t
  }
  mutating func touch(x: Double, y: Double) {
    look(x: x, y: y)
    quiet = t
  }
  mutating func pull(_ distance: Double) {
    drag = min(14, max(-14, drag + distance * 0.9))
    quiet = t
  }
  mutating func poke() {
    poked = t
    quiet = t
    blinked = -9
    gaze = (0, 0)
    squash.v += 2.4
    loop.v += 80
    hat.v += 180
  }
  mutating func nudge() {
    squash.v += 1.3
    loop.v += 60
    hat.v += 240
  }
  private mutating func blink() {
    guard t - blinked > 0.25 else { return }
    blinked = t
  }

  /// Time since the pencil started on the line. The other entrances begin a little later.
  private var signDelay: Double {
    switch opening {
    case .arrive: 0.24
    case .ride: 0.97
    default: 0
    }
  }
  private var signs: Bool { opening == .sign || opening == .arrive || opening == .ride }
  private var idle: Double { t - quiet }
  private var fidgeting: Double { fidget == .none || sleepy ? -1 : idle - Self.fidgetAfter }

  /// Nothing will change until he is touched, so the display can stop asking.
  var resting: Bool { still ? t - poked > 0.5 : idle > Self.restAfter }
  /// Small idle movements don't need every frame.
  var lively: Bool { t < 2.6 || idle < 2.5 || (fidgeting > -0.3 && fidgeting < 2.5) }

  mutating func step(_ elapsed: Double) {
    let dt = min(0.05, max(0, elapsed))
    t += dt
    guard !still else { return }

    let sign = t - signDelay
    let watching =
      (signs && sign < 1 && (sign > 0.2 || opening == .ride))
      || (fidget == .pencil && fidgeting > -0.25 && fidgeting < 0.75)
    if t - gazed < 1.3 {
      eyeX.to = gaze.x
      eyeY.to = gaze.y
    } else if watching {
      eyeX.to = -8
      eyeY.to = 7
    } else if opening == .glance, t > 0.2, t < 0.8 {
      eyeX.to = -9
      eyeY.to = -1
    } else {
      eyeX.to = 0
      eyeY.to = 0
    }
    if !greeted, opening == .glance ? t > 0.8 : sign > 1 {
      greeted = true
      if opening == .sign { hat.v += 220 }
      blink()
    }
    if t > nextBlink {
      blink()
      nextBlink = t + (Double.random(in: 0..<1) < 0.15 ? 0.27 : .random(in: 2.6...6))
    }
    if !landed, t > 0.17 {
      landed = true
      squash.v = 2.1
      loop.v = 95
      hat.v = 260
    }

    let riding = opening == .ride && t > 0.36 && t < 1.38
    lean.to = riding ? 3 : min(3.5, max(-3.5, drag * 0.35))
    let before = lean.v
    for _ in 0..<4 {
      let h = dt / 4
      eyeX.step(h)
      eyeY.step(h)
      squash.step(h)
      hat.step(h)
      lean.step(h)
      loop.to = -1.2 * lean.x
      loop.step(h)
    }
    loop.v -= (lean.v - before) * 0.6
    drag *= exp(-9 * dt)
    // Waking eases out of these too, so a touch never makes him jump.
    let soften = 1 - exp(-16 * dt)
    doze += (sleepiness - doze) * soften
    nodding += (nod - nodding) * soften
    breathing += (1 - ease((idle - 50) / 8) - breathing) * soften
  }

  /// His eyes droop, he nods, starts awake once, then really drops off.
  private var nod: Double {
    guard sleepy else { return 0 }
    let u = idle - sleepAfter
    return max(ease((u - 2.2) / 1.8) * (1 - ease((u - 6.6) / 0.16)), ease((u - 9.5) / 2.5))
  }
  private var sleepiness: Double {
    sleepy ? ease((idle - sleepAfter + 0.8) / 0.8) * (0.42 + 0.58 * nod) : 0
  }

  var pose: GramPose {
    var p = GramPose()
    p.wink = t - poked < 0.39 ? 1 : 0
    guard !still else { return p }

    let wave = 2 * Double.pi * t / 4.2
    let breath = (sin(wave) * 0.5 + 0.5) * breathing
    p.height = (1 + 0.017 * breath) * (1 - squash.x) - 0.03 * nodding
    p.width = (1 - 0.007 * breath) * (1 + 0.55 * squash.x)
    p.lean = lean.x - 2.2 * nodding
    p.loop = min(11, max(-11, loop.x + 0.8 * sin(wave - 0.7) * breathing - 5 * nodding))
    p.hat = max(-2, hat.x)
    p.eyeX = eyeX.x
    p.eyeY = eyeY.x
    p.doze = doze
    p.lid = hump(t, at: blinked, up: 0.07, down: 0.13) * (1 - ease(doze * 2))
    if opening == .arrive, t < 0.17 { p.lift = 34 * (1 - pow(t / 0.17, 2)) }
    if opening == .ride { p.travel = ease((t - 0.32) / 1.15) }

    if signs {
      let s = t - signDelay
      let turn = min(1, max(0, (s - 0.5) / 0.34))
      let writing = ease((s - 0.48) / 0.1) * (1 - ease((s - 0.84) / 0.16))
      p.line = ease((s - 0.12) / 0.42)
      p.curl = settle((s - 0.5) / 0.34)
      p.pencilTurn = -15 * writing * cos(turn * .pi * 1.25) * (turn < 1 ? 1 : 0.72)
      p.pencilY = -3 * sin(turn * .pi) * writing
      p.marks = [0.8, 0.85, 0.92, 0.97].map { settle((s - $0) / 0.16) }
    }
    let f = fidgeting
    if f > 0, f < 3 {
      if fidget == .pencil {
        let up = max(hump(f, at: 0, up: 0.1, down: 0.07), hump(f, at: 0.24, up: 0.1, down: 0.07))
        p.pencilX += 5 * up
        p.pencilY -= 15 * up
        p.pencilTurn += 3 * up
        p.pop = max(hump(f, at: 0.17, up: 0.04, down: 0.22), hump(f, at: 0.41, up: 0.04, down: 0.35))
      } else {
        // They slip down his nose. He pushes them back with a little sniff.
        p.glasses = 13 * ease(f / 1.3) * (1 - ease((f - 1.7) / 0.13))
        p.height += 0.02 * hump(f, at: 1.65, up: 0.12, down: 0.3)
      }
    }
    return p
  }
}
