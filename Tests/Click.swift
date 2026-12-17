import AppKit

// Only sends events to this test's own foreground window.
@main final class ClickTest: NSView {
  var expectedX: CGFloat = 0
  var downs = 0, ups = 0, unchanged = 0, sent = 0
  override func mouseDown(with event: NSEvent) {
    precondition(abs(event.locationInWindow.x - expectedX) < 2)
    downs += 1
  }
  override func mouseUp(with event: NSEvent) {
    precondition(abs(event.locationInWindow.x - expectedX) < 2)
    ups += 1
  }
  func run() {
    guard let w = window, w.isKeyWindow, NSApp.isActive, !mouseBusy(),
      let origin = CGEvent(source: nil)?.location
    else {
      finish()
      return
    }
    let center = w.convertPoint(toScreen: NSPoint(x: bounds.midX, y: bounds.midY))
    let target = CGPoint(
      x: center.x + (sent.isMultiple(of: 2) ? -60 : 60),
      y: NSScreen.screens[0].frame.height - center.y)
    guard unobstructed(origin, pid: getpid()), unobstructed(target, pid: getpid()),
      hypot(origin.x - target.x, origin.y - target.y) > 5
    else {
      finish()
      return
    }
    expectedX = bounds.midX + target.x - center.x
    let ok = click(target, stillActive: { NSApp.isActive && w.isKeyWindow }) {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
        guard let p = CGEvent(source: nil)?.location, abs(p.x - origin.x) <= 1,
          abs(p.y - origin.y) <= 1
        else {
          self.finish()
          return
        }
        self.unchanged += 1
        if self.sent == 30 { self.finish() } else { self.run() }
      }
    }
    if ok { sent += 1 } else { finish() }
  }
  func finish() {
    print("sent", sent, "down", downs, "up", ups, "unchanged", unchanged)
    exit(sent == 30 && downs == sent && ups == sent && unchanged == sent ? 0 : 1)
  }
  static func main() {
    let app = NSApplication.shared
    let port = CGEvent.tapCreate(
      tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
      eventsOfInterest: (1 << CGEventType.leftMouseDown.rawValue)
        | (1 << CGEventType.leftMouseUp.rawValue),
      callback: { _, type, e, _ in
        if (type == .leftMouseDown || type == .leftMouseUp) && consumeMouse(e) { return nil }
        return Unmanaged.passUnretained(e)
      }, userInfo: nil)!
    CFRunLoopAddSource(
      CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
    app.setActivationPolicy(.regular)
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 220), styleMask: [.titled],
      backing: .buffered, defer: false)
    let v = ClickTest(frame: w.contentView!.bounds)
    w.contentView = v
    w.title = "KeyBridge 点击测试 · 请保持鼠标静止"
    let cursor = NSEvent.mouseLocation
    w.setFrameOrigin(NSPoint(x: cursor.x - 200, y: cursor.y - 110))
    w.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { v.run() }
    app.run()
  }
}
