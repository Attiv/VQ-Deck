import SwiftUI

struct Console: View {
  let text: String
  var empty = "暂无输出"
  var body: some View {
    ScrollView {
      Text(
        text.isEmpty
          ? empty
          : BodyPreview.redact(String(text.prefix(262144))) + (text.count > 262144 ? "\n… 已截断" : "")
      )
      .font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(
        maxWidth: .infinity, alignment: .topLeading
      ).padding(14)
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
      Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10)
    ).overlay(RoundedRectangle(cornerRadius: 10).stroke(.separator))
  }
}

struct DNSRecord: Identifiable {
  let id = UUID()
  let domain, addresses, server, ttl: String
  init(_ o: Object) {
    domain = o["domain"] as? String ?? ""
    addresses = (o["addresses"] as? [String] ?? []).joined(separator: ", ")
    server = o["answer_server"] as? String ?? "—"
    ttl = o["expired"] as? Bool == true ? "过期" : ActivityEntry.value(o, ["ttl"]) + " s"
  }
}
struct DNSDesk: View {
  let client: MCP
  let tools: [String]
  @State var domain = ""
  @State private var family = "ipv4"
  @State private var query = ""
  @State private var records = [DNSRecord]()
  @State private var answer = ""
  @State private var work = WorkState()
  @State private var confirm = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        TextField("查询域名，如 example.com", text: $domain).textFieldStyle(.roundedBorder)
        Picker("记录类型", selection: $family) {
          Text("A").tag("ipv4")
          Text("AAAA").tag("ipv6")
        }.pickerStyle(.segmented).labelsHidden().frame(width: 128)
        Button("查询", systemImage: "magnifyingglass") {
          let name = domain.trimmed
          Task {
            await work.run {
              answer = ""
              let raw = try await client.execute(.dns(name, family == "ipv4" ? "A" : "AAAA"))
              answer = name + "\n" + describe(raw)
            }
          }
        }.buttonStyle(.borderedProminent).disabled(
          domain.trimmed.isEmpty || !tools.contains("dns_query"))
      }
      if !answer.isEmpty {
        ScrollView {
          Text(answer).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 110).panel()
      }
      Divider()
      HStack {
        Text("DNS 缓存").font(.headline)
        PageSearch(prompt: "筛选域名、地址或服务器", query: $query)
        Refresh { Task { await refresh() } }
        Button("清空…") { confirm = true }.disabled(!tools.contains("clear_dns_cache"))
      }
      let hits = records.filter { r in
        query.isEmpty
          || [r.domain, r.addresses, r.server].contains {
            $0.localizedCaseInsensitiveContains(query)
          }
      }
      Table(hits) {
        TableColumn("域名") { r in
          Text(r.domain).help(r.domain).contextMenu {
            Button("填入查询") { domain = r.domain }
            Button("复制域名") { copyValue(r.domain) }
          }
        }
        TableColumn("解析地址") { r in Text(r.addresses).help(r.addresses).textSelection(.enabled) }
        TableColumn("应答服务器", value: \.server)
        TableColumn("TTL", value: \.ttl).width(76)
      }.overlay {
        if hits.isEmpty && !work.busy {
          Text(query.isEmpty ? "没有缓存记录" : "没有匹配的记录").foregroundStyle(.secondary)
        }
      }
      Feedback(work: work)
    }.disabled(work.busy).task(id: family) {
      answer = ""
      records = []
      await refresh()
    }
    .alert("清空全部 QX DNS 缓存？", isPresented: $confirm) {
      Button("取消", role: .cancel) {}
      Button("清空", role: .destructive) {
        Task {
          await work.run {
            _ = try await client.execute(.clear)
            records = []
            answer = ""
            work.note = "已请求清空全部缓存。新查询会再次写入。"
          }
        }
      }
    } message: {
      Text("包括 IPv4 和 IPv6 记录，不限当前筛选。")
    }
  }
  func refresh() async {
    await work.run {
      let data = try await client.records("get_dns_cache", family: family)
      records = (data["records"] as? [Object] ?? []).map(DNSRecord.init)
      work.note = "\(records.count) 条记录" + (data["next_cursor"] == nil ? "" : " · 仅显示前 20 页")
    }
  }
}
func describe(_ raw: String) -> String {
  let labels = [
    "addresses": "地址", "answer_server": "应答服务器", "timed_out": "超时",
    "latency_milliseconds": "延迟 (ms)", "connection": "连接方式", "endpoint": "端点", "domain": "域名",
    "type": "类型",
  ]
  let list = StatusItem.parse(raw)
  return list.isEmpty
    ? raw
    : list.map { item in
      item.parts.map { labels[$0] ?? $0 }.joined(separator: " › ") + "    " + item.value
    }.joined(separator: "\n")
}

