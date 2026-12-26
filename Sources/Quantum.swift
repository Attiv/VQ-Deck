import Foundation

struct Policy: Identifiable {
  let name, kind: String
  let route, choices: [String]
  var id: String { name }
  var current: String? { route.first }
  var editable: Bool { kind == "static" || (kind == "proxy" && name.lowercased() == "proxy") }
  var path: String { route.isEmpty ? "未指定" : route.joined(separator: " → ") }
  static func parse(_ raw: String) throws -> [Self] {
    guard let rows = (raw.json as? Object)?["policies"] as? [Object] else {
      throw Problem("无法识别策略列表。")
    }
    var seen = Set<String>()
    return rows.compactMap { r in
      guard let name = r["name"] as? String, !name.isEmpty, seen.insert(name).inserted else {
        return nil
      }
      var route = r["route"] as? [String] ?? []
      if route.first == name { route.removeFirst() }
      var choices = [String]()
      for key in ["selectable", "candidates"] {
        var tags = Set<String>()
        choices = (r[key] as? [String] ?? []).filter {
          !$0.trimmed.isEmpty && tags.insert($0).inserted
        }
        if !choices.isEmpty { break }
      }
      return Self(name: name, kind: r["type"] as? String ?? "", route: route, choices: choices)
    }
  }
  static func servers(_ names: [String], groups: [Policy]) -> [String] {
    let policies = Set(groups.map(\.name))
    let builtins: Set<String> = [
      "direct", "reject", "proxy", "reject-tinygif", "reject-200", "reject-img", "reject-dict",
      "reject-array",
    ]
    return names.filter { !policies.contains($0) && !builtins.contains($0.lowercased()) }
  }
}

struct Measurement {
  let tag, handshake, total: String
  private(set) var milliseconds: Double?
  static func parse(_ raw: String, requested: [String]) throws -> [Self] {
    guard let root = raw.json else { throw Problem("无法读取测速结果。") }
    var found = [String: Self]()
    func visit(_ v: Any, _ key: String? = nil) {
      if let rows = v as? [Any] {
        for r in rows { visit(r) }
        return
      }
      guard let o = v as? Object else { return }
      let tag = ActivityEntry.value(o, ["server", "tag", "name", "server_tag"])
      let name = tag.isEmpty ? key ?? "" : tag
      if requested.contains(name),
        o["total_milliseconds"] != nil || o["failed"] != nil || o["handshake_milliseconds"] != nil
      {
        func ms(_ k: String) -> String {
          guard let n = o[k] as? NSNumber else { return "—" }
          return n.stringValue + " ms"
        }
        let failed = o["failed"] as? Bool == true
        let duration = (o["total_milliseconds"] as? NSNumber)?.doubleValue
        found[name] = Self(
          tag: name, handshake: ms("handshake_milliseconds"),
          total: failed ? "失败" : ms("total_milliseconds"),
          milliseconds: failed ? nil : duration.flatMap { $0 >= 0 && $0.isFinite ? $0 : nil })
      } else {
        for (k, val) in o { visit(val, k) }
      }
    }
    visit(root)
    for tag in (root as? Object)?["not_servers"] as? [String] ?? [] {
      found[tag] = Self(tag: tag, handshake: "—", total: "非节点")
    }
    guard !found.isEmpty else { throw Problem("未返回可识别的节点耗时。") }
    return requested.map { found[$0] ?? Self(tag: $0, handshake: "—", total: "无结果") }
  }
}

