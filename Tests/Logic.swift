import AppKit

@main struct Logic {
  static func main() throws {
    var keyboard = Keyboard()
    let r = CGRect(x: 26, y: 61, width: 1388, height: 871)
    var profile = Profile(r)
    precondition(keyboard.handle(29, up: false, repeatKey: false, flags: [], active: true) == .pass)
    precondition(
      keyboard.handle(29, up: false, repeatKey: false, flags: [], active: true, calibrating: true)
        == .trigger)
    precondition(
      keyboard.handle(29, up: false, repeatKey: true, flags: [], active: true, calibrating: true)
        == .swallow)
    precondition(
      keyboard.handle(29, up: true, repeatKey: false, flags: [], active: true, calibrating: true)
        == .swallow)
    var trial = Profile(r)
    let locked = Capture(point: CGPoint(x: r.midX, y: r.midY), rect: r, full: false)
    precondition(locked.bind(14, to: &trial))
    precondition(!locked.bind(49, to: &trial))
    precondition(trial.points.count == 1 && trial.points[14] == CGPoint(x: 0.5, y: 0.5))
    precondition(locked.bind(14, to: &trial))
    for (i, k) in order.enumerated() {
      func press(
        _ active: Bool = true, _ flags: CGEventFlags = [], up: Bool = false, repeated: Bool = false
      ) -> Decision {
        keyboard.handle(k, up: up, repeatKey: repeated, flags: flags, active: active)
      }
      for f in [
        CGEventFlags.maskControl, .maskCommand, .maskAlternate, .maskShift, .maskSecondaryFn,
      ] {
        precondition(press(true, f) == .pass && press(up: true) == .pass)
      }
      precondition(press(false) == .pass && press(false, up: true) == .pass)
      precondition(press() == .trigger)
      for _ in 0..<100 { precondition(press(repeated: true) == .swallow) }
      precondition(press(up: true) == .swallow && press(up: true) == .pass)
      precondition(press() == .trigger && press(false, up: true) == .pass)
      precondition(!profile.record(k, at: .zero, in: r))
      precondition(
        profile.record(k, at: CGPoint(x: r.minX + CGFloat(i + 1) * 100, y: r.midY), in: r))
    }
    let saved = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(profile))
    let suite = "KeyBridgeTests." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    var bindings = Bindings(store: store)
    precondition(bindings.inputs(49) == [49, -1] && bindings.inputs(9) == [9, 53])
    precondition(!bindings.bind(-1, to: 3, replacing: 3) && bindings.map[3] == 3)
    precondition(bindings.bind(-2, to: 3) && bindings.bind(-3, to: 14))
    precondition(bindings.bind(11, to: 3, replacing: 3) && bindings.map[3] == nil)
    precondition(!bindings.bind(55, to: 9) && !bindings.bind(11, to: 9))
    bindings.map.removeValue(forKey: 53)
    bindings.save(to: store)
    precondition(Bindings(store: store).map == bindings.map)
    var gate = Keyboard()
    func fire(_ k: Int, up: Bool = false, active: Bool = true, flags: CGEventFlags = []) -> Decision
    {
      gate.handle(
        k, up: up, repeatKey: false, flags: flags, active: active, mapped: bindings.map[k] != nil)
    }
    precondition(fire(53) == .pass && fire(3) == .pass && fire(-1, active: false) == .pass)
    precondition(fire(-1, flags: .maskControl) == .pass && fire(-1, up: true) == .pass)
    for k in [-1, 49, -2, -3, 11] {
      precondition(
        fire(k) == .trigger && fire(k, up: true) == .swallow && fire(k, up: true) == .pass)
    }
    var single = saved
    precondition(locked.bind(49, to: &single))
    precondition(single.points.count == 5 && single.points[49] != saved.points[49])
    for id in order where id != 49 { precondition(single.points[id] == saved.points[id]) }
    print(
      "PASS defaults, right/middle/side buttons, conflict, replace, unbind, persistence, single-point calibration"
    )
    for (i, k) in order.enumerated() {
      let moved = CGRect(x: -1500, y: -20, width: r.width * 0.8, height: r.height * 0.8)
      let t = saved.target(k, in: moved)!
      precondition(abs(t.x - moved.minX - CGFloat(i + 1) * 80) < 0.01 && t.y == moved.midY)
      precondition(saved.target(k, in: CGRect(x: 0, y: 0, width: 1600, height: 900)) == nil)
    }
    precondition(saved.target(53, in: r) == saved.target(9, in: r))
    precondition(!profile.record(53, at: locked.point, in: r))
    precondition(profile.record(9, at: locked.point, in: r))
    precondition(profile.points.count == 5 && profile.target(53, in: r) == locked.point)
    func press(
      _ key: Int, up: Bool = false, repeated: Bool = false, flags: CGEventFlags = [],
      active: Bool = true, calibrating: Bool = false
    ) -> Decision {
      keyboard.handle(
        key, up: up, repeatKey: repeated, flags: flags, active: active, calibrating: calibrating)
    }
    precondition(press(53, calibrating: true) == .pass)
    precondition(press(53, active: false) == .pass)
    precondition(press(53, flags: [.maskCommand, .maskAlternate]) == .pass)
    precondition(press(53) == .trigger && press(9) == .trigger)
    precondition(press(9, up: true) == .swallow && press(53, repeated: true) == .swallow)
    precondition(press(53, up: true) == .swallow)
    print("PASS Esc shares V, independent release, calibration passthrough")
    print(
      "PASS keyboard, repeats, modifiers, focus loss, calibration, JSON, movement, scaling, mismatch"
    )
    if let game = NSRunningApplication.runningApplications(withBundleIdentifier: gameID).first {
      let root = AXUIElementCreateApplication(game.processIdentifier)
      print(
        "Game", game.processIdentifier, "content", content(root) as Any, "inputBusy",
        inputBusy(root))
    }
  }
}
