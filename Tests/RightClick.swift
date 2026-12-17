import AppKit

@main final class RightTest: NSView {
  static let test = RightTest(frame: NSRect(x: 0, y: 0, width: 400, height: 240))
  var gate = Keyboard()
  var trigger = 0, down = 0, up = 0, nativeRight = 0
  var target = CGPoint.zero
  var origin = CGPoint.zero
  override func mouseDown(with e: NSEvent) { if abs(e.locationInWindow.x - 100) < 2 { down += 1 } }
  override func mouseUp(with e: NSEvent) { if abs(e.locationInWindow.x - 100) < 2 { up += 1 } }
  override func rightMouseDown(with e: NSEvent) { nativeRight += 1 }
  func receive(_ type: CGEventType, _ e: CGEvent) -> Bool {
    if type == .leftMouseDown || type == .leftMouseUp { return consumeMouse(e) }
    guard e.getIntegerValueField(.eventSourceUserData) == 12_345_678 else { return false }
    let result = gate.handle(
      -1, up: type == .rightMouseUp, repeatKey: false, flags: e.flags, active: NSApp.isActive,
      mapped: Bindings.defaults[-1] == 49)
    if result == .trigger {
      trigger += 1
      DispatchQueue.main.async {
        guard self.window?.isKeyWindow == true, unobstructed(self.target, pid: getpid()) else {
          return
        }
        click(self.target, ignoring: -1, stillActive: { NSApp.isActive }) {}
      }
    }
    return result != .pass
  }
  func send(_ type: CGEventType) {
    let e = CGEvent(
      mouseEventSource: nil, mouseType: type, mouseCursorPosition: origin, mouseButton: .right)!
    e.flags = []
    e.setIntegerValueField(.eventSourceUserData, value: 12_345_678)
    e.post(tap: .cghidEventTap)
  }
  static func main() {
    let app = NSApplication.shared
    let tap = CGEvent.tapCreate(
      tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
      eventsOfInterest: 30,
      callback: { _, t, e, _ in RightTest.test.receive(t, e) ? nil : Unmanaged.passUnretained(e) },
      userInfo: nil)!
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    app.setActivationPolicy(.regular)
    let w = NSWindow(contentRect: test.bounds, styleMask: .titled, backing: .buffered, defer: false)
    w.contentView = test
    w.title = "KeyBridge 右键测试"
    let c = NSEvent.mouseLocation
    w.setFrameOrigin(NSPoint(x: c.x - 200, y: c.y - 120))
    w.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
      test.origin = CGEvent(source: nil)!.location
      test.target = CGPoint(
        x: w.frame.minX + 100, y: NSScreen.screens[0].frame.height - w.frame.minY - 120)
      guard w.isKeyWindow, NSApp.isActive, !mouseBusy(), unobstructed(test.origin, pid: getpid()),
        unobstructed(test.target, pid: getpid())
      else { exit(2) }
      test.send(.rightMouseDown)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
        test.send(.rightMouseUp)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
          print(
            "trigger", test.trigger, "left", test.down, test.up, "right leaked", test.nativeRight,
            "held", test.gate.held.count)
          exit(
            test.trigger == 1 && test.down == 1 && test.up == 1 && test.nativeRight == 0
              && test.gate.held.isEmpty ? 0 : 1)
        }
      }
    }
    app.run()
  }
}