struct Resource: Identifiable, Hashable {
  let type, location, title: String
  var task = false
  var id: String { (task ? "task" : type) + "\n" + location }
  var caption: String {
    if type == "script" { return task ? "任务脚本" : "重写脚本" }
    return ["server_remote": "节点", "filter_remote": "分流", "rewrite_remote": "重写"][type]
      ?? type
  }
  static func parse(_ raw: String) -> [Self] {
    var section = ""
    var result = [Self]()
    var seen = Set<String>()
    for line in raw.split(whereSeparator: \.isNewline) {
      let s = String(line).trimmed
      if s.hasPrefix("[") {
        section = s.lowercased()
        continue
      }
      if section == "[rewrite_local]", !s.hasPrefix("#"), !s.hasPrefix(";"),
        let range = s.range(of: #"\s+url\s+script-[a-z-]+\s+"#, options: .regularExpression)
      {
        let path = String(s[range.upperBound...]).trimmed
        let name = (URLComponents(string: path)?.path as NSString?)?.lastPathComponent
        let r = Self(type: "script", location: path, title: name ?? "重写脚本")
        if !path.isEmpty && seen.insert("rewrite" + r.id).inserted { result.append(r) }
        continue
      }
      guard
        ["[server_remote]", "[filter_remote]", "[rewrite_remote]", "[task_local]"].contains(
          section), !s.hasPrefix("#"), !s.hasPrefix(";"), !s.isEmpty
      else { continue }
      let task = section == "[task_local]"
      var entry = s
      if task {
        // A cron expression can itself contain commas.
        guard
          let range = s.range(
            of: #"^(?:event-\S+|(?:[0-9*/?,\-]+\s+){4,5}[0-9*/?,\-]+)\s+"#,
            options: .regularExpression)
        else { continue }
        entry = String(s[range.upperBound...])
      }
      let parts = entry.components(separatedBy: ",").map(\.trimmed)
      guard let path = parts.first, !path.isEmpty else { continue }
      let u = URLComponents(string: path)
      let tag = parts.dropFirst().first { $0.lowercased().hasPrefix("tag=") }.map {
        String($0.dropFirst(4)).trimmed
      }
      let fallback = task ? (u?.path as NSString?)?.lastPathComponent : u?.host
      let r = Self(
        type: task ? "script" : String(section.dropFirst().dropLast()), location: path,
        title: tag ?? fallback ?? "本地资源", task: task)
      if seen.insert(r.id).inserted { result.append(r) }
    }
    return result
  }
}

struct Engine: Identifiable {
  let index: Int
  let identifier, title: String
  var id: Int { index }
  init?(_ obj: Object) {
    guard let n = obj["engine_index"] as? Int else { return nil }
    index = n
    identifier = obj["engine_identifier"] as? String ?? ""
    let tag = ActivityEntry.value(obj, ["engine_tag", "tag", "engine_type", "type"])
    title = tag.isEmpty ? "脚本 #\(n)" : "\(tag) · #\(n)"
  }
  static func log(_ raw: String) -> String {
    raw.split(whereSeparator: \.isNewline).compactMap {
      Data(base64Encoded: String($0)).map { String(decoding: $0, as: UTF8.self) }
    }.joined(separator: "\n")
  }
}

enum QXCommand {
  case select(Policy, String)
  case latency([String])
  case dns(String, String)
  case clear
  case run(String)
  case task(Resource)
  case stop(Engine)
  case ping(String)
  func request() throws -> (String, Object) {
    switch self {
    case .select(let group, let target):
      guard group.editable, !target.trimmed.isEmpty, target != group.name, target != group.current
      else { throw Problem("请选择其他有效节点，自动策略不能手动切换。") }
      return ("select_policy", ["policy": group.name, "target": target])
    case .latency(let tags):
      guard (1...10).contains(tags.count), Set(tags).count == tags.count,
        tags.allSatisfy({ !$0.trimmed.isEmpty })
      else { throw Problem("每批可测 1 至 10 个节点。") }
      return ("test_latency", ["servers": tags])
    case .dns(let domain, let type):
      var ip = in_addr()
      guard ["", "A", "AAAA"].contains(type), domain.utf8.count <= 253,
        domain.range(
          of: #"^[a-zA-Z0-9_\-]{1,63}(\.[a-zA-Z0-9_\-]{1,63})+$"#, options: .regularExpression)
          != nil, inet_pton(AF_INET, domain, &ip) != 1
      else { throw Problem("请输入完整域名，不含协议或端口。国际域名请使用 xn-- 格式。") }
      var fields = ["domain": domain]
      if !type.isEmpty { fields["type"] = type }
      return ("dns_query", fields)
    case .clear: return ("clear_dns_cache", [:])
    case .run(let code):
      guard !code.trimmed.isEmpty, code.utf8.count <= 32768 else {
        throw Problem("编辑器支持 1 至 32768 字节，较长脚本请使用 QX 已配置任务。")
      }
      return ("run_script", ["script": code])
    case .task(let r):
      guard r.type == "script", r.task, !r.location.isEmpty else { throw Problem("请选择已配置的任务。") }
      return ("run_task", ["path": r.location])
    case .stop(let e):
      guard !e.identifier.isEmpty else { throw Problem("该引擎缺少标识，请刷新。") }
      return ("stop_js_engine", ["engine_identifier": e.identifier])
    case .ping(let peer):
      guard !peer.trimmed.isEmpty else { throw Problem("请输入对端地址。") }
      return ("tailscale_ping", ["address": peer])
    }
  }
}
