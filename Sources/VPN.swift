import SwiftUI

struct StatusItem: Identifiable {
  let id = UUID()
  let path: String
  let value: String
  var parts: [String] { path.components(separatedBy: " › ") }
  var key: String { Self.normalize(parts.last ?? "") }
  static func normalize(_ s: String) -> String {
    s.lowercased().filter { $0.isLetter || $0.isNumber }
  }
  static func parse(_ raw: String) -> [Self] {
    func visit(_ obj: Any, path: String, depth: Int) -> [Self] {
      guard depth < 10 else { return [] }
      if let map = obj as? Object {
        return map.keys.sorted().flatMap { k in
          visit(map[k]!, path: path.isEmpty ? k : path + " › " + k, depth: depth + 1)
        }
      }
      if let strings = obj as? [String] {
        return [Self(path: path, value: strings.joined(separator: " → "))]
      }
      if let array = obj as? [Any] {
        return array.enumerated().flatMap { visit($1, path: path + " [\($0)]", depth: depth + 1) }
      }
      if let n = obj as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() {
        return [Self(path: path, value: n.boolValue ? "是" : "否")]
      }
      if let s = obj as? String, let nested = s.json {
        return visit(nested, path: path, depth: depth + 1)
      }
      if obj is NSNull { return [] }
      return [Self(path: path, value: String(describing: obj))]
    }
    if let root = raw.json { return visit(root, path: "", depth: 0) }
    let blocks = raw.split(whereSeparator: \.isNewline).compactMap { String($0).json }
    return blocks.flatMap { visit($0, path: "", depth: 0) }
  }
}
struct FlowItem: Identifiable {
  let id = UUID()
  let name: String
  let type: String
  let rx, tx, downRate, upRate: Double
  init?(_ row: Object) {
    guard let name = row["name"] as? String, let kind = row["type"] as? String,
      let rx = row["rx_transfer"] as? Double, let tx = row["tx_transfer"] as? Double,
      let down = row["rx_current_rate"] as? Double, let up = row["tx_current_rate"] as? Double
    else { return nil }
    self.name = name
    type = kind.uppercased()
    self.rx = rx
    self.tx = tx
    downRate = down
    upRate = up
  }
}
struct VPNReport {
  let time = Date()
  var running: Bool?
  var sectionTitle: String?
  var traffic: [FlowItem] = []
  mutating func includePolicies(_ text: String) {
    guard let rows = (text.json as? Object)?["policies"] as? [Object] else { return }
    policies = rows.compactMap { row in
      guard let name = row["name"] as? String else { return nil }
      var route = row["route"] as? [String] ?? []
      if route.first == name { route.removeFirst() }
      return StatusItem(path: name, value: route.isEmpty ? "暂未选择" : route.joined(separator: " → "))
    }
  }
  mutating func includeTraffic(_ text: String) {
    guard let rows = (text.json as? Object)?["traffic"] as? [Object] else { return }
    traffic = rows.compactMap(FlowItem.init)
    guard !traffic.isEmpty else { return }
    let totals = [
      ("下载速率", traffic.reduce(0) { $0 + $1.downRate }),
      ("上传速率", traffic.reduce(0) { $0 + $1.upRate }),
      ("下载", traffic.reduce(0) { $0 + $1.rx }),
      ("上传", traffic.reduce(0) { $0 + $1.tx }),
    ]
    let extra = totals.filter { pair in !metrics.contains(where: { $0.path == pair.0 }) }
    metrics =
      extra.map { StatusItem(path: $0.0, value: unit($0.1) + ($0.0.hasSuffix("速率") ? "/s" : "")) }
      + metrics
  }
  var subtitle: [String] = []
  var metrics: [StatusItem] = []
  var policies: [StatusItem] = []
  var other: [StatusItem] = []
  var title: String {
    if let sectionTitle { return sectionTitle }
    return switch running {
    case true?: "VPN 已连接"
    case false?: "VPN 未连接"
    case nil: "Quantumult X"
    }
  }
  static func source(_ tool: String) -> String {
    let t = tool.lowercased()
    if t.contains("polic") { return "策略组" }
    if t.contains("traffic") { return "流量统计" }
    if t.contains("memory") { return "内存使用" }
    if t.contains("statistic") { return "运行统计" }
    if ["get_overview", "get_state", "get_status", "get_tunnel_state", "get_vpn_status"].contains(t)
    {
      return "运行概览"
    }
    return tool.replacingOccurrences(of: "_", with: " ").capitalized
  }
  init(_ text: String) {
    if let root = text.json as? Object {
      if root["policies"] is [Object],
        root.keys.allSatisfy({ ["policies", "total", "offset", "limit", "count"].contains($0) })
      {
        includePolicies(text)
        sectionTitle = "策略组"
        subtitle = ["当前路由 · " + String(policies.count) + " 组"]
        return
      }
      if root["traffic"] is [Object],
        root.keys.allSatisfy({ ["traffic", "total", "offset", "limit", "count"].contains($0) })
      {
        includeTraffic(text)
        sectionTitle = "流量统计"
        subtitle = ["Quantumult X · " + String(traffic.count) + " 项"]
        return
      }
    }
    let items = StatusItem.parse(text)
    for item in items {
      let parents = item.parts.dropLast().map(StatusItem.normalize)
      let key = item.key
      let value = item.value
      let policy = parents.firstIndex { $0.contains("polic") || $0 == "策略组" }
      if let policy {
        policies.append(
          StatusItem(path: item.parts.dropFirst(policy + 1).joined(separator: " · "), value: value))
        continue
      }
      let isTunnel = parents.allSatisfy {
        [
          "vpn", "tunnel", "quantumultx", "state", "status", "data", "result", "info",
          "tunnelstate",
        ].contains($0)
      }
      if isTunnel
        && [
          "vpn", "tunnel", "state", "status", "running", "connected", "isrunning", "isconnected",
          "vpnstatus", "vpnstate", "tunnelstate", "tunnelstatus", "vpnconnected", "tunnelrunning",
        ].contains(key)
      {
        switch value.lowercased() {
        case "是", "true", "running", "connected", "active", "on", "已连接", "运行中":
          running = true
          continue
        case "否", "false", "stopped", "disconnected", "inactive", "off", "未连接", "已停止":
          running = false
          continue
        default: break
        }
      }
      if isTunnel && ["mode", "routingmode", "filtermode", "outboundmode"].contains(key) {
        let modes = [
          "rules": "规则分流", "filter": "规则分流", "rule": "规则分流", "direct": "全部直连", "proxy": "全部代理",
        ]
        subtitle.append(modes[value.lowercased()] ?? value)
        continue
      }
      if isTunnel && ["uptimeseconds", "durationseconds", "uptimes"].contains(key),
        let secs = Int(value), secs >= 0
      {
        if parents == ["tunnel"], running == nil && secs > 0 { sectionTitle = "隧道运行中" }
        subtitle.append("运行 " + Duration.seconds(secs).formatted(.time(pattern: .hourMinuteSecond)))
        continue
      }
      var label: String?
      switch key {
      case "download", "downloadbytes", "receivedbytes", "bytesreceived", "rxbytes",
        "totaldownload", "totaldownloadbytes", "downlink", "downloadedbytes", "bytesin", "rx",
        "down", "下载":
        label = "下载"
      case "upload", "uploadbytes", "sentbytes", "bytessent", "txbytes", "totalupload",
        "totaluploadbytes", "uplink", "uploadedbytes", "bytesout", "tx", "up", "上传":
        label = "上传"
      case "memory", "memoryusage", "memorybytes", "memoryusagebytes", "memoryusedbytes",
        "residentmemory", "footprintbytes", "内存":
        label = "内存"
      case "connectioncount", "connections", "activeconnections", "activeconnectioncount":
        label = "连接数"
      case "usedbytes", "usagebytes", "footprint", "residentbytes":
        if parents.contains("memory") { label = "内存" }
      default: break
      }
      if let label, !metrics.contains(where: { $0.path == label }) {
        var readable = value
        if key.contains("bytes"), let amount = Double(value), amount.isFinite, amount >= 0 {
          readable = unit(amount)
        }
        metrics.append(StatusItem(path: label, value: readable))
      } else {
        let labels = [
          "mitm": "HTTPS 解密（MitM）", "httpcapture": "HTTP 抓包", "httpbackend": "HTTP 后端",
          "httpproxy": "HTTP 代理", "rewrite": "重写", "shadowsocksproxy": "Shadowsocks 代理",
          "task": "定时任务", "model": "设备型号", "system": "系统", "systembuild": "系统构建号",
          "systemversion": "系统版本", "version": "QX 版本", "build": "QX 构建号", "network": "网络",
          "interface": "网络接口", "interfaceaddresses": "接口地址", "status": "网络状态", "type": "网络类型",
          "startedat": "启动时间", "loglevel": "日志级别", "peakfootprintbytes": "峰值内存",
        ]
        var display = value
        if parents == ["features"] {
          display = value == "是" ? "已开启" : (value == "否" ? "已关闭" : value)
        }
        if key == "peakfootprintbytes", let bytes = Double(value) { display = unit(bytes) }
        if key == "status" && value == "satisfied" { display = "可用" }
        other.append(StatusItem(path: labels[key] ?? item.path, value: display))
      }
    }
  }
}
struct VPNPanel: View {
  let report: VPNReport
  @Binding var query: String
  var body: some View {
    VStack(spacing: 14) {
      PageSearch(prompt: "搜索流量类别、策略、节点或状态项", query: $query)
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if query.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
              HStack(spacing: 14) {
                Image(
                  systemName: report.running == true || report.title == "隧道运行中"
                    ? "checkmark.shield.fill" : "shield"
                )
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(
                  report.running == true || report.title == "隧道运行中" ? Color.green : Color.secondary
                )
                .frame(width: 52, height: 52).background(.quaternary, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                  Text(report.title).font(.title2.bold())
                  Text(
                    report.subtitle.isEmpty
                      ? (report.running == nil ? "此响应未提供明确的隧道状态" : "Quantumult X")
                      : report.subtitle.joined(separator: "  ·  ")
                  ).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                  Text("更新于").font(.callout).foregroundStyle(.secondary)
                  Text(report.time, style: .time).monospacedDigit()
                }.fixedSize()
              }
              if !report.metrics.isEmpty {
                Divider()
                LazyVGrid(
                  columns: [GridItem(.adaptive(minimum: 122), spacing: 12, alignment: .leading)],
                  alignment: .leading, spacing: 16
                ) {
                  ForEach(report.metrics) { item in
                    VStack(alignment: .leading, spacing: 6) {
                      Label(item.path, systemImage: symbol(item.path)).foregroundStyle(.secondary)
                      Text(item.value).font(.system(size: 21, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(2).help(item.value)
                    }
                  }
                }
              }
            }.panel()
          }
          let flows = report.traffic.filter {
            query.isEmpty || ($0.type + " " + $0.name).localizedCaseInsensitiveContains(query)
          }
          if !flows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
              Text("流量明细").font(.title3.bold())
              Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                  Text("类别").gridColumnAlignment(.leading)
                  Text("下载速率")
                  Text("上传速率")
                  Text("累计下载")
                  Text("累计上传")
                }.font(.callout).foregroundStyle(.secondary)
                ForEach(flows) { row in
                  Divider().gridCellUnsizedAxes(.horizontal)
                  GridRow {
                    HStack(spacing: 6) {
                      Text(row.type).fontWeight(.semibold)
                      Text(row.name).foregroundStyle(.secondary).lineLimit(1).help(row.name)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(unit(row.downRate) + "/s")
                    Text(unit(row.upRate) + "/s")
                    Text(unit(row.rx))
                    Text(unit(row.tx))
                  }.monospacedDigit()
                }
              }.panel()
            }
          }
          if !query.isEmpty || !report.policies.isEmpty || !report.other.isEmpty {
            let matches = report.policies.filter(match)
            let details = report.other.filter(match)
            if matches.isEmpty && details.isEmpty && flows.isEmpty {
              Button("没有匹配结果，清除搜索") { query = "" }
            }
            if !details.isEmpty {
              if !query.isEmpty {
                group("运行详情", details, route: false)
              } else {
                DisclosureGroup("运行详情 · " + String(details.count) + " 项") {
                  group("设备、网络与功能", details, route: false).padding(.top, 12)
                }.font(.body).padding(.horizontal, 4)
              }
            }
            if !matches.isEmpty { group("策略与节点", matches, route: true) }
          } else if report.running == nil && report.metrics.isEmpty && report.subtitle.isEmpty {
            ContentUnavailableView(
              "暂无可展示的状态", systemImage: "waveform.path.ecg",
              description: Text("尝试更换数据源，或点击「原文」检查响应。"))
          }
        }.padding(.bottom, 8).padding(.horizontal, 1)
      }
    }
  }
  func symbol(_ name: String) -> String {
    switch name {
    case "下载", "下载速率": "arrow.down.circle"
    case "上传", "上传速率": "arrow.up.circle"
    case "内存": "memorychip"
    default: "point.3.connected.trianglepath.dotted"
    }
  }
  func match(_ item: StatusItem) -> Bool {
    query.isEmpty || item.path.localizedCaseInsensitiveContains(query)
      || item.value.localizedCaseInsensitiveContains(query)
  }
  func group(_ title: String, _ items: [StatusItem], route: Bool) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(title).font(.title3.bold())
        Text("\(items.count)").foregroundStyle(.secondary).monospacedDigit()
      }
      LazyVStack(spacing: 0) {
        ForEach(items) { item in
          HStack(spacing: 12) {
            Text(item.path).lineLimit(2).help(item.path).textSelection(.enabled).frame(
              maxWidth: .infinity, alignment: .leading)
            if route { Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary) }
            Text(item.value).fontWeight(.medium).multilineTextAlignment(.trailing).textSelection(
              .enabled
            ).lineLimit(2).help(item.value)
              .frame(maxWidth: .infinity, alignment: .trailing)
          }.padding(.vertical, 11)
          if item.id != items.last?.id { Divider() }
        }
      }.padding(.horizontal, 16).padding(.vertical, 4).background(
        Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14)
      )
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(.secondary.opacity(0.15)))
    }
  }
}
