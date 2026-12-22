import Charts
import Darwin
import SwiftUI

struct Bytes {
  var down = 0.0, up = 0.0
  static func + (a: Self, b: Self) -> Self { Self(down: a.down + b.down, up: a.up + b.up) }
  func change(from old: Self, seconds: Double = 1) -> Self {
    Self(down: max(0, down - old.down) / seconds, up: max(0, up - old.up) / seconds)
  }
  static func snapshot() -> [String: Self]? {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
    var size = 0
    guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    let ptr = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
    defer { ptr.deallocate() }
    guard sysctl(&mib, 6, ptr, &size, nil, 0) == 0 else { return nil }
    var offset = 0
    var result = [String: Self]()
    while offset + MemoryLayout<if_msghdr>.size <= size {
      let p = ptr.advanced(by: offset)
      let h = p.loadUnaligned(as: if_msghdr.self)
      let length = Int(h.ifm_msglen)
      guard length > 0, offset + length <= size else { return nil }
      offset += length
      guard h.ifm_type == RTM_IFINFO2, length >= MemoryLayout<if_msghdr2>.size,
        h.ifm_flags & IFF_UP != 0
      else { continue }
      let m = p.loadUnaligned(as: if_msghdr2.self)
      var buf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
      guard if_indextoname(UInt32(m.ifm_index), &buf) != nil else { continue }
      let name = String(cString: buf)
      guard
        name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("ppp")
          || name.hasPrefix("bridge")
      else { continue }
      result[name] = Self(down: Double(m.ifm_data.ifi_ibytes), up: Double(m.ifm_data.ifi_obytes))
    }
    return result
  }
}
func unit(_ x: Double) -> String {
  var n = x
  var i = 0
  while n >= 1024 && i < 4 {
    n /= 1024
    i += 1
  }
  return String(format: i == 0 || n >= 100 ? "%.0f" : "%.1f", n) + " "
    + ["B", "KB", "MB", "GB", "TB"][i]
}
struct Tick: Identifiable {
  let id: Date
  let rates: [String: Bytes]
}
@MainActor @Observable final class Monitor {
  var windowOpen = false
  var history = [Tick]()
  var totals = [String: Bytes]()
  var selected = "Mac"
  var range = 60
  var failed = false
  var names = [String]()
  private var last = [String: Bytes]()
  private var lastTime = 0.0
  let start = Date()
  func sample() {
    guard let now = Bytes.snapshot() else {
      failed = true
      return
    }
    failed = false
    let t = ProcessInfo.processInfo.systemUptime
    defer {
      last = now
      lastTime = t
    }
    names = now.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    guard lastTime > 0, t > lastTime else { return }
    var rates = [String: Bytes]()
    for (name, c) in now {
      let delta = c.change(from: last[name] ?? c)
      let rate = c.change(from: last[name] ?? c, seconds: t - lastTime)
      for key in name.hasPrefix("en") ? [name, "Mac"] : [name] {
        rates[key] = (rates[key] ?? Bytes()) + rate
        totals[key] = (totals[key] ?? Bytes()) + delta
      }
    }
    history.append(Tick(id: Date(), rates: rates))
    if history.count > 900 { history.removeFirst() }
  }
}
extension View {
  func panel() -> some View {
    self.padding(16).background(
      Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12)
    )
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.15), lineWidth: 1))
  }
}
struct Overview: View {
  @Bindable var net: Monitor
  let navigate: (Page) -> Void
  @State private var query = ""
  let download = Color.accentColor
  let upload = Color(red: 0, green: 0.68, blue: 0.57)
  var body: some View {
    let end = net.history.last?.id ?? Date()
    let begin = end.addingTimeInterval(-Double(net.range))
    let points = net.history.filter { $0.id >= begin && $0.rates[net.selected] != nil }
    let rate = points.last?.rates[net.selected] ?? Bytes()
    let sum = net.totals[net.selected] ?? Bytes()
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
              Text("实时流量").font(.title2.bold())
              Text("本机网卡 · 每秒采样").foregroundStyle(.secondary)
            }
            Spacer()
            Button("策略组", systemImage: "switch.2") { navigate(.policies) }
            Button("网络活动", systemImage: "list.bullet.rectangle") { navigate(.activity) }
          }
          VStack(spacing: 16) {
            HStack {
              Picker("来源", selection: $net.selected) {
                Text("本机网络 · en*").tag("Mac")
                Divider()
                ForEach(net.names, id: \.self) { Text($0).tag($0) }
                if net.selected != "Mac" && !net.names.contains(net.selected) {
                  Text(net.selected + " · 离线").tag(net.selected)
                }
              }.labelsHidden().fixedSize()
              Spacer()
              Picker("时间范围", selection: $net.range) {
                Text("1 分钟").tag(60)
                Text("5 分钟").tag(300)
                Text("15 分钟").tag(900)
              }.pickerStyle(.segmented).labelsHidden().frame(width: 216)
            }
            Divider()
            HStack {
              metric("下载", "arrow.down", rate.down, sum.down, download)
              Divider().frame(height: 64).padding(.trailing, 20)
              metric("上传", "arrow.up", rate.up, sum.up, upload)
            }
            Chart {
              ForEach(points) { tick in
                let value = tick.rates[net.selected] ?? Bytes()
                AreaMark(x: .value("时间", tick.id), y: .value("下载", value.down))
                  .interpolationMethod(.monotone).foregroundStyle(
                    .linearGradient(
                      colors: [download.opacity(0.21), download.opacity(0.01)], startPoint: .top,
                      endPoint: .bottom))
                LineMark(
                  x: .value("时间", tick.id), y: .value("下载", value.down), series: .value("方向", "下载")
                )
                .interpolationMethod(.monotone).foregroundStyle(download)
                LineMark(
                  x: .value("时间", tick.id), y: .value("上传", value.up), series: .value("方向", "上传")
                )
                .interpolationMethod(.monotone).foregroundStyle(upload)
              }
            }
            .chartXScale(domain: begin...end)
            .chartYScale(
              domain:
                0...max(
                  1024,
                  (points.map { max($0.rates[net.selected]!.down, $0.rates[net.selected]!.up) }
                    .max()
                    ?? 0) * 1.12)
            )
            .chartYAxis {
              AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: StrokeStyle(dash: [4, 4]))
                AxisValueLabel {
                  if let x = v.as(Double.self) { Text(unit(x) + "/s").monospacedDigit() }
                }
              }
            }
            .chartXAxis {
              AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute().second())
              }
            }
            .frame(height: 170)
            .overlay {
              if net.failed {
                Text("无法读取网卡，正在重试")
              } else if net.selected != "Mac" && !net.names.contains(net.selected) {
                Text("所选接口已离线")
              } else if points.count < 2 {
                Text("正在采集网卡流量…").foregroundStyle(.secondary)
              }
            }
          }.panel()
          HStack {
            Text("网络接口").font(.title3.bold())
            Spacer()
            PageSearch(
              prompt: "搜索接口", query: $query,
              onFocus: { proxy.scrollTo("interface-search", anchor: .top) }
            ).frame(maxWidth: 170).id("interface-search")
            Text("本次统计开始于 \(net.start.formatted(date:.omitted,time:.standard))").font(.callout)
              .foregroundStyle(.secondary)
          }
          VStack(spacing: 0) {
            HStack {
              Text("接口").frame(maxWidth: .infinity, alignment: .leading)
              ForEach(["下载速率", "上传速率", "累计流量"], id: \.self) { s in
                Text(s).frame(width: 110, alignment: .trailing)
              }
            }.font(.callout).foregroundStyle(.secondary).padding(.bottom, 8)
            let names = net.names.filter {
              query.isEmpty || $0.localizedCaseInsensitiveContains(query)
            }
            if names.isEmpty { Button("无匹配接口，清除搜索") { query = "" } }
            ForEach(names.sorted { priority($0) > priority($1) }, id: \.self) { name in
              let v = net.history.last?.rates[name] ?? Bytes()
              let total = net.totals[name] ?? Bytes()
              Divider()
              Button {
                net.selected = name
              } label: {
                HStack {
                  Image(systemName: name.hasPrefix("utun") ? "lock.shield" : "network").frame(
                    width: 22
                  ).foregroundStyle(.secondary)
                  Text(name).fontWeight(.medium)
                  if name == net.selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                  Spacer()
                  Text(unit(v.down) + "/s").frame(width: 110, alignment: .trailing)
                  Text(unit(v.up) + "/s").frame(width: 110, alignment: .trailing)
                  Text(unit(total.down + total.up)).frame(width: 110, alignment: .trailing)
                }.monospacedDigit().padding(.vertical, 10).contentShape(Rectangle())
              }.buttonStyle(.plain).help("查看 " + name)
            }
          }.panel()
          Text("本机网络汇总 en 接口，不重复计算隧道。utun 是系统隧道，不一定属于 Quantumult X。").foregroundStyle(.secondary)
            .font(.callout)
        }.padding(20)
      }
    }
  }
  func priority(_ name: String) -> Int { name.hasPrefix("en") ? 2 : name.hasPrefix("utun") ? 1 : 0 }
  func metric(_ title: String, _ icon: String, _ value: Double, _ sum: Double, _ color: Color)
    -> some View
  {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Image(systemName: icon).fontWeight(.bold).foregroundStyle(color).frame(
          width: 23, height: 23
        ).background(color.opacity(0.12), in: Circle())
        Text(title + "速率").foregroundStyle(.secondary)
      }
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(unit(value)).font(.system(size: 27, weight: .semibold, design: .rounded))
          .monospacedDigit()
        Text("/s").font(.headline).foregroundStyle(.secondary)
      }
      Text("累计" + title + "  " + unit(sum)).font(.callout).foregroundStyle(.secondary)
        .monospacedDigit()
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
