import SwiftUI

@MainActor @Observable final class WorkState {
  var busy = false
  var error = ""
  var note = ""
  func run(_ work: @escaping @MainActor () async throws -> Void) async {
    guard !busy else { return }
    busy = true
    error = ""
    note = ""
    defer { busy = false }
    do { try await work() } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
    }
  }
}
struct Feedback: View {
  let work: WorkState
  var body: some View {
    HStack(spacing: 8) {
      if work.busy {
        ProgressView().controlSize(.small)
        Text("正在请求 QX…")
      } else if !work.error.isEmpty {
        Label(work.error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
          .textSelection(.enabled)
      } else if !work.note.isEmpty {
        Label(work.note, systemImage: "checkmark.circle")
      }
      Spacer(minLength: 0)
    }.font(.callout).foregroundStyle(.secondary).frame(minHeight: 18)
  }
}
struct Refresh: View {
  let action: () -> Void
  var body: some View {
    Button("刷新", systemImage: "arrow.clockwise", action: action).keyboardShortcut("r").help("刷新 ⌘R")
  }
}
struct PolicyDesk: View {
  let client: MCP
  let tools: [String]
  var route: [String] = []
  var compact = false
  @State private var work = WorkState()
  @State private var groups = [Policy]()
  @State private var selection: String?
  @State private var query = ""
  @State private var manual = ""
  @State private var order = NodeOrder.original
  @State private var measured = [String: Measurement]()
  @State private var pending: String?
  @State private var quick = ""
  var visible: [Policy] {
    groups.filter { g in
      (route.isEmpty || route.contains(g.name))
        && (query.isEmpty || g.name.localizedCaseInsensitiveContains(query)
          || ([g.path] + g.choices).contains { $0.localizedCaseInsensitiveContains(query) })
    }
  }
  var chosen: Policy? { visible.first { $0.name == selection } }
  private var search: some View {
    HStack(spacing: 12) {
      PageSearch(prompt: "搜索策略组或节点", query: $query)
      Refresh { Task { await reload() } }.labelStyle(.iconOnly)
    }.disabled(work.busy)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if compact {
        search
      } else {
        HStack(spacing: 16) {
          if visible.isEmpty {
            Spacer()
          } else {
            PolicyTabs(groups: visible, selection: $selection)
          }
          search.frame(width: route.isEmpty ? 252 : 214)
        }.frame(height: 42)
      }
      if !route.isEmpty {
        Label(route.joined(separator: " → "), systemImage: "arrow.triangle.branch").lineLimit(2)
          .foregroundStyle(.secondary)
      }
      if visible.isEmpty && !work.busy {
        ContentUnavailableView(
          query.isEmpty ? "没有匹配的策略组" : "未找到策略",
          systemImage: "point.3.connected.trianglepath.dotted",
          description: Text(route.isEmpty ? "检查读取权限或调整搜索条件。" : "这条路径中没有可用的策略组。")
        )
        .frame(maxWidth: .infinity, maxHeight: compact ? nil : .infinity)
      } else if compact {
        Picker("策略组", selection: $selection) {
          if selection == nil { Text("请选择").tag(nil as String?) }
          ForEach(visible) { g in Text(g.name).tag(Optional(g.name)) }
        }
        if let g = chosen {
          Text(g.path).foregroundStyle(.secondary).lineLimit(2)
          if g.editable {
            if g.choices.isEmpty {
              TextField("服务器标签", text: $quick)
            } else {
              Picker("候选项", selection: $quick) {
                Text("请选择").tag("")
                ForEach(g.choices, id: \.self) { Text($0).tag($0) }
              }
            }
            if let target = pending {
              Text(g.name + " → " + target + " · 将保存至 QX").lineLimit(3)
              HStack {
                Button("取消") { pending = nil }
                Spacer()
                Button("确认切换") {
                  pending = nil
                  submit(g, target)
                }.buttonStyle(.borderedProminent)
              }
            } else {
              Button("切换至所选节点…") { pending = quick.trimmed }.disabled(
                quick.trimmed.isEmpty || quick == g.current || !tools.contains("select_policy"))
            }
          } else {
            Text("由 QX 自动选择").foregroundStyle(.secondary)
          }
        }
      } else {
        if let g = chosen {
          detail(g)
        } else {
          Spacer()
        }
      }
      Feedback(work: work)
    }.disabled(work.busy)
      .task { await reload() }
      .onReceive(NotificationCenter.default.publisher(for: .policyUpdated)) { event in
        guard let source = event.object as? MCP, source === client, !work.busy else { return }
        Task { await reload() }
      }
      .onChange(of: query) { if chosen == nil { selection = visible.first?.name } }
      .onChange(of: quick) { pending = nil }
      .onChange(of: selection) {
        quick = ""
        manual = ""
        pending = nil
      }
      .alert(
        "切换 QX 策略？",
        isPresented: Binding(
          get: { !compact && pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { target in
        Button("取消", role: .cancel) {}
        Button("切换") { if let g = chosen { submit(g, target) } }
      } message: { target in
        Text(
          (chosen?.name ?? "") + "：" + (chosen?.current ?? "未指定") + " → " + target
            + "\n选择会保存在 QX，可能影响该策略组的所有连接。")
      }
  }
  @ViewBuilder func detail(_ g: Policy) -> some View {
    let candidates = g.choices.filter {
      query.isEmpty || g.name.localizedCaseInsensitiveContains(query)
        || g.path.localizedCaseInsensitiveContains(query)
        || $0.localizedCaseInsensitiveContains(query)
    }
    let servers = Policy.servers(candidates, groups: groups)
    let canSwitch = g.editable && tools.contains("select_policy")
    let canTest = tools.contains("test_latency")
    let timings = g.choices.compactMap { measured[$0]?.milliseconds }
    let fastest = timings.count > 1 ? timings.min() : nil
    let current = g.current.flatMap { measured[$0] }
    GeometryReader { bounds in
      let short = bounds.size.height < 510
      let columns = min(3, max(1, Int((bounds.size.width + 12) / 284)))
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          RouteBanner(group: g, result: current, short: short)
          if !candidates.isEmpty {
            HStack(spacing: 12) {
              Text("候选节点").font(.system(size: 16, weight: .semibold))
              Text(candidates.count, format: .number).foregroundStyle(.secondary)
              Spacer()
              Picker("排序", selection: $order) {
                ForEach(NodeOrder.allCases, id: \.self) { mode in
                  Text(mode.rawValue).tag(mode)
                }
              }.labelsHidden().fixedSize().help("节点排序")
              if !servers.isEmpty && canTest {
                Button("批量测速", systemImage: "speedometer") { test(servers) }
                  .buttonStyle(.borderedProminent).controlSize(.large)
              }
            }
            LazyVGrid(
              columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns),
              spacing: 12
            ) {
              ForEach(order.sorted(candidates, using: measured), id: \.self) { tag in
                NodeTile(
                  tag: tag, active: tag == g.current,
                  fastest: fastest != nil && measured[tag]?.milliseconds == fastest,
                  result: measured[tag], baseline: current?.milliseconds,
                  canSwitch: canSwitch, canTest: canTest && servers.contains(tag),
                  pick: { pending = tag }, measure: { test([tag]) })
              }
            }
          } else {
            Text(g.kind == "proxy" ? "内置 proxy 不返回候选列表，请填写服务器标签。" : "当前组未提供可用的节点列表。")
              .foregroundStyle(.secondary)
          }
          if !g.editable {
            Text("此组由 QX 自动调度，不能手动切换。").foregroundStyle(.secondary)
          } else if !canSwitch {
            Text("请在 QX 开启「脚本与操作」后重新连接。").foregroundStyle(.secondary)
          } else if g.choices.isEmpty || g.choices.count >= 100 {
            HStack {
              TextField("输入完整节点标签", text: $manual).textFieldStyle(.roundedBorder)
              Button("切换…") { pending = manual.trimmed }.disabled(manual.trimmed.isEmpty)
            }
            if g.choices.count >= 100 {
              Text("QX 最多列出 100 个候选项。").font(.callout).foregroundStyle(.secondary)
            }
          }
        }.padding(.horizontal, 3).padding(.bottom, 4)
      }.id(g.id)
    }
  }
  func reload() async {
    await work.run {
      groups = try Policy.parse(await client.read("list_policies"))
      if chosen == nil {
        selection =
          route.first { tag in visible.contains { $0.name == tag && $0.editable } }
          ?? visible.first?.name
      }
      work.note = "\(groups.count) 个策略组 · " + Date().formatted(date: .omitted, time: .standard)
    }
  }
  func submit(_ group: Policy, _ target: String) {
    Task {
      await work.run {
        let raw = try await client.execute(.select(group, target))
        guard let result = raw.json as? Object, result["selected"] as? String == target else {
          throw Problem("QX 未确认切换，请刷新策略组。")
        }
        do { groups = try Policy.parse(await client.read("list_policies")) } catch {
          throw Problem("QX 已响应，无法回读，请刷新确认。")
        }
        guard groups.first(where: { $0.id == group.id })?.current == target else {
          throw Problem("回读不一致，请核对 QX 的当前策略。")
        }
        NotificationCenter.default.post(name: .policyUpdated, object: client)
        work.note = group.name + " 已切换至 " + target
      }
    }
  }
  func test(_ names: [String]) {
    Task {
      await work.run {
        for start in stride(from: 0, to: names.count, by: 10) {
          let batch = Array(names.dropFirst(start).prefix(10))
          for m in try Measurement.parse(await client.execute(.latency(batch)), requested: batch) {
            measured[m.tag] = m
          }
        }
        work.note =
          "已测 \(names.count) 个节点 · 悬停查看握手时间 · " + Date().formatted(date: .omitted, time: .standard)
      }
    }
  }
}

extension Notification.Name { static let policyUpdated = Notification.Name("VQDeck.policyUpdated") }
