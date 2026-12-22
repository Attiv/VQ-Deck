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

struct PolicyTabs: View {
  let groups: [Policy]
  @Binding var selection: String?

  private func symbol(_ group: Policy) -> String {
    if !group.editable { return "bolt" }
    for (word, icon) in [
      ("媒体", "play.circle"), ("影音", "play.circle"),
      ("开发", "chevron.left.forwardslash.chevron.right"),
      ("通讯", "message"), ("云", "cloud"), ("游戏", "gamecontroller"), ("音乐", "music.note"),
    ] where group.name.contains(word) { return icon }
    return "globe"
  }

  var body: some View {
    HStack(spacing: 12) {
      ScrollViewReader { scroll in
        ScrollView(.horizontal) {
          HStack(spacing: 22) {
            ForEach(groups) { group in
              let active = selection == group.id
              Button {
                selection = group.id
              } label: {
                Label(group.name, systemImage: symbol(group)).fontWeight(
                  active ? .semibold : .medium
                )
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 200)
                .foregroundStyle(active ? Color.accentColor : .secondary)
                .frame(height: 40).contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                  if active { Capsule().fill(.tint).frame(height: 2) }
                }
              }.buttonStyle(.plain).id(group.id).help(group.name + " · " + group.path)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
          }.padding(.horizontal, 3)
        }.scrollIndicators(.hidden)
          .onChange(of: selection, initial: true) {
            if let selection { scroll.scrollTo(selection, anchor: .center) }
          }
      }
      Menu {
        Picker("策略组", selection: $selection) {
          ForEach(groups) { group in Text(group.name).tag(Optional(group.id)) }
        }.pickerStyle(.inline)
      } label: {
        Image(systemName: "chevron.down.circle")
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("所有策略组").accessibilityLabel("所有策略组")
    }.frame(height: 42)
  }
}

struct RouteBanner: View {
  let group: Policy
  let result: Measurement?
  let short: Bool

  private static let tokyoArt = NSImage(named: "Tokyo")
  private static let skylineArt = NSImage(named: "Skyline")

  var body: some View {
    let exit = group.route.last ?? "未指定"
    let tokyo = ["东京", "東京", "Tokyo"].contains { exit.localizedCaseInsensitiveContains($0) }
    HStack {
      VStack(alignment: .leading, spacing: short ? 6 : 12) {
        HStack(spacing: 10) {
          Text(group.name + "　/　当前出口").lineLimit(1).truncationMode(.middle)
          Text(group.editable ? "手动选择" : "自动选择").font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 6)).fixedSize()
            .help(group.kind)
        }.foregroundStyle(.white.opacity(0.9))
        Text(exit).font(.system(size: short ? 24 : 32, weight: .semibold))
          .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        if group.route.count > 1 {
          Label(group.path, systemImage: "arrow.triangle.branch")
            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        } else if let result {
          HStack(spacing: 10) {
            Text("总延迟").opacity(0.8)
            Text(result.total).font(.title3.weight(.semibold))
            Rectangle().fill(.white.opacity(0.35)).frame(width: 1, height: 13)
            Text("握手").opacity(0.8)
            Text(result.handshake).font(.title3.weight(.semibold))
          }.monospacedDigit().lineLimit(1)
        } else {
          Text(group.current == nil ? "暂无出口" : "未测速").foregroundStyle(.white.opacity(0.8))
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      Color.clear.frame(maxWidth: .infinity)
    }.padding(.horizontal, short ? 20 : 28)
      .frame(height: short ? 116 : 176)
      .foregroundStyle(.white)
      .background {
        Color(red: 0.07, green: 0.15, blue: 0.32)
        if let art = tokyo ? Self.tokyoArt : Self.skylineArt {
          Image(nsImage: art).resizable().accessibilityHidden(true)
        }
      }.clipShape(RoundedRectangle(cornerRadius: 12))
      .help(group.name + " → " + group.path)
  }
}

