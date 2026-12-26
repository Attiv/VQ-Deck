import SwiftUI

enum Page: String, Hashable {
  case overview = "流量概览"
  case connections = "活动连接"
  case activity = "网络活动"
  case capture = "HTTP 抓包"
  case policies = "策略组"
  case scripts = "脚本管理"
  case resources = "资源订阅"
  case dns = "DNS 工具"
  case tests = "网络诊断"
  case logs = "运行日志"
  case tail = "Tailscale"
  case state = "VPN 状态"
  case rules = "分流规则"
  case settings = "连接设置"
  static let sections: [(title: String, pages: [Page])] = [
    ("监控", [.overview, .activity, .connections, .capture]),
    ("管理", [.policies, .rules, .resources, .scripts]),
    ("工具", [.dns, .tests, .logs, .tail]),
    ("系统", [.state, .settings]),
  ]
  var symbol: String {
    switch self {
    case .overview: "chart.xyaxis.line"
    case .connections: "arrow.left.arrow.right"
    case .activity: "waveform.path.ecg"
    case .capture: "doc.text.magnifyingglass"
    case .policies: "arrow.triangle.branch"
    case .scripts: "chevron.left.forwardslash.chevron.right"
    case .resources: "square.stack.3d.up"
    case .dns: "globe"
    case .tests: "speedometer"
    case .logs: "terminal"
    case .tail: "circle.grid.3x3.fill"
    case .state: "checkmark.shield"
    case .rules: "slider.horizontal.3"
    case .settings: "gearshape"
    }
  }
}
@main struct VQDeck: App {
  @State private var link = LinkState()
  @State private var monitor = Monitor()
  var body: some Scene {
    Window("VQ Deck", id: "dashboard") { Dashboard(monitor: monitor, link: link) }
      .defaultSize(width: 1140, height: 790)
      .commands {
        SidebarCommands()
        FindCommands()
      }
    MenuBarExtra("VQ Deck", systemImage: "waveform.path.ecg") {
      QuickPanel(link: link, monitor: monitor)
    }.menuBarExtraStyle(.window)
  }
}
@MainActor @Observable final class LinkState {
  var shortcut: Shortcut?
  var source = ""
  var caption: String {
    if client == nil { return busy ? "连接中…" : "未连接 MCP" }
    return tools.contains("select_policy") || tools.contains("run_script")
      ? "已连接 · 可操作" : "已连接 · 只读"
  }
  var client: MCP?
  var tools: [String] = []
  var toolLabels: [String] = []
  var busy = false
  var notice = ""
  var endpoint = ""
  var saved = false
  private var attempted = false
  private let store = ConnectionStore(service: "local.vqdeck.dashboard.mcp")
  func restore(retry: Bool = false) async {
    guard !busy, client == nil, !attempted || retry else { return }
    attempted = true
    do {
      guard let e = try store.load() else {
        saved = false
        return
      }
      saved = true
      await connect(e, remember: false)
    } catch { notice = error.localizedDescription }
  }
  func restoreCurrent() async {
    if let client { await connect(client.endpoint, remember: false) }
  }
  func forget() {
    do {
      try store.remove()
      saved = false
      disconnect()
    } catch { notice = error.localizedDescription }
  }
  func disconnect() {
    shortcut = nil
    client = nil
    tools = []
    toolLabels = []
    notice = ""
    endpoint = ""
  }
  func connect(_ endpoint: Endpoint, remember: Bool = true) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    let server = MCP(endpoint)
    do {
      tools = try await server.connect()
      toolLabels = await server.toolLabels()
      client = server
      self.endpoint = endpoint.url.absoluteString
      notice = ""
      if remember {
        do {
          try store.save(endpoint)
          saved = true
        } catch { notice = "当前连接有效，但新配置未保存。" + error.localizedDescription }
      }
    } catch { notice = error.localizedDescription }
  }
}
struct Dashboard: View {
  @State private var page: Page? = .overview
  @AppStorage("sidebarExpanded") private var sidebarExpanded = false
  let monitor: Monitor
  @Bindable var link: LinkState
  @State private var store = RuleStore()
  @State private var loading = false
  var body: some View {
    @Bindable var store = store
    let columns = Binding<NavigationSplitViewVisibility>(
      get: { sidebarExpanded ? .all : .detailOnly },
      set: { sidebarExpanded = $0 != .detailOnly })
    NavigationSplitView(columnVisibility: columns) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
          Text("VQ Deck").font(.system(size: 18, weight: .bold, design: .rounded))
        }.padding(.leading, 14).padding(.vertical, 8)
        List(selection: $page) {
          ForEach(Page.sections, id: \.title) { section in
            Section(section.title) {
              ForEach(section.pages, id: \.self) { row($0) }
            }
          }
        }.listStyle(.sidebar).environment(\.defaultMinListRowHeight, 26)
        Button {
          page = .settings
        } label: {
          HStack(spacing: 10) {
            Circle().fill(link.client == nil ? Color.secondary : .green).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 3) {
              Text("Quantumult X").fontWeight(.medium)
              Text(link.caption).font(.callout).foregroundStyle(
                .secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
          }.padding(10).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.horizontal, 10).padding(.bottom, 8)
      }.navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 280)
    } detail: {
      HStack(spacing: 0) {
        if !sidebarExpanded {
          DeckRail(page: $page, link: link)
          Divider()
        }
        pageContent
      }.navigationTitle((page ?? .overview).rawValue)
    }.frame(minWidth: 900, minHeight: 600)
      .environment(link)
      .onAppear { monitor.windowOpen = true }
      .onDisappear { monitor.windowOpen = false }
      .sheet(item: $link.shortcut) { s in
        if let client = link.client { ShortcutDesk(shortcut: s, client: client, tools: link.tools) }
      }
      .onChange(of: link.client == nil) { if link.client == nil { store.loadFile() } }
      .disabled(loading)
      .overlay { if loading { ProgressView("正在读取 Quantumult X…").panel() } }
      .sheet(item: $store.editing) { item in Editor(item: item, store: store) }
      .safeAreaInset(edge: .bottom) {
        if !store.notice.isEmpty {
          HStack {
            Label(store.notice, systemImage: "doc.badge.clock")
            Spacer()
            Button("关闭", systemImage: "xmark") { store.notice = "" }.labelStyle(.iconOnly)
              .buttonStyle(.plain)
          }.padding(12).background(.bar)
        }
      }
      .task(id: store.revision) {
        guard store.revision > 0 else { return }
        let expected = store.book
        guard let client = link.client, link.tools.contains("get_configuration") else {
          store.notice = "已写入文件，未连接 QX 或无配置读取权限，无法核对。"
          return
        }
        store.notice = "已写入文件，正在核对 QX 当前配置…"
        for delay in [1, 2, 4] {
          do {
            try await Task.sleep(for: .seconds(delay))
            let current = try Book(await client.read("get_configuration"), requireSection: true)
            try Task.checkCancellation()
            guard client === link.client else { break }
            if current.lines == expected.lines {
              store.notice = "QX 当前配置已包含此次修改。"
              return
            }
          } catch { if Task.isCancelled { return } }
        }
        store.notice = "文件已写入，尚未确认 QX 同步。请检查配置关联或在 QX 重新载入。"
      }
      .alert(
        "操作未完成",
        isPresented: Binding(get: { store.failure != nil }, set: { if !$0 { store.failure = nil } })
      ) {
        Button("好") {}
      } message: {
        Text(store.failure ?? "")
      }
      .task { await link.restore() }
      .task {
        while !Task.isCancelled {
          monitor.sample()
          do { try await Task.sleep(for: .seconds(1)) } catch { break }
        }
      }
  }
  private var pageContent: some View {
    Group {
      switch page ?? .overview {
      case .overview: Overview(net: monitor, navigate: { page = $0 })
      case .rules:
        RuleList(store: store, connected: link.tools.contains("get_configuration")) {
          Task { await readRules() }
        }.task(id: link.endpoint) {
          guard store.editing == nil else { return }
          if link.tools.contains("get_configuration") {
            await readRules()
          } else {
            store.loadFile()
          }
        }
      case .settings: Setup(link: link)
      default:
        if let client = link.client {
          connected(client).id(ObjectIdentifier(client))
        } else {
          ContentUnavailableView {
            Label("连接 Quantumult X", systemImage: "cable.connector")
          } description: {
            Text("在连接设置中连接本机 MCP 服务器。")
          } actions: {
            Button("前往连接设置") { page = .settings }.buttonStyle(.borderedProminent)
          }
        }
      }
    }
    .frame(minWidth: 610, maxWidth: .infinity, minHeight: 510, maxHeight: .infinity)
    .background(Color(nsColor: .windowBackgroundColor))
  }
  @ViewBuilder func connected(_ client: MCP) -> some View {
    let active = page ?? .overview
    switch active {
    case .activity, .capture:
      ActivityPage(
        client: client, tools: link.tools, add: addRule,
        captures: Binding(get: { page == .capture }, set: { page = $0 ? .capture : .activity }))
    case .state, .connections:
      Inspector(
        client: client, tools: link.tools, connections: active == .connections, add: addRule
      ).id(active)
    default:
      Group {
        switch active {
        case .policies: PolicyDesk(client: client, tools: link.tools)
        case .dns: DNSDesk(client: client, tools: link.tools)
        case .tests: NetworkTest(client: client)
        case .scripts: Scripts(link: link, client: client)
        case .logs, .resources: FileDesk(client: client, resources: active == .resources)
        case .tail: TailDesk(client: client, tools: link.tools)
        default: EmptyView()
        }
      }.id(active).padding(20)
    }
  }
  func addRule(_ host: String) {
    Task {
      if link.tools.contains("get_configuration") { await readRules() } else { store.loadFile() }
      if store.failure == nil { store.editing = Rule(target: host) }
    }
  }
  func readRules() async {
    guard let client = link.client, !loading else { return }
    loading = true
    defer { loading = false }
    do {
      let raw = try await client.read("get_configuration")
      try Task.checkCancellation()
      store.display(try Book(raw, requireSection: true), "Quantumult X · 当前配置", live: true)
    } catch {
      guard !Task.isCancelled else { return }
      store.loadFile()
      store.failure = "无法读取 QX。" + error.localizedDescription
    }
  }
  func row(_ p: Page) -> some View {
    Label(p.rawValue, systemImage: p.symbol).padding(.vertical, 1).tag(p)
  }
}
private struct DeckRail: View {
  @Binding var page: Page?
  let link: LinkState
  @State private var hovered: Page?
  var body: some View {
    VStack(spacing: 8) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
        .accessibilityHidden(true)
      ScrollViewReader { scroll in
        ScrollView {
          VStack(spacing: 2) {
            ForEach(Page.sections, id: \.title) { section in
              if section.title != Page.sections.first?.title {
                Divider().frame(width: 36).padding(.vertical, 6)
              }
              ForEach(section.pages, id: \.self) { item in
                let current = item == page
                Button {
                  page = item
                } label: {
                  Image(systemName: item.symbol).font(
                    .system(size: 16, weight: current ? .semibold : .regular)
                  )
                  .foregroundStyle(current ? Color.accentColor : .secondary)
                  .frame(width: 42, height: 35)
                  .background(
                    current
                      ? Color.accentColor.opacity(0.15)
                      : Color.primary.opacity(hovered == item ? 0.06 : 0),
                    in: RoundedRectangle(cornerRadius: 9)
                  )
                  .contentShape(Rectangle())
                }.buttonStyle(.plain).id(item)
                  .onHover { hovered = $0 ? item : nil }
                  .help(item.rawValue).accessibilityLabel(item.rawValue)
                  .accessibilityAddTraits(current ? .isSelected : [])
              }
            }
          }.frame(maxWidth: .infinity)
        }.onChange(of: page, initial: true) { if let page { scroll.scrollTo(page) } }
      }
      Divider().frame(width: 42)
      Button {
        page = .settings
      } label: {
        Circle().fill(link.client == nil ? Color.secondary : .green)
          .frame(width: 9, height: 9).frame(width: 40, height: 28).contentShape(Rectangle())
      }.buttonStyle(.plain).help("Quantumult X · " + link.caption)
        .accessibilityLabel(link.caption + "，打开连接设置")
    }.padding(.vertical, 10).frame(width: 76)
      .background(Color(nsColor: .windowBackgroundColor).overlay(Color.blue.opacity(0.035)))
  }
}

