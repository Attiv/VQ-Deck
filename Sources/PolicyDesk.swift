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
  private var visible: [Policy] {
    groups.filter { g in
      guard route.isEmpty || route.contains(g.name) else { return false }
      if query.isEmpty || g.name.localizedCaseInsensitiveContains(query)
        || g.path.localizedCaseInsensitiveContains(query)
      {
        return true
      }
      let tags = compact ? g.choices : g.displayTags(in: groups)
      return tags.contains { $0.localizedCaseInsensitiveContains(query) }
    }
  }
  private var search: some View {
    HStack(spacing: 12) {
      PageSearch(prompt: "搜索策略组或节点", query: $query)
      Refresh { Task { await reload() } }.labelStyle(.iconOnly)
    }
  }
  private func groupPicker(_ matches: [Policy], choice: Binding<String?>) -> some View {
    Picker("策略组", selection: choice) {
      if matches.isEmpty { Text("无匹配项").tag(nil as String?) }
      ForEach(matches) { g in Text(g.name).tag(Optional(g.name)) }
    }.lineLimit(1).truncationMode(.middle).disabled(matches.isEmpty)
  }
  private var empty: some View {
    ContentUnavailableView(
      query.isEmpty ? "没有可用的策略组" : "未找到策略组或节点",
      systemImage: "point.3.connected.trianglepath.dotted",
      description: Text(
        !query.isEmpty ? "试试其他关键词，或清除搜索。" : route.isEmpty ? "检查 QX 的策略读取权限。" : "这条路径中没有可用的策略组。")
    )
    .frame(maxWidth: .infinity, maxHeight: compact ? nil : .infinity)
  }
  var body: some View {
    let matches = visible
    let chosen = matches.first { $0.id == selection } ?? Policy.preferred(in: matches, route: route)
    let choice = Binding<String?>(get: { chosen?.id }, set: { if let id = $0 { selection = id } })
    VStack(alignment: .leading, spacing: 12) {
      if compact {
        search
        if let chosen {
          groupPicker(matches, choice: choice)
          quickSwitch(chosen)
        } else if !work.busy {
          empty
        }
      } else {
        GeometryReader { bounds in
          let wide = bounds.size.width >= 760
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
              if !wide {
                groupPicker(matches, choice: choice).frame(width: 220, alignment: .leading)
              }
              search
            }
            if !route.isEmpty {
              Label(route.joined(separator: " → "), systemImage: "arrow.triangle.branch")
                .lineLimit(2).foregroundStyle(.secondary)
            }
            if let chosen {
              HStack(spacing: 0) {
                if wide {
                  PolicyGroupList(groups: matches, selection: choice)
                    .frame(width: min(260, bounds.size.width * 0.27))
                  Divider()
                }
                detail(chosen)
              }.background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.2)))
            } else if !work.busy {
              empty
            }
          }
        }
      }
      Feedback(work: work)
    }.disabled(work.busy)
      .task { await reload() }
      .onReceive(NotificationCenter.default.publisher(for: .policyUpdated)) { event in
        guard let source = event.object as? MCP, source === client, !work.busy else { return }
        Task { await reload() }
      }
      .onChange(of: quick) { pending = nil }
      .onChange(of: chosen?.id) {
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
  @ViewBuilder private func quickSwitch(_ g: Policy) -> some View {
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
  @ViewBuilder private func detail(_ g: Policy) -> some View {
    let all = g.displayTags(in: groups)
    let candidates = g.matchingTags(all, query: query)
    let servers = Policy.servers(candidates, groups: groups)
    let serverSet = Set(servers)
    let byName = Dictionary(uniqueKeysWithValues: groups.map { ($0.name, $0) })
    let canSwitch = g.editable && tools.contains("select_policy")
    let canTest = tools.contains("test_latency")
    let timings = all.compactMap { measured[$0]?.milliseconds }
    let fastest = timings.count > 1 ? timings.min() : nil
    let current = g.current.flatMap { measured[$0] }
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 12) {
          Text(g.name).font(.title2.weight(.semibold)).truncationMode(.middle).help(g.name)
          Spacer(minLength: 0)
          Label(g.editable ? "手动选择" : "自动选择", systemImage: g.editable ? "hand.tap" : "bolt")
            .foregroundStyle(.secondary).fixedSize().help(g.kind)
        }.lineLimit(1)
        HStack(spacing: 8) {
          Text("当前出口").foregroundStyle(.secondary).fixedSize()
          Text(g.path).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled).help(g.path)
          if let current {
            Text(current.total).monospacedDigit().foregroundStyle(.secondary).fixedSize()
          }
        }
        if !g.editable {
          Text("此组由 QX 自动调度，不能手动切换。").font(.callout).foregroundStyle(.secondary)
        } else if !canSwitch {
          Label("只读 · 在 QX 开启「脚本与操作」后重新连接。", systemImage: "lock")
            .font(.callout).foregroundStyle(.secondary)
        } else if g.choices.isEmpty || g.choices.count >= 100 {
          HStack {
            TextField("输入完整节点标签", text: $manual).textFieldStyle(.roundedBorder)
            Button("切换…") { pending = manual.trimmed }
              .disabled(
                manual.trimmed.isEmpty || manual.trimmed == g.current || manual.trimmed == g.name)
          }
        }
        if g.suggestsServers {
          Text("proxy 未提供候选列表，仅显示策略组和路径中已知的节点。")
            .font(.callout).foregroundStyle(.secondary)
        } else if g.choices.isEmpty {
          Text("QX 未返回此组的候选列表。").font(.callout).foregroundStyle(.secondary)
        } else if g.choices.count >= 100 {
          Text("QX 最多列出 100 个候选项。").font(.callout).foregroundStyle(.secondary)
        }
      }.padding(16)
      Divider()
      if !candidates.isEmpty {
        HStack(spacing: 12) {
          Text(g.suggestsServers ? "已知节点" : g.choices.isEmpty ? "当前选择" : "候选节点").font(.headline)
          Text(candidates.count, format: .number).monospacedDigit().foregroundStyle(.secondary)
          Spacer()
          Picker("排序", selection: $order) {
            ForEach(NodeOrder.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
          }.labelsHidden().fixedSize().help("节点排序")
          if !servers.isEmpty && canTest {
            Button("批量测速", systemImage: "speedometer") { test(servers) }
              .help("测量列表中的 \(servers.count) 个节点")
          }
        }.padding(.horizontal, 16).padding(.vertical, 12)
        Divider()
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(order.sorted(candidates, using: measured), id: \.self) { tag in
              let child = byName[tag]
              let canOpen = child != nil && tag != g.name && (route.isEmpty || route.contains(tag))
              NodeRow(
                tag: tag, child: child, server: serverSet.contains(tag), active: tag == g.current,
                fastest: fastest != nil && measured[tag]?.milliseconds == fastest,
                result: measured[tag], baseline: current?.milliseconds,
                canSwitch: canSwitch && tag != g.name, canTest: canTest,
                pick: { pending = tag }, measure: { test([tag]) },
                openGroup: canOpen
                  ? {
                    query = ""
                    selection = tag
                  } : nil
              ).overlay(alignment: .bottom) { Divider().padding(.leading, 16) }
            }
          }
        }.id(g.id)
      } else {
        Text(all.isEmpty ? "暂无可显示的节点" : "仅匹配到当前出口，未在候选列表中找到该节点。")
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }
  func reload() async {
    await work.run {
      groups = try Policy.parse(await client.read("list_policies"))
      if compact {
        quick = ""
        pending = nil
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