struct NodeTile: View {
  let tag: String
  let active: Bool
  let fastest: Bool
  let result: Measurement?
  let baseline: Double?
  let canSwitch: Bool
  let canTest: Bool
  let pick: () -> Void
  let measure: () -> Void
  @State private var hovered = false

  @Environment(\.colorScheme) private var scheme
  private var fasterColor: Color {
    scheme == .dark ? .mint : Color(red: 0.02, green: 0.44, blue: 0.33)
  }
  private var color: Color { active ? .accentColor : .primary }
  private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12) }
  private var retry: Bool { result != nil && result?.milliseconds == nil }
  private var selectable: Bool { canSwitch && !active }

  @ViewBuilder private var content: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        if tag.first?.isEmojiFlag != true {
          Image(systemName: canTest ? "server.rack" : "arrow.triangle.branch")
            .foregroundStyle(.secondary).accessibilityHidden(true)
        }
        Text(tag).font(.system(size: 15, weight: .semibold)).foregroundStyle(color)
          .lineLimit(1).truncationMode(.middle)
        if active || fastest {
          HStack(spacing: 3) {
            if active { Image(systemName: "checkmark") }
            Text(active ? "当前" : "最快")
          }.font(.system(size: 11, weight: .semibold))
            .foregroundStyle(active ? Color.accentColor : fasterColor)
            .padding(.vertical, 3).padding(.horizontal, 6)
            .background(
              (active ? Color.accentColor : fasterColor).opacity(0.13),
              in: RoundedRectangle(cornerRadius: 6)
            )
            .fixedSize()
        }
        Spacer(minLength: 0)
      }.padding(.trailing, canTest ? 30 : 0)
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        if let result {
          if let value = result.milliseconds {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
              Text(value, format: .number.precision(.fractionLength(0...2))).font(
                .system(size: 23, weight: .semibold))
              Text("ms").font(.callout)
            }.foregroundStyle(color)
          } else {
            Text(result.total).foregroundStyle(.orange).font(.headline)
          }
        } else {
          Text(canTest ? "未测速" : "—").foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        if selectable && hovered {
          Text("切换…").foregroundStyle(.tint).font(.callout)
        } else if !active, let value = result?.milliseconds, let baseline {
          let delta = value - baseline
          let difference = abs(delta).formatted(.number.precision(.fractionLength(0...2)))
          Text(delta == 0 ? "与当前相同" : (delta < 0 ? "快 " : "慢 ") + difference + " ms")
            .foregroundStyle(delta < 0 ? fasterColor : .secondary).font(.callout)
        }
      }.monospacedDigit().lineLimit(1).frame(height: 28)
    }.padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 106)
      .background(
        active ? Color.accentColor.opacity(0.075) : Color.primary.opacity(hovered ? 0.036 : 0),
        in: shape
      )
      .overlay(
        shape.strokeBorder(
          active ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: active ? 1.5 : 1)
      )
      .contentShape(shape)
  }

  var body: some View {
    Group {
      if selectable {
        Button(action: pick) { content }.buttonStyle(.plain)
          .accessibilityHint("确认后切换此策略组的出口")
      } else {
        content
      }
    }.help(tag + (result.map { "\n握手 " + $0.handshake + " · 总延迟 " + $0.total } ?? ""))
      .overlay(alignment: .topTrailing) {
        if canTest {
          Button(action: measure) {
            Group {
              if retry {
                Text("重试").font(.callout).foregroundStyle(.tint)
              } else {
                Image(systemName: "speedometer").foregroundStyle(Color.secondary)
              }
            }.frame(width: 34, height: 28).contentShape(Rectangle())
          }.buttonStyle(.plain)
            .help("测速 · " + tag).accessibilityLabel("测速 " + tag)
            .padding(.trailing, 8).padding(.top, 15)
        }
      }
      .onHover { hovered = $0 }
  }
}

extension Character {
  fileprivate var isEmojiFlag: Bool {
    unicodeScalars.count == 2
      && unicodeScalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) }
  }
}