struct Setup: View {
  let link: LinkState
  @State private var address = ""
  @State private var key = ""
  @State private var query = ""
  @State private var confirmForget = false
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Label("Quantumult X", systemImage: "network").font(.title2.bold())
        if !link.notice.isEmpty {
          Label(link.notice, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            .textSelection(.enabled)
        }
        if link.saved {
          HStack {
            Label("已存入本机钥匙串 · 启动时自动连接", systemImage: "key.fill").foregroundStyle(.secondary)
            Spacer()
            if link.client == nil { Button("重新连接") { Task { await link.restore(retry: true) } } }
            Button("忘记连接") { confirmForget = true }
          }.disabled(link.busy)
            .alert("忘记本机连接？", isPresented: $confirmForget) {
              Button("取消", role: .cancel) {}
              Button("忘记并断开", role: .destructive) {
                key = ""
                address = ""
                link.forget()
              }
            } message: {
              Text("从钥匙串移除 VQ Deck 保存的地址和令牌。不会改动 QX 配置文件。")
            }
        }
        if link.client != nil {
          HStack {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 4) {
              Text(link.caption).font(.headline)
              Text(link.endpoint).foregroundStyle(.secondary)
            }
            Spacer()
            Button("断开连接") { link.disconnect() }.disabled(link.busy)
          }.panel()
          HStack {
            Text("MCP 权限").font(.headline)
            Spacer()
            Button("刷新权限", systemImage: "arrow.clockwise") { Task { await link.restoreCurrent() } }
              .disabled(link.busy)
          }
          VStack(spacing: 12) {
            ForEach(
              [
                "list_request_logs", "get_http_capture", "get_configuration", "select_policy",
                "run_script", "clear_dns_cache",
              ], id: \.self
            ) { key in
              let ready = link.tools.contains(key)
              HStack {
                Text(
                  [
                    "list_request_logs": "网络活动与日志", "get_http_capture": "HTTP 抓包",
                    "get_configuration": "配置与资源", "select_policy": "策略切换", "run_script": "脚本执行",
                    "clear_dns_cache": "清空 DNS 缓存",
                  ][key] ?? key)
                Spacer()
                Label(ready ? "已开放" : "未提供", systemImage: ready ? "checkmark.circle.fill" : "lock")
                  .foregroundStyle(ready ? Color.accentColor : Color.secondary)
              }
            }
          }.panel()
          Text("服务器提供的工具 · \(link.tools.count)").font(.headline)
          PageSearch(prompt: "搜索 MCP 工具", query: $query)
          Text(link.toolLabels.joined(separator: "\n").filteredLines(query)).font(
            .system(.body, design: .monospaced)
          )
          .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).panel()
          Text("若未显示所需工具，请在 QX 授权后重新连接。").foregroundStyle(.secondary)
        } else {
          VStack(alignment: .leading, spacing: 16) {
            Text("1.  在 Quantumult X 打开「设置 → 其他设置 → VPN → MCP 服务器」。")
            Text("2.  开启服务器并保留「仅接受本机连接」，按需开启网络活动、配置或脚本与操作权限。")
            Text("3.  点击「复制客户端配置」，回到这里粘贴。")
            Divider()
            Button("粘贴客户端配置", systemImage: "doc.on.clipboard") {
              do {
                let e = try Endpoint.parse(NSPasteboard.general.string(forType: .string) ?? "")
                address = e.url.absoluteString
                key = e.token
                link.notice = ""
              } catch { link.notice = error.localizedDescription }
            }
            Form {
              TextField("地址", text: $address, prompt: Text("http://127.0.0.1:端口/mcp"))
              SecureField("令牌", text: $key, prompt: Text("Bearer Token"))
            }
            HStack {
              Text("成功后将地址和令牌保存到本机钥匙串，下次自动连接。").foregroundStyle(.secondary).font(.callout)
              Spacer()
              if link.busy { ProgressView().controlSize(.small) }
              Button("连接并保存") {
                do {
                  let e = try Endpoint(address, key)
                  Task {
                    await link.connect(e)
                    if link.client != nil { key = "" }
                  }
                } catch { link.notice = error.localizedDescription }
              }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(
                key.isEmpty || address.isEmpty)
            }
          }.panel().disabled(link.busy)
        }
      }.padding(20).frame(maxWidth: 780, alignment: .leading)
    }
  }
}

