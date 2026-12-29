// swiftc Sources/Carry/DiaryClock.swift Sources/Carry/GramRig.swift Tests/GramRigTests.swift -o /tmp/carry-gram && /tmp/carry-gram
import Foundation

@main struct GramRigTests {
  static func run(_ rig: inout GramRig, _ seconds: Double, _ check: (GramPose) -> Void = { _ in }) {
    for _ in 0..<Int((seconds * 60).rounded()) {
      rig.step(1 / 60)
      check(rig.pose)
    }
  }
  /// Every frame must stay near the artwork, whatever happens to him.
  static func sane(_ p: GramPose) {
    precondition(abs(p.width - 1) < 0.12 && abs(p.height - 1) < 0.16, "\(p)")
    precondition(abs(p.lean) < 8 && abs(p.loop) <= 11 && abs(p.hat) < 24, "\(p)")
    precondition(abs(p.eyeX) < 13 && abs(p.eyeY) < 11 && (0...1).contains(p.lid), "\(p)")
    precondition((0...1).contains(p.doze) && (0...1).contains(p.line), "\(p)")
  }
  static func main() {
    for opening in [GramLife.Opening.none, .glance, .sign, .arrive, .ride] {
      var rig = GramRig()
      rig.begin(opening)
      let first = rig.pose
      precondition((first.line == 0) == [.sign, .arrive, .ride].contains(opening))
      precondition((first.lift > 0) == (opening == .arrive))
      precondition((first.travel == 0) == (opening == .ride))
      run(&rig, 3, sane)
      let p = rig.pose
      precondition(p.line == 1 && p.curl == 1 && p.travel == 1 && p.lift == 0)
      precondition(p.marks == [1, 1, 1, 1] && abs(p.pencilTurn) < 0.01)
    }

    // Dictation can interrupt the entrance. The line must be whole at once.
    var rig = GramRig()
    rig.begin(.arrive)
    run(&rig, 0.1)
    rig.skipOpening()
    precondition(rig.pose.line == 1 && rig.pose.lift == 0)

    // Each fidget happens once, then he rests until touched.
    for fidget in [GramLife.Fidget.pencil, .glasses] {
      rig = GramRig()
      rig.fidget = fidget
      rig.begin(.none)
      run(&rig, 19.8) { precondition($0.pencilY == 0 && $0.glasses == 0) }
      var most = 0.0
      run(&rig, 3) { most = max(most, abs($0.pencilY), $0.glasses) }
      precondition(most > 10)
      precondition(!rig.resting)
      run(&rig, 38) { precondition($0.pencilY == 0 && $0.glasses == 0) }
      precondition(rig.resting)
      let asleep = rig.pose
      precondition(abs(asleep.height - 1) < 0.001)
      rig.touch(x: 1, y: 0)
      precondition(!rig.resting)
      run(&rig, 0.4)
      precondition(rig.pose.eyeX > 8)
      run(&rig, 2)
      precondition(abs(rig.pose.eyeX) < 0.5)
    }

    // He drops off at night and any touch wakes him.
    rig = GramRig()
    rig.sleepy = true
    rig.fidget = .pencil
    rig.begin(.glance)
    run(&rig, 4) { precondition($0.doze < 0.01) }
    run(&rig, 26) { precondition($0.pencilY == 0) }
    precondition(rig.pose.doze > 0.95)
    rig.touch(x: 0, y: 1)
    run(&rig, 0.4)
    precondition(rig.pose.doze < 0.02)

    // Frantic use stays in bounds, including slow frames.
    rig = GramRig()
    rig.begin(.arrive)
    for i in 0..<2000 {
      if i % 7 == 0 { rig.pull(i % 2 == 0 ? 60 : -60) }
      if i % 25 == 0 { rig.poke() }
      if i % 11 == 0 { rig.touch(x: 1, y: -1) }
      rig.step(i % 5 == 0 ? 0.4 : 0.016)
      let p = rig.pose
      precondition(p.height > 0.7 && p.height < 1.3 && abs(p.lean) < 12 && abs(p.loop) <= 11, "\(p)")
    }

    // Reduce Motion keeps only the wink.
    rig = GramRig()
    rig.still = true
    rig.begin(.arrive)
    precondition(rig.pose == GramPose() && rig.resting)
    rig.poke()
    precondition(rig.pose.wink == 1 && !rig.resting)
    run(&rig, 1)
    precondition(rig.pose == GramPose() && rig.resting)

    // The full entrance greets a new diary day or a few hours away, not a quick return.
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Denver")!
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
      calendar.date(
        from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    func greeting(_ now: Date, _ last: Date?) -> GramLife.Opening {
      GramLife.greeting(now: now, last: last, calendar: calendar)
    }
    precondition(greeting(at(28, 9), nil) == .arrive)
    precondition(greeting(at(28, 9, 20), at(28, 9)) == .glance)
    precondition(greeting(at(28, 13), at(28, 9)) == .arrive)
    precondition(greeting(at(29, 0, 30), at(28, 23)) == .glance)
    precondition(greeting(at(29, 4, 10), at(29, 3, 50)) == .arrive)
    precondition(greeting(at(28, 9), at(28, 10)) == .arrive)
    precondition([22, 23, 0, 3].allSatisfy(GramLife.late) && ![4, 12, 21].contains(where: GramLife.late))
    print("Gram moves, rests and sleeps correctly.")
  }
}
