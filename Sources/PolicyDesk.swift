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
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        PageSearch(prompt: "搜索策略组或节点", query: $query)
        Refresh { Task { await reload() } }
      }.disabled(work.busy)
      if !route.isEmpty {
        Label(route.joined(separator: " → "), systemImage: "arrow.triangle.branch").lineLimit(2)
          .foregroundStyle(.secondary)
      }
      if visible.isEmpty && !work.busy {
        ContentUnavailableView(
          query.isEmpty ? "没有匹配的策略组" : "未找到策略",
          systemImage: "point.3.connected.trianglepath.dotted",
          description: Text(route.isEmpty ? "检查读取权限或调整搜索条件。" : "这条路径中没有可用的策略组。"))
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
        HSplitView {
          List(visible, selection: $selection) { group in
            VStack(alignment: .leading, spacing: 4) {
              Text(group.name).fontWeight(.medium).lineLimit(1)
              Label(
                group.current ?? group.kind,
                systemImage: group.editable ? "arrow.turn.down.right" : "wand.and.stars"
              ).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }.help(group.name + "\n" + group.path).padding(.vertical, 5).tag(group.id)
          }.listStyle(.inset).frame(minWidth: 155, idealWidth: 216, maxWidth: 248)
          if let g = chosen {
            detail(g).frame(
              minWidth: 330, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          } else {
            Text("请选择策略组").frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }.background(Color(nsColor: .controlBackgroundColor)).clipShape(
          RoundedRectangle(cornerRadius: 12)
        ).overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator))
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
        Text((chosen?.name ?? "") + " → " + target + "\n选择会保存在 QX，可能影响该策略组的所有连接。")
      }
  }
  @ViewBuilder func detail(_ g: Policy) -> some View {
    let candidates = g.choices.filter {
      query.isEmpty || g.name.localizedCaseInsensitiveContains(query)
        || g.path.localizedCaseInsensitiveContains(query)
        || $0.localizedCaseInsensitiveContains(query)
    }
    let servers = Policy.servers(candidates, groups: groups)
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(g.name).font(.title2.bold()).lineLimit(2).help(g.name)
        Spacer()
        Text(g.editable ? "手动选择" : g.kind).font(.callout).foregroundStyle(.secondary)
      }
      Label(g.path, systemImage: "arrow.triangle.branch").foregroundStyle(.tint).textSelection(
        .enabled
      ).lineLimit(3).help(g.path)
      Divider()
      if candidates.isEmpty {
        if g.editable && tools.contains("select_policy") {
          HStack {
            TextField("输入完整节点标签", text: $manual).textFieldStyle(.roundedBorder)
            Button("切换…") { pending = manual.trimmed }.disabled(manual.trimmed.isEmpty)
          }
        }
        ContentUnavailableView(
          "没有可列出的候选项", systemImage: "point.3.connected.trianglepath.dotted",
          description: Text(g.kind == "proxy" ? "内置 proxy 不返回候选列表，请填写服务器标签。" : "当前组未提供可用的节点列表。"))
      } else {
        HStack {
          Text("候选项 · \(candidates.count)").font(.headline)
          Spacer()
          if !servers.isEmpty && tools.contains("test_latency") {
            Button("批量测速", systemImage: "speedometer") { test(servers) }
          }
        }
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(candidates, id: \.self) { tag in
              HStack(spacing: 8) {
                Image(systemName: g.current == tag ? "checkmark.circle.fill" : "circle")
                  .foregroundStyle(g.current == tag ? Color.accentColor : Color.secondary)
                Text(tag).lineLimit(1).truncationMode(.middle).help(tag).textSelection(.enabled)
                Spacer(minLength: 4)
                if let m = measured[tag] {
                  Text(m.total).monospacedDigit().help("握手 " + m.handshake)
                }
                if servers.contains(tag) && tools.contains("test_latency") {
                  Button("测速", systemImage: "speedometer") { test([tag]) }.labelStyle(.iconOnly)
                    .buttonStyle(.borderless).help("测量 " + tag)
                }
                if g.editable && tools.contains("select_policy") {
                  if g.current == tag {
                    Text("当前").font(.callout.bold()).foregroundStyle(.tint).frame(width: 48)
                  } else {
                    Button("切换") { pending = tag }.controlSize(.small).frame(width: 48)
                      .accessibilityLabel("切换至 " + tag)
                  }
                }
              }.padding(.horizontal, 8).frame(minHeight: 38).background(
                g.current == tag ? Color.accentColor.opacity(0.09) : .clear,
                in: RoundedRectangle(cornerRadius: 7))
            }
          }
        }
      }
      if !g.editable {
        Text("此组由 QX 自动调度，不能手动切换。").foregroundStyle(.secondary)
      } else if !tools.contains("select_policy") {
        Text("请在 QX 开启「脚本与操作」后重新连接。").foregroundStyle(.secondary)
      } else if g.choices.count >= 100 {
        HStack {
          TextField("输入完整节点标签", text: $manual)
          Button("切换…") { pending = manual.trimmed }.disabled(manual.trimmed.isEmpty)
        }
        Text("QX 最多列出 100 个候选项。").font(.callout)
          .foregroundStyle(.secondary)
      }
    }.padding(16)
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
        work.note = "已测 \(names.count) 个节点 · 显示总耗时，悬停查看握手时间"
      }
    }
  }
}

extension Notification.Name { static let policyUpdated = Notification.Name("VQDeck.policyUpdated") }