func destinationHost(_ input: String) -> String? {
  let raw = input.trimmed
  guard !raw.isEmpty else { return nil }
  var address = in6_addr()
  if inet_pton(AF_INET6, raw, &address) == 1 { return raw }
  guard let url = URLComponents(string: raw.contains("://") ? raw : "//" + raw),
    let host = url.host, !host.isEmpty, !host.contains(where: \.isWhitespace), !host.contains(",")
  else { return nil }
  return host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
}
func copyValue(_ text: String) {
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(text, forType: .string)
}
struct DestinationActions: View {
  @Environment(LinkState.self) private var link
  let route: [String]
  let host: String
  let add: (String) -> Void
  var body: some View {
    if !route.isEmpty && link.tools.contains("list_policies") {
      Button("查看或切换策略…", systemImage: "switch.2") {
        link.shortcut = Shortcut(host: host, route: route)
      }
    }
    if link.tools.contains("dns_query"), host.contains("."), Rule(target: host).kind == "host" {
      Button("查询 DNS…", systemImage: "globe") { link.shortcut = Shortcut(host: host) }
    }
    Button("添加到 QX 分流规则…", systemImage: "plus.circle") { add(host) }
    Divider()
    Button("复制目标地址", systemImage: "doc.on.doc") { copyValue(host) }
  }
}
struct Connection: Identifiable {
  let id = UUID()
  let host: String, policy: String, rule: String, raw: String
  static func parse(_ content: String) -> [Self] {
    func unpack(_ value: Any, depth: Int) -> [Self] {
      guard depth < 5 else { return [] }
      if let array = value as? [Any] { return array.flatMap { unpack($0, depth: depth + 1) } }
      guard let obj = value as? Object else { return [] }
      func get(_ aliases: [String]) -> String {
        for k in aliases {
          if let val = obj.first(where: {
            $0.key.lowercased().replacingOccurrences(of: "_", with: "") == k
          })?.value {
            if let s = val as? String, !s.isEmpty { return s }
            if let a = val as? [String] { return a.joined(separator: " → ") }
          }
        }
        return ""
      }
      let host = get([
        "host", "hostname", "domain", "remotehost", "destinationhost", "destination", "address",
        "targetaddress", "serveraddress", "ip", "url",
      ])
      if host.isEmpty { return obj.values.flatMap { unpack($0, depth: depth + 1) } }
      let target = destinationHost(host) ?? host
      return [
        Self(
          host: target,
          policy: get([
            "policy", "policyname", "policyroute", "policychain", "route", "server", "outbound",
          ]),
          rule: get(["rule", "filter", "matchedrule", "matchedfilter"]), raw: pretty(obj))
      ]
    }
    return content.json.map { unpack($0, depth: 0) } ?? []
  }
}
struct Inspector: View {
  let client: MCP
  let tools: [String]
  let connections: Bool
  let add: (String) -> Void
  @State private var selection = ""
  @State private var text = ""
  @State private var rows: [Connection] = []
  @State private var status: VPNReport?
  @State private var error = ""
  @State private var query = ""
  @State private var detail: Connection?
  @State private var selectedRow: UUID?
  @State private var busy = false
  @State private var raw = false
  var available: [String] {
    tools.filter {
      MCP.isReadable($0) && $0 != "get_configuration" && $0.contains("connection") == connections
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if available.isEmpty {
        ContentUnavailableView(
          "未找到可用的读取工具", systemImage: "lock", description: Text("请检查 QX 的读取授权，重新连接后查看「连接设置」中的工具列表。"))
      } else {
        HStack {
          Picker("数据源", selection: $selection) {
            ForEach(available, id: \.self) {
              Text(connections ? "当前连接" : VPNReport.source($0)).tag($0).help($0)
            }
          }.labelsHidden().frame(maxWidth: 265)
          Spacer()
          if !text.isEmpty {
            Toggle(isOn: $raw) {
              Label("原文", systemImage: "chevron.left.forwardslash.chevron.right")
            }.toggleStyle(.button).help("查看接口原文")
          }
          Button("刷新", systemImage: "arrow.clockwise") { Task { await fetch() } }.keyboardShortcut(
            "r")
        }.disabled(busy)
        if busy { ProgressView().controlSize(.small) }
        if !error.isEmpty {
          Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        }
        if !rows.isEmpty && !raw {
          PageSearch(prompt: "搜索连接、规则或策略", query: $query)
          let matches = rows.filter {
            query.isEmpty || $0.raw.localizedCaseInsensitiveContains(query)
          }
          if matches.isEmpty { Button("无匹配结果，清除搜索") { query = "" } }
          Table(matches, selection: $selectedRow) {
            TableColumn("目标") { r in Text(r.host).help(r.host) }
            TableColumn("匹配规则") { r in Text(r.rule).help(r.rule) }
            TableColumn("策略") { r in Text(r.policy).help(r.policy) }
            TableColumn("操作") { r in
              HStack {
                Button("详情", systemImage: "info.circle") {
                  selectedRow = r.id
                  detail = r
                }.labelStyle(.iconOnly).help("查看连接详情")
                Button("添加规则") {
                  selectedRow = r.id
                  add(r.host)
                }
              }.buttonStyle(.borderless)
            }.width(106)
          }
          .contextMenu(forSelectionType: UUID.self) { ids in
            if let row = matches.first(where: { ids.contains($0.id) }) {
              Button("查看连接详情", systemImage: "info.circle") {
                selectedRow = row.id
                detail = row
              }
              DestinationActions(
                route: row.policy.isEmpty ? [] : row.policy.components(separatedBy: " → "),
                host: row.host,
                add: {
                  selectedRow = row.id
                  add($0)
                })
              if !row.rule.isEmpty { Button("复制匹配规则") { copyValue(row.rule) } }
              if !row.policy.isEmpty { Button("复制策略路径") { copyValue(row.policy) } }
            }
          } primaryAction: { ids in
            if let row = matches.first(where: { ids.contains($0.id) }) { detail = row }
          }
          .onChange(of: query) { selectedRow = nil }
        } else if !connections && !raw, let status {
          VPNPanel(report: status, query: $query)
        } else if !text.isEmpty {
          PageSearch(prompt: "搜索原文", query: $query)
          ScrollView {
            Text(text.filteredLines(query)).font(.system(.body, design: .monospaced)).textSelection(
              .enabled
            ).frame(
              maxWidth: .infinity, alignment: .leading)
          }.panel()
        }
        Spacer(minLength: 0)
      }
    }.padding(20)
      .onChange(of: raw) { query = "" }
      .onChange(of: selection) {
        raw = false
        query = ""
      }
      .onAppear {
        selection =
          available.first(where: {
            ["get_connections", "get_overview", "get_state", "get_tunnel_state", "get_status"]
              .contains($0)
          }) ?? available.first ?? ""
      }
      .task(id: selection) { if !selection.isEmpty { await fetch() } }
      .sheet(item: $detail) { row in
        VStack(alignment: .leading, spacing: 16) {
          Text(row.host).font(.headline)
          ScrollView {
            Text(row.raw).textSelection(.enabled).font(.system(.body, design: .monospaced))
          }
          Button("关闭") { detail = nil }.keyboardShortcut(.cancelAction)
        }.padding(24).frame(width: 520, height: 430)
      }
  }
  func fetch() async {
    busy = true
    error = ""
    defer { busy = false }
    do {
      let result = try await client.read(selection)
      text = result.isEmpty ? "暂无数据" : result
      selectedRow = nil
      rows = connections ? Connection.parse(result) : []
      if selection == "get_overview" {
        var report = VPNReport(result)
        if tools.contains("get_traffic"), let traffic = try? await client.read("get_traffic") {
          report.includeTraffic(traffic)
        }
        if tools.contains("list_policies"), let policies = try? await client.read("list_policies") {
          report.includePolicies(policies)
        }
        status = report
      } else {
        status = connections ? nil : VPNReport(result)
      }
    } catch {
      self.error = error.localizedDescription
      text = ""
      rows = []
      status = nil
    }
  }
}
