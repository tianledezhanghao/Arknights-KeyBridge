import AppKit
import ApplicationServices

let gameID = "com.hypergryph.arknights"
let keys = [49: "Space 暂停", 3: "F 倍速", 14: "E 技能", 12: "Q 撤退", 9: "V 放弃入口"]
let captureKey = 29  // ANSI 0
let escapeKey = 53
let vKey = 9
let order = [49, 3, 9, 14, 12]

struct Profile: Codable {
  let ratio: CGFloat
  var points = [Int: CGPoint]()
  init(_ rect: CGRect) { ratio = rect.width / rect.height }
  func fits(_ rect: CGRect) -> Bool {
    abs(rect.width / rect.height / ratio - 1) <= 0.005
  }
  mutating func record(_ key: Int, at p: CGPoint, in r: CGRect) -> Bool {
    guard fits(r), r.contains(p), keys[key] != nil else { return false }
    let next = CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height)
    guard
      !points.contains(where: {
        $0.key != key && hypot($0.value.x - next.x, $0.value.y - next.y) < 0.005
      })
    else { return false }
    points[key] = next
    return true
  }
  func target(_ key: Int, in r: CGRect) -> CGPoint? {
    guard fits(r), let p = points[key == escapeKey ? vKey : key] else { return nil }
    let t = CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height)
    return r.contains(t) ? t : nil
  }
}

enum Decision { case pass, swallow, trigger }
struct Keyboard {
  var held = Set<Int>()
  mutating func handle(
    _ key: Int, up: Bool, repeatKey: Bool, flags: CGEventFlags, active: Bool,
    calibrating: Bool = false, mapped: Bool? = nil
  )
    -> Decision
  {
    guard
      (calibrating ? keys[key] != nil : (mapped ?? (keys[key] != nil || key == escapeKey)))
        || held.contains(key)
        || (key == captureKey && (calibrating || held.contains(key)))
    else {
      return .pass
    }
    if up { return held.remove(key) != nil && active ? .swallow : .pass }
    if repeatKey { return active && held.contains(key) ? .swallow : .pass }
    held.remove(key)
    guard active,
      !flags.contains(.maskSecondaryFn) || key >= 64,
      flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        .isEmpty
    else { return .pass }
    held.insert(key)
    return .trigger
  }
}

