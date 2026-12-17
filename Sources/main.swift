import AppKit
import ApplicationServices

final class Launcher: NSObject, NSApplicationDelegate {
  let workspace = NSWorkspace.shared
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  var game: NSRunningApplication?
  var ax: AXUIElement?
  var tap: CFMachPort?
  var keyboard = Keyboard()
  var enabled = true
  var calibrating = false
  var draft: Profile?
  var mode: Bool?
  var capture: Capture?
  let preferences = Preferences()
  var single: Int?
  var termination: NSKeyValueObservation?
  var pending = [(action: Int, input: Int)]()
  var clicking = false
  var generation = 0
  var note = "等待游戏"
  var front: Bool {
    guard let game else { return false }
    return !game.isTerminated && game.isActive
      && workspace.frontmostApplication?.processIdentifier == game.processIdentifier
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
      alert(
        "需要辅助功能权限",
        "在系统设置 → 隐私与安全性 → 辅助功能中允许 KeyBridge 读取窗口、拦截按键和模拟点击。若已开启仍提示，请退出后用减号移除旧条目，再拖入当前 KeyBridge.app，开启并重新打开。"
      )
      return
    }
    let types: [CGEventType] = [
      .keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
      .otherMouseDown, .otherMouseUp, .rightMouseDragged, .otherMouseDragged,
    ]
    let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    guard
      let port = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
        eventsOfInterest: mask,
        callback: { _, type, event, context in
          let owner = Unmanaged<Launcher>.fromOpaque(context!).takeUnretainedValue()
          return owner.consume(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else {
      alert("无法安装键盘监听", "请检查辅助功能授权并重新打开。如果系统提示需要输入监控，请按提示授权后重启。")
      return
    }
    tap = port
    CFRunLoopAddSource(
      CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    workspace.notificationCenter.addObserver(
      self, selector: #selector(changed), name: NSWorkspace.didTerminateApplicationNotification,
      object: nil)
    workspace.notificationCenter.addObserver(
      self, selector: #selector(changed), name: NSWorkspace.didDeactivateApplicationNotification,
      object: nil)
    refresh()
    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: gameID).first {
      attach(running)
    } else if let url = workspace.urlForApplication(withBundleIdentifier: gameID) {
      workspace.openApplication(at: url, configuration: .init()) { app, error in
        DispatchQueue.main.async {
          if let app {
            self.attach(app)
          } else {
            self.alert("无法启动明日方舟", error?.localizedDescription ?? "请检查安装")
          }
        }
      }
    } else {
      alert("未找到明日方舟", "请先安装 App Store 国服 iPad 版。")
    }
  }
  func alert(_ title: String, _ info: String, quit: Bool = true) {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = info
    a.addButton(withTitle: quit ? "退出" : "开始校准")
    NSApp.activate(ignoringOtherApps: true)
    a.runModal()
    if quit { NSApp.terminate(nil) }
  }
  func attach(_ app: NSRunningApplication) {
    guard app.bundleIdentifier == gameID, !app.isTerminated else {
      NSApp.terminate(nil)
      return
    }
    game = app
    termination = app.observe(\.isTerminated, options: [.initial, .new]) { app, _ in
      if app.isTerminated { DispatchQueue.main.async { NSApp.terminate(nil) } }
    }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.06)
    ax = root
    if load(false) == nil && load(true) == nil {
      calibrate()
    } else {
      note = "映射已启用"
      refresh()
      app.activate(options: [])
    }
  }
  @objc func changed(_ n: Notification) {
    guard let game,
      let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      app.processIdentifier == game.processIdentifier
    else { return }
    cancel()
    if n.name == NSWorkspace.didTerminateApplicationNotification { NSApp.terminate(nil) }
  }
  func cancel() {
    generation += 1
    pending.removeAll()
    keyboard.held.removeAll()
    if capture != nil {
      capture = nil
      note = "已取消取点，请重新按 0"
      refresh()
    }
  }
  func load(_ full: Bool) -> Profile? {
    guard let data = UserDefaults.standard.data(forKey: "profile1-\(full)"),
      let p = try? JSONDecoder().decode(Profile.self, from: data), Set(p.points.keys) == Set(order)
    else { return nil }
    return p
  }
  func refresh() {
    status.button?.title =
      !enabled
      ? "舟 · 停" : calibrating ? (capture == nil ? "舟 \(draft?.points.count ?? 0)/5" : "舟 待绑定") : "舟"
    if let single, calibrating { status.button?.title = "舟 重采" + actionNames[single]! }
    status.button?.toolTip = note
    let menu = NSMenu()
    func item(_ title: String, _ action: Selector? = nil) {
      let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      i.target = self
    }
    item(note)
    if calibrating {
      if single == nil {
        for k in order { item((draft?.points[k] == nil ? "○ " : "✓ ") + keys[k]!) }
      }
      item("取消校准并停用", #selector(stopCalibration))
    } else {
      item("快捷键设置…", #selector(settings))
      item(enabled ? "停用映射" : "启用映射", #selector(toggle))
      item("校准五个按钮…", #selector(calibrate))
    }
    item("退出 KeyBridge", #selector(quit))
    status.menu = menu
  }
  @objc func settings() {
    cancel()
    preferences.show(self)
  }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func stopCalibration() {
    calibrating = false
    draft = nil
    toggle()
  }
  @objc func toggle() {
    cancel()
    enabled.toggle()
    note = enabled ? "映射已启用" : "映射已停用"
    refresh()
  }
  @objc func calibrate() { beginCalibration(mode: nil, single: nil) }
  func beginCalibration(mode: Bool?, single: Int?) {
    cancel()
    self.single = single
    self.mode = mode
    draft = single == nil ? nil : mode.flatMap { load($0) }
    enabled = true
    calibrating = true
    if let single, let mode {
      note = "在\(mode ? "全屏" : "窗口")模式悬停「\(actionNames[single]!)」并按 0"
      refresh()
      game?.activate(options: [])
      return
    }
    note = "悬停按 0 取点，再按对应键绑定"
    refresh()
    alert(
      "校准战斗按钮",
      "进入演习，鼠标悬停在按钮中心，按主键盘 0 锁定位置。校准使用下列固定键，与自定义键位无关。看到「舟 待绑定」后，松开 0，再按对应快捷键。每个按钮都要先按 0。\n\nSpace 暂停　F 倍速　V 放弃入口\n手动选中干员后，E 技能　Q 撤退\n\n顺序不限，再按 0 可重新取点。菜单栏「舟」显示进度。第 5 个键只记录，之后立即启用映射。非战斗界面也会点击。",
      quit: false)
    game?.activate(options: [])
  }
  func consume(_ type: CGEventType, _ e: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      cancel()
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return false
    }
    if type == .leftMouseDown || type == .leftMouseUp { return consumeMouse(e) }
    let mouse = type != .keyDown && type != .keyUp
    let key =
      mouse
      ? ((type == .rightMouseDown || type == .rightMouseUp || type == .rightMouseDragged)
        ? -1 : -Int(e.getIntegerValueField(.mouseEventButtonNumber)))
      : Int(e.getIntegerValueField(.keyboardEventKeycode))
    if type == .rightMouseDragged || type == .otherMouseDragged {
      return keyboard.held.contains(key) && front
    }
    let up = type == .keyUp || type == .rightMouseUp || type == .otherMouseUp
    let mapped = preferences.bindings.map[key]
    if !keyboard.held.contains(key) {
      if calibrating {
        guard key == captureKey || (single == nil && keys[key] != nil) else { return false }
      } else if mapped == nil {
        return false
      }
    }
    let cursor = key == captureKey && calibrating && front ? CGEvent(source: nil)?.location : nil
    let action = keyboard.handle(
      key, up: up, repeatKey: !mouse && e.getIntegerValueField(.keyboardEventAutorepeat) != 0,
      flags: e.flags,
      active: enabled && NSApp.modalWindow == nil && preferences.window?.isKeyWindow != true
        && front,
      calibrating: calibrating, mapped: mapped != nil
    )
    guard action == .trigger else { return action == .swallow }
    guard let ax, !inputBusy(ax), front, !mouseBusy(except: key) else {
      keyboard.held.remove(key)
      return false
    }
    if mouse {
      guard let game, let (rect, full) = content(ax), rect.contains(e.location),
        let mapped, let target = load(full)?.target(mapped, in: rect),
        unobstructed(e.location, pid: game.processIdentifier),
        unobstructed(target, pid: game.processIdentifier)
      else {
        keyboard.held.remove(key)
        return false
      }
    }
    let token = generation
    let recording = calibrating
    DispatchQueue.main.async {
      guard token == self.generation, self.front, recording == self.calibrating else { return }
      if recording {
        self.record(key, cursor)
      } else if let mapped {
        self.pending.append((mapped, key))
        self.drain()
      }
    }
    return true
  }
  func warn(_ message: String) {
    note = message
    refresh()
    status.button?.title = "舟 !"
  }
  func record(_ key: Int, _ cursor: CGPoint?) {
    if key == captureKey {
      capture = nil
      guard let ax, let (rect, full) = content(ax), let cursor, rect.contains(cursor), let game,
        unobstructed(cursor, pid: game.processIdentifier), front
      else {
        warn("请在游戏内容区内重新按 0")
        return
      }
      guard mode == nil || mode == full else {
        warn("请切换到所选显示模式再按 0")
        return
      }
      if draft == nil {
        draft = Profile(rect)
        mode = full
      }
      guard mode == full, draft?.fits(rect) == true else {
        warn("请恢复校准时的比例和显示模式")
        return
      }
      capture = Capture(point: cursor, rect: rect, full: full)
      if let single {
        record(single, nil)
        return
      }
      note = "已取点，请按 Space / F / V / E / Q"
      refresh()
      return
    }
    guard let locked = capture, var updated = draft else {
      warn("请先悬停在按钮上按 0")
      return
    }
    capture = nil
    guard locked.bind(key, to: &updated) else {
      warn("位置与其他按键重叠，请重新按 0")
      return
    }
    draft = updated
    let full = locked.full
    note = "已记录 " + keys[key]!
    if let draft, draft.points.count == 5, let data = try? JSONEncoder().encode(draft) {
      UserDefaults.standard.set(data, forKey: "profile1-\(full)")
      calibrating = false
      single = nil
      note = "校准完成，映射已启用"
    }
    refresh()
  }
  func drain() {
    guard !clicking, !pending.isEmpty else { return }
    let job = pending.removeFirst()
    guard front, let ax, let game, !mouseBusy(except: job.input), !inputBusy(ax) else {
      pending.removeAll()
      return
    }
    guard let (rect, full) = content(ax) else {
      pending.removeAll()
      warn("未识别游戏内容区")
      return
    }
    guard let p = load(full)?.target(job.action, in: rect) else {
      pending.removeAll()
      warn("当前比例或显示模式需要校准")
      return
    }
    guard let tap, CGEvent.tapIsEnabled(tap: tap),
      unobstructed(p, pid: game.processIdentifier)
    else {
      pending.removeAll()
      warn("目标被遮挡或无法定位")
      return
    }
    if status.button?.title != "舟" {
      note = "映射已启用"
      refresh()
    }
    let token = generation
    clicking = click(
      p, ignoring: job.input, stillActive: { token == self.generation && self.front }
    ) {
      self.clicking = false
      self.drain()
    }
    if !clicking { pending.removeAll() }
  }
}
let app = NSApplication.shared
let launcher = Launcher()
app.delegate = launcher
app.setActivationPolicy(.accessory)
app.run()
