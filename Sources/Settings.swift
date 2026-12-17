import AppKit
import SwiftUI

func inputName(_ code: Int) -> String {
  if code < 0 { return code == -1 ? "右键" : code == -2 ? "中键" : "侧键 \(-code-2)" }
  let names = [
    "A", "S", "D", "F", "H", "G", "Z", "X", "C", "V", "§", "B", "Q", "W", "E", "R", "Y", "T", "1",
    "2", "3", "4", "6", "5", "=", "9", "7", "−", "8", "0", "]", "O", "U", "[", "I", "P", "Return",
    "L", "J", "’", "K", ";", "\\", ",", "/", "N", "M", ".", "Tab", "Space", "`", "Delete", "Enter",
    "Esc",
  ]
  if names.indices.contains(code) { return names[code] }
  let fn = [
    122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
  ]
  if let i = fn.firstIndex(of: code) { return "F\(i+1)" }
  return [
    123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn",
    117: "⌦", 76: "Enter",
  ][code] ?? "键 \(code)"
}

final class Preferences: NSObject, ObservableObject, NSWindowDelegate {
  @Published var bindings = Bindings(store: .standard)
  @Published var recording: Int?
  @Published var message = ""
  @Published var full = false
  @Published var profiles = [Bool: Profile]()
  var replacing: Int?
  var window: NSWindow?
  var monitor: Any?
  weak var owner: Launcher?
  func show(_ launcher: Launcher) {
    owner = launcher
    full = launcher.ax.flatMap { content($0)?.1 } ?? false
    for mode in [false, true] { profiles[mode] = launcher.load(mode) }
    stop()
    if window == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 580, height: 530), styleMask: [.titled, .closable],
        backing: .buffered, defer: false)
      w.title = "KeyBridge · 快捷键设置"
      w.contentView = NSHostingView(rootView: SettingsView(model: self))
      w.isReleasedWhenClosed = false
      w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
      w.delegate = self
      w.center()
      window = w
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }
  func windowDidResignKey(_ notification: Notification) { stop() }
  func windowWillClose(_ notification: Notification) { stop() }
  func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    recording = nil
    replacing = nil
    message = ""
  }
  func listen(_ action: Int, replacing old: Int? = nil) {
    stop()
    recording = action
    replacing = old
    message = "为「\(actionNames[action]!)」按一个键，或在窗口内按鼠标右键、中键、侧键"
    monitor = NSEvent.addLocalMonitorForEvents(matching: [
      .keyDown, .rightMouseDown, .otherMouseDown,
    ]) { [weak self] event in
      guard let self, self.window?.isKeyWindow == true, event.window === self.window else {
        return event
      }
      if !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
        self.message = "仅支持单键，系统组合键会保留"
        return event
      }
      if event.type == .keyDown && event.isARepeat { return nil }
      let code =
        event.type == .keyDown
        ? Int(event.keyCode) : (event.type == .rightMouseDown ? -1 : -event.buttonNumber)
      if event.modifierFlags.contains(.function) && code < 64 {
        self.message = "请使用不带 Fn 的单键"
        return nil
      }
      if !self.bindings.bind(code, to: action, replacing: self.replacing) {
        if let existing = self.bindings.map[code] {
          self.message = "\(inputName(code)) 已绑定「\(actionNames[existing]!)」，请先移除或换一个键"
        } else {
          self.message = "该键不可用，请换一个键"
        }
        return nil
      }
      self.bindings.save()
      self.stop()
      return nil
    }
  }
}

struct SettingsView: View {
  @ObservedObject var model: Preferences
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("战斗快捷键").font(.title2.bold())
        Spacer()
        Button("恢复默认键位") {
          model.stop()
          model.bindings = Bindings()
          model.bindings.save()
        }
      }
      VStack(spacing: 0) {
        ForEach(order, id: \.self) { action in
          if action != order.first { Divider() }
          HStack(spacing: 8) {
            Text(actionNames[action]!).frame(width: 94, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 6) {
                if model.bindings.inputs(action).isEmpty { Text("未绑定").foregroundStyle(.secondary) }
                ForEach(model.bindings.inputs(action), id: \.self) { code in
                  HStack(spacing: 7) {
                    Button(inputName(code)) { model.listen(action, replacing: code) }.help("替换快捷键")
                    Button {
                      model.stop()
                      model.bindings.map.removeValue(forKey: code)
                      model.bindings.save()
                    } label: {
                      Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    }.help("移除 \(inputName(code))")
                  }.buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 6))
                }
              }
            }
            Button {
              model.listen(action)
            } label: {
              Image(systemName: "plus")
            }.help("添加快捷键")
            Button("重采") { start(action) }.disabled(model.profiles[model.full] == nil).help(
              "仅更新下方所选模式中的这个按钮")
          }.frame(height: 45)
        }
      }.padding(.horizontal, 12).background(.background, in: RoundedRectangle(cornerRadius: 10))
      HStack {
        Text(model.recording == nil ? "点键名替换，点 ＋ 添加。修改自动保存，两个显示模式共用键位。" : model.message)
          .foregroundColor(model.recording == nil ? .secondary : .accentColor).font(.callout)
        Spacer()
        if model.recording != nil { Button("取消") { model.stop() } }
      }.frame(height: 34)
      Divider()
      HStack {
        Text("坐标校准").font(.headline)
        Picker("", selection: $model.full) {
          Text("窗口").tag(false)
          Text("全屏").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 150)
        Text(model.profiles[model.full] == nil ? "未校准" : "已校准").foregroundStyle(.secondary)
        Spacer()
        Button("校准全部…") { start(nil) }
      }
      Text("重采只更新所选模式。切回对应游戏画面后，悬停按钮并按主键盘 0。").font(.callout).foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button("完成") {
          model.window?.close()
          model.owner?.game?.activate(options: [])
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(22).frame(width: 580).background(Color(nsColor: .windowBackgroundColor)).fixedSize(
      horizontal: false, vertical: true)
  }
  func start(_ action: Int?) {
    model.stop()
    model.window?.close()
    model.owner?.beginCalibration(mode: model.full, single: action)
  }
}
