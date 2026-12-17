import AppKit

@main struct CheckCalibration {
  static func main() throws {
    let store = UserDefaults(suiteName: "local.lewis.ArknightsKeyBridge")!
    for full in [false, true] {
      guard let data = store.data(forKey: "profile1-\(full)") else { continue }
      let profile = try JSONDecoder().decode(Profile.self, from: data)
      print(full ? "全屏" : "窗口", "宽高比", profile.ratio)
      var seen = [CGPoint]()
      for key in order {
        guard let p = profile.points[key], (0..<1).contains(p.x), (0..<1).contains(p.y)
        else { print("缺失或越界", keys[key]!); exit(1) }
        print(keys[key]!, String(format: "x %.2f%%  y %.2f%%", p.x * 100, p.y * 100))
        seen.append(p)
      }
      guard seen.indices.allSatisfy({ i in
        !seen.prefix(i).contains { hypot($0.x-seen[i].x,$0.y-seen[i].y) < 0.005 }
      }) else { print("存在重叠点，请停用并重新校准"); exit(1) }
      print("五点互异，实际功能仍需游戏内验证")
    }
  }
}
