import SwiftUI

enum NodeOrder: String, CaseIterable {
  case original = "默认顺序"
  case latency = "总延迟从低到高"
  case name = "节点名称"

  func sorted(_ tags: [String], using results: [String: Measurement]) -> [String] {
    switch self {
    case .original: tags
    case .name: tags.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    case .latency:
      tags.sorted {
        (results[$0]?.milliseconds ?? .infinity) < (results[$1]?.milliseconds ?? .infinity)
      }
    }
  }
}

extension Policy {
  var suggestsServers: Bool { editable && kind == "proxy" && choices.isEmpty }

  func displayTags(in groups: [Policy]) -> [String] {
    if !choices.isEmpty { return choices }
    guard suggestsServers else { return Array(route.prefix(1)) }
    // The built-in proxy accepts server labels, but QX may omit its candidate list.
    let labels = groups.flatMap { $0.choices + $0.route.suffix(1) }
    var seen = Set<String>()
    return Self.servers(labels, groups: groups).filter {
      !$0.trimmed.isEmpty && seen.insert($0).inserted
    }
  }

  func matchingTags(_ tags: [String], query: String) -> [String] {
    guard !query.isEmpty, !name.localizedCaseInsensitiveContains(query) else { return tags }
    let matchesPath = path.localizedCaseInsensitiveContains(query)
    return tags.filter {
      $0.localizedCaseInsensitiveContains(query) || (matchesPath && $0 == current)
    }
  }

  static func preferred(in groups: [Policy], route: [String]) -> Policy? {
    if !route.isEmpty {
      for tag in route {
        if let group = groups.first(where: { $0.name == tag && $0.editable }) { return group }
      }
      return groups.first
    }
    return groups.first { $0.editable && !$0.choices.isEmpty }
      ?? groups.first { !$0.choices.isEmpty } ?? groups.first
  }
}

struct PolicyGroupList: View {
  let groups: [Policy]
  @Binding var selection: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("策略组").font(.headline)
        Spacer()
        Text(groups.count, format: .number).monospacedDigit().foregroundStyle(.secondary)
      }.padding(.horizontal, 16).padding(.top, 16)
      ScrollViewReader { scroll in
        List(groups, selection: $selection) { group in
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
              Text(group.name).fontWeight(.medium)
              Spacer(minLength: 0)
              if !group.choices.isEmpty {
                Text(group.choices.count, format: .number).monospacedDigit().font(.callout)
                  .fixedSize()
                  .foregroundStyle(.secondary).accessibilityLabel("\(group.choices.count) 个候选项")
              }
            }
            Label(
              group.route.last ?? "未指定",
              systemImage: group.editable ? "arrow.turn.down.right" : "bolt"
            )
            .font(.callout).foregroundStyle(.secondary)
          }.lineLimit(1).truncationMode(.middle).padding(.vertical, 8)
            .help(group.name + " → " + group.path).tag(group.id)
        }.listStyle(.inset).scrollContentBackground(.hidden)
          .onChange(of: selection, initial: true) {
            if let selection { scroll.scrollTo(selection) }
          }
      }
    }.background(Color(nsColor: .windowBackgroundColor))
  }
}

struct NodeRow: View {
  let tag: String
  let child: Policy?
  let server: Bool
  let active: Bool
  let fastest: Bool
  let result: Measurement?
  let baseline: Double?
  let canSwitch: Bool
  let canTest: Bool
  let pick: () -> Void
  let measure: () -> Void
  let openGroup: (() -> Void)?

  private var symbol: String {
    if child != nil { return "arrow.triangle.branch" }
    return server ? "server.rack" : "arrow.triangle.turn.up.right.diamond"
  }

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).frame(width: 20).foregroundStyle(
        active ? Color.accentColor : .secondary
      )
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(tag).font(.body).fontWeight(active ? .semibold : .medium).truncationMode(.middle)
        if let child {
          Text("策略组 · " + child.path).font(.callout).foregroundStyle(.secondary).truncationMode(
            .middle)
        } else if !server {
          Text("内置策略").font(.callout).foregroundStyle(.secondary)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
        .help(tag + (child.map { " → " + $0.path } ?? ""))
      if fastest {
        Label("最快", systemImage: "bolt.fill").foregroundStyle(.primary).font(.callout).fixedSize()
      }
      if server, canTest || result != nil {
        VStack(alignment: .trailing, spacing: 4) {
          Text(result?.total ?? "未测速").font(.body).foregroundStyle(
            result == nil ? Color.secondary : .primary)
          if !active, let value = result?.milliseconds, let baseline {
            let delta = value - baseline
            let difference = abs(delta).formatted(.number.precision(.fractionLength(0...2)))
            Text(delta == 0 ? "与当前相同" : (delta < 0 ? "快 " : "慢 ") + difference + " ms")
              .font(.caption).foregroundStyle(.secondary)
          }
        }.monospacedDigit().fixedSize().help(
          result.map { "握手 " + $0.handshake + " · 总延迟 " + $0.total } ?? "未测速")
      }
      if server && canTest {
        Button(result != nil && result?.milliseconds == nil ? "重试" : "测速", action: measure)
          .accessibilityLabel("测速 " + tag).fixedSize()
      } else if let openGroup {
        Button("查看组", action: openGroup).accessibilityLabel("查看策略组 " + tag).fixedSize()
      }
      if active {
        Label("当前", systemImage: "checkmark.circle.fill").foregroundStyle(.tint)
          .fontWeight(.medium).frame(width: 64)
      } else if canSwitch {
        Button("切换…", action: pick).accessibilityLabel("切换至 " + tag).frame(width: 64)
      }
    }.lineLimit(1).controlSize(.small).padding(.horizontal, 16).frame(minHeight: 48)
      .background(active ? Color.accentColor.opacity(0.08) : .clear)
  }
}