struct NetworkTest: View {
  let client: MCP
  @State private var tags = ""
  @State private var work = WorkState()
  @State private var results = [Measurement]()
  @State private var query = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("节点延迟测试").font(.title2.bold())
      Text("使用 QX 的检测地址。每行一个服务器标签，最多 10 个；不会自动切换。").foregroundStyle(.secondary)
      TextEditor(text: $tags).font(.body).frame(height: 110).accessibilityLabel("节点标签")
      HStack {
        PageSearch(prompt: "搜索测速结果", query: $query)
        Button("开始测速", systemImage: "speedometer") {
          let names = tags.split(whereSeparator: \.isNewline).map { String($0).trimmed }
          Task {
            await work.run {
              results = []
              results = try Measurement.parse(
                await client.execute(.latency(names)), requested: names)
              work.note = "已返回 \(results.count) 项结果"
            }
          }
        }.buttonStyle(.borderedProminent).disabled(tags.trimmed.isEmpty)
      }
      Table(results.filter { query.isEmpty || $0.tag.localizedCaseInsensitiveContains(query) }) {
        TableColumn("节点", value: \.tag)
        TableColumn("握手", value: \.handshake)
        TableColumn("总耗时", value: \.total)
      }
      Feedback(work: work)
    }.disabled(work.busy)
  }
}
extension Measurement: Identifiable { var id: String { tag } }
struct TailDesk: View {
  let client: MCP
  let tools: [String]
  @State private var work = WorkState()
  @State private var address = ""
  @State private var status = ""
  @State private var query = ""
  @State private var result = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        TextField("Tailscale 对端地址", text: $address).textFieldStyle(.roundedBorder)
        Button("Ping") {
          let peer = address.trimmed
          Task {
            await work.run {
              result = ""
              result = peer + "\n" + describe(try await client.execute(.ping(peer)))
            }
          }
        }.disabled(address.trimmed.isEmpty || !tools.contains("tailscale_ping"))
      }
      if !result.isEmpty { Text(result).textSelection(.enabled).panel() }
      HStack {
        PageSearch(prompt: "搜索节点或状态", query: $query)
        Refresh { Task { await load() } }
      }
      Console(text: status.filteredLines(query), empty: "未返回节点信息")
      Feedback(work: work)
    }.disabled(work.busy).task { await load() }
  }
  func load() async {
    await work.run { status = describe(pretty(try await client.records("tailscale_status"))) }
  }
}

struct FileDesk: View {
  let client: MCP
  let resources: Bool
  @State private var work = WorkState()
  @State private var catalog = [Resource]()
  @State private var selected: Resource?
  @State private var raw = ""
  @State private var query = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        PageSearch(prompt: resources ? "搜索资源或正文" : "搜索隧道日志", query: $query)
        Refresh { Task { await load() } }
      }
      if resources {
        HStack {
          Picker("资源", selection: $selected) {
            Text("请选择").tag(nil as Resource?)
            ForEach(
              catalog.filter {
                query.isEmpty || $0 == selected || $0.title.localizedCaseInsensitiveContains(query)
              }
            ) { r in
              Text(r.caption + " · " + r.title).tag(Optional(r))
            }
          }.onChange(of: selected) { raw = "" }
          Button("查看缓存") {
            guard let r = selected else { return }
            Task {
              await work.run {
                raw = ""
                let data = try await client.resource(r)
                raw = r.type == "server_remote" ? Self.serverNames(data) : data
                work.note = r.type == "server_remote" ? "仅展示节点标签，不展示凭据。" : "已读取 QX 缓存副本"
              }
            }
          }.disabled(selected == nil)
        }
      }
      Console(text: raw.filteredLines(query), empty: resources ? "选择资源后查看 QX 最近一次缓存的内容。" : "暂无隧道日志")
      Feedback(work: work)
    }.disabled(work.busy).task { await load() }
  }
  static func serverNames(_ s: String) -> String {
    s.split(whereSeparator: \.isNewline).compactMap { line in
      line.split(separator: ",").map { String($0).trimmed }.first {
        $0.lowercased().hasPrefix("tag=")
      }.map { String($0.dropFirst(4)) }
    }.joined(separator: "\n")
  }
  func load() async {
    await work.run {
      if resources {
        catalog = Resource.parse(try await client.read("get_configuration"))
        selected = nil
        raw = ""
        work.note = "\(catalog.count) 项 · 订阅与脚本"
      } else {
        raw = try await client.tunnelLog()
        work.note = "已读取本次隧道日志"
      }
    }
  }
}