func attr(_ obj: AXUIElement, _ name: String) -> CFTypeRef? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(obj, name as CFString, &value) == .success else { return nil }
  return value
}
func element(_ obj: AXUIElement, _ name: String) -> AXUIElement? {
  guard let v = attr(obj, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
  return (v as! AXUIElement)
}
func frame(_ obj: AXUIElement) -> CGRect? {
  var r = CGRect.zero
  guard let p = attr(obj, "AXPosition"), let s = attr(obj, "AXSize"),
    CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
    AXValueGetValue(p as! AXValue, .cgPoint, &r.origin),
    AXValueGetValue(s as! AXValue, .cgSize, &r.size)
  else { return nil }
  return r
}
func content(_ app: AXUIElement) -> (CGRect, Bool)? {
  guard let w = element(app, "AXFocusedWindow"), let main = element(app, "AXMainWindow"),
    CFEqual(w, main), let outer = frame(w),
    let children = attr(w, "AXChildren") as? [AXUIElement],
    let full = attr(w, "AXFullScreen") as? Bool
  else { return nil }
  let groups = children.filter { attr($0, "AXRole") as? String == "AXGroup" }
    .compactMap(frame).filter {
      $0.width > outer.width * 0.6 && $0.height > outer.height * 0.6
        && outer.insetBy(dx: -2, dy: -2).contains($0)
    }
  guard groups.count == 1 else { return nil }
  return (groups[0], full)
}
func inputBusy(_ app: AXUIElement) -> Bool {
  if let focus = element(app, "AXFocusedUIElement") {
    let role = attr(focus, "AXRole") as? String ?? ""
    if ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role)
      || attr(focus, "AXSelectedTextRange") != nil || attr(focus, "AXEditable") as? Bool == true
    {
      return true
    }
  }
  let windows =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
    as? [[String: Any]] ?? []
  for window in windows {
    guard let pid = window["kCGWindowOwnerPID"] as? Int32,
      let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.lowercased()
    else { continue }
    if id.contains("inputmethod") || id.contains("imklaunchagent") || id.contains("candidatewindow")
    {
      return true
    }
  }
  return false
}
func unobstructed(_ point: CGPoint, pid: pid_t) -> Bool {
  var hit: AXUIElement?
  var owner: pid_t = 0
  guard
    AXUIElementCopyElementAtPosition(
      AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
    let hit, AXUIElementGetPid(hit, &owner) == .success
  else { return false }
  return owner == pid
}

func mouseBusy(except code: Int = 0) -> Bool {
  [CGMouseButton.left, .right, .center].contains { button in
    (code >= 0 || Int(button.rawValue) != -code)
      && CGEventSource.buttonState(.hidSystemState, button: button)
  }
}

// Post at the current cursor position. Only change our own events' destination
// later in the session tap, after the system has processed pointer motion.
private let marker = Int64.random(in: 1...Int64(Int32.max)) << 32
private var sequence: UInt32 = 0
private var pendingClick: (tag: Int64, target: CGPoint, active: () -> Bool, finished: () -> Void)?

private func finishClick(_ tag: Int64) {
  guard let click = pendingClick, click.tag == tag else { return }
  pendingClick = nil
  DispatchQueue.main.async { click.finished() }
}

// Return true only to discard a stale or cancelled synthetic event.
func consumeMouse(_ event: CGEvent) -> Bool {
  let tag = event.getIntegerValueField(.eventSourceUserData)
  guard tag >> 32 == marker >> 32 else { return false }
  guard let click = pendingClick, click.tag == tag else { return true }
  guard click.active() else {
    finishClick(tag)
    return true
  }
  event.location = click.target
  if event.type == .leftMouseUp { finishClick(tag) }
  return false
}

@discardableResult
func click(
  _ target: CGPoint, ignoring button: Int = 0, stillActive: @escaping () -> Bool,
  finished: @escaping () -> Void
)
  -> Bool
{
  guard pendingClick == nil, let source = CGEventSource(stateID: .hidSystemState),
    let current = CGEvent(source: nil)?.location,
    let down = CGEvent(
      mouseEventSource: source, mouseType: .leftMouseDown,
      mouseCursorPosition: current, mouseButton: .left),
    let up = CGEvent(
      mouseEventSource: source, mouseType: .leftMouseUp,
      mouseCursorPosition: current, mouseButton: .left),
    !mouseBusy(except: button), stillActive()
  else { return false }
  sequence &+= 1
  let tag = marker | Int64(sequence)
  pendingClick = (tag, target, stillActive, finished)
  for event in [down, up] {
    event.flags = []
    event.setIntegerValueField(.eventSourceUserData, value: tag)
    event.post(tap: .cghidEventTap)
  }
  // Release the queue if a different tap drops the event. Never retry a click.
  DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) { finishClick(tag) }
  return true
}

struct Capture {
  let point: CGPoint
  let rect: CGRect
  let full: Bool
  func bind(_ key: Int, to profile: inout Profile) -> Bool {
    profile.record(key, at: point, in: rect)
  }
}

// Coordinates retain their original Phase 1 identifiers. Negative codes are mouse buttons.
let actionNames = [49: "暂停 / 继续", 3: "切换倍速", 9: "放弃 / 返回", 14: "释放技能", 12: "撤退干员"]
struct Bindings {
  static let defaults = [49: 49, -1: 49, 3: 3, 14: 14, 12: 12, 9: 9, 53: 9]
  static let storage = "bindings-v2"
  var map = defaults
  init(store: UserDefaults? = nil) {
    if let data = store?.data(forKey: Self.storage),
      let saved = try? JSONDecoder().decode([Int: Int].self, from: data),
      saved.allSatisfy({ Self.supports($0.key) && order.contains($0.value) })
    {
      map = saved
    }
  }
  static func supports(_ k: Int) -> Bool {
    (-31 ... -1).contains(k) || (0...127).contains(k) && !(54...63).contains(k)
  }
  mutating func bind(_ code: Int, to action: Int, replacing old: Int? = nil) -> Bool {
    guard Self.supports(code), order.contains(action), map[code] == nil || code == old else {
      return false
    }
    if let old {
      guard map[old] == action else { return false }
      map.removeValue(forKey: old)
    }
    map[code] = action
    return true
  }
  func save(to store: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(map) { store.set(data, forKey: Self.storage) }
  }
  func inputs(_ action: Int) -> [Int] {
    map.keys.filter { map[$0] == action }.sorted {
      ($0 < 0 ? 128 - $0 : $0) < ($1 < 0 ? 128 - $1 : $1)
    }
  }
}
