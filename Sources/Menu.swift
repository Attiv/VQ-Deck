import SwiftUI

struct QuickPanel: View {
  let link: LinkState
  let monitor: Monitor
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
        Text("VQ Deck").font(.headline)
        Spacer()
        Text(link.caption).font(.callout).foregroundStyle(.secondary)
      }
      let v = monitor.history.last?.rates["Mac"] ?? Bytes()
      HStack {
        Label(unit(v.down) + "/s", systemImage: "arrow.down").foregroundStyle(.tint)
        Spacer()
        Label(unit(v.up) + "/s", systemImage: "arrow.up")
      }.font(.title3.monospacedDigit()).help("本机 en 接口")
      Divider()
      if let client = link.client, link.tools.contains("list_policies") {
        PolicyDesk(client: client, tools: link.tools, compact: true).id(ObjectIdentifier(client))
      } else {
        Text("请在主窗口连接到 QX。").foregroundStyle(.secondary)
      }
      Divider()
      HStack {
        Button("打开主窗口") {
          NSApp.activate(ignoringOtherApps: true)
          openWindow(id: "dashboard")
        }
        Spacer()
        Button("退出") { NSApp.terminate(nil) }
      }
    }.padding(16).frame(width: 348)
      .task {
        while !Task.isCancelled {
          if !monitor.windowOpen { monitor.sample() }
          do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
      }
  }
}

struct Shortcut: Identifiable {
  let id = UUID()
  var host: String
  var route: [String] = []
}
struct ShortcutDesk: View {
  let shortcut: Shortcut
  let client: MCP
  let tools: [String]
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(shortcut.route.isEmpty ? "DNS 查询" : "切换策略").font(.title2.bold())
        Text(shortcut.host).lineLimit(1).foregroundStyle(.secondary)
        Spacer()
        Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      if shortcut.route.isEmpty {
        DNSDesk(client: client, tools: tools, domain: shortcut.host)
      } else {
        PolicyDesk(client: client, tools: tools, route: shortcut.route)
      }
    }.padding(20).frame(width: 754, height: 505)
  }
}
