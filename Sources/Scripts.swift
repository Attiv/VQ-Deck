import SwiftUI

struct Scripts: View {
  @Bindable var link: LinkState
  let client: MCP
  @State private var mode = 0
  @State private var tasks = [Resource]()
  @State private var engines = [Engine]()
  @State private var selected: Engine?
  @State private var output = ""
  @State private var query = ""
  @State private var work = WorkState()
  @State private var pending: QXCommand?
  @State private var follow = false
  @State private var logError = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Picker("脚本视图", selection: $mode) {
          Text("编辑器").tag(0)
          Text("已有任务").tag(1)
          Text("运行引擎").tag(2)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 268)
        Spacer()
        if mode == 0 {
          Text("\(link.source.utf8.count) / 32768 B").monospacedDigit().foregroundStyle(.secondary)
          Button("运行…", systemImage: "play.fill") { pending = .run(link.source) }.buttonStyle(
            .borderedProminent
          )
          .disabled(
            !link.tools.contains("run_script") || link.source.trimmed.isEmpty
              || link.source.utf8.count > 32768)
        } else {
          Refresh { Task { await load() } }
        }
      }
      if !link.tools.contains("run_script") {
        Label("QX 未授权脚本运行。请开启「脚本与操作」并重新连接。", systemImage: "lock").foregroundStyle(.secondary)
      }
      VSplitView {
        Group {
          switch mode {
          case 0:
            TextEditor(text: $link.source).padding(8).background(
              Color(nsColor: .textBackgroundColor)
            ).clipShape(RoundedRectangle(cornerRadius: 10)).overlay(
              RoundedRectangle(cornerRadius: 10).stroke(.separator)
            ).font(.system(.body, design: .monospaced))
              .accessibilityLabel("JavaScript 源码").disableAutocorrection(true)
              .overlay(alignment: .topLeading) {
                if link.source.isEmpty {
                  Text("在此输入 JavaScript，执行完毕请调用 $done()。").foregroundStyle(.secondary).padding(14)
                    .allowsHitTesting(false)
                }
              }
          case 1:
            if tasks.isEmpty {
              ContentUnavailableView(
                "未读取到任务", systemImage: "calendar", description: Text("任务来自 QX 的 [task_local]。"))
            } else {
              List(
                tasks.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
              ) { r in
                HStack {
                  Label(r.title, systemImage: "doc.text").lineLimit(1)
                  Spacer()
                  Text(URLComponents(string: r.location)?.host ?? "本地").foregroundStyle(.secondary)
                    .lineLimit(1)
                  Button("运行一次…") { pending = .task(r) }.disabled(!link.tools.contains("run_task"))
                }.padding(.vertical, 4)
              }
            }
          default:
            if engines.isEmpty {
              ContentUnavailableView("没有正在运行的脚本", systemImage: "cpu")
            } else {
              List(
                engines.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
              ) { e in
                HStack {
                  Label(e.title, systemImage: "cpu")
                  Spacer()
                  Button("输出") { watch(e) }.disabled(!link.tools.contains("get_engine_log"))
                  Button("停止…", role: .destructive) { pending = .stop(e) }.disabled(
                    !link.tools.contains("stop_js_engine") || e.identifier.isEmpty)
                }.padding(.vertical, 4)
              }
            }
          }
        }.frame(minHeight: 130, idealHeight: 260, maxHeight: .infinity).padding(.bottom, 10)
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(selected?.title ?? "控制台").font(.headline).lineLimit(1)
            PageSearch(prompt: mode == 0 ? "搜索输出" : "搜索列表和输出", query: $query)
            Toggle("跟随", isOn: $follow).toggleStyle(.switch).controlSize(.small).disabled(
              selected == nil || !link.tools.contains("get_engine_log"))
            if let e = selected,
              engines.contains(where: { $0.identifier == e.identifier && !e.identifier.isEmpty }),
              link.tools.contains("stop_js_engine")
            {
              Button("停止…") { pending = .stop(e) }
            }
          }
          if !logError.isEmpty { Text(logError).foregroundStyle(.red) }
          Console(
            text: output.filteredLines(query), empty: selected == nil ? "运行脚本或选择引擎后查看输出。" : "尚无输出")
        }.padding(.top, 10).frame(minHeight: 142, idealHeight: 190)
      }
      Feedback(work: work)
    }.disabled(work.busy)
      .task(id: mode) {
        query = ""
        if mode != 0 { await load() }
      }
      .task(id: follow ? selected?.index : nil) {
        guard follow, let engine = selected else { return }
        do {
          for i in 0..<120 {
            let text = try await client.engineLog(engine.index)
            try Task.checkCancellation()
            output = text
            logError = ""
            if i % 3 == 0 {
              let live = try await listEngines()
              try Task.checkCancellation()
              engines = live
              if !live.contains(where: { $0.index == engine.index }) {
                let last = try await client.engineLog(engine.index)
                try Task.checkCancellation()
                output = last
                follow = false
                return
              }
            }
            try await Task.sleep(for: .seconds(2))
          }
          follow = false
        } catch {
          if !Task.isCancelled {
            logError = error.localizedDescription
            follow = false
          }
        }
      }
      .alert(
        "确认在 Quantumult X 中执行？",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { action in
        Button("取消", role: .cancel) {}
        Button("确认执行", role: .destructive) { perform(action) }
      } message: { action in
        switch action {
        case .run(let text): Text("运行编辑器中的 \(text.utf8.count) 字节脚本一次。脚本可发起网络请求和修改 QX 脚本存储。")
        case .task(let r):
          Text("立即运行「\(r.title)」，即使任务已停用。\n" + (URLComponents(string: r.location)?.path ?? ""))
        case .stop(let e): Text("停止「\(e.title)」，进行中的脚本工作会被中断。")
        default: Text("")
        }
      }
  }
  func listEngines() async throws -> [Engine] {
    let page = try await client.records("list_js_engines")
    return (page["engines"] as? [Object] ?? []).compactMap(Engine.init)
  }
  func watch(_ e: Engine) {
    output = ""
    logError = ""
    selected = e
    follow = link.tools.contains("get_engine_log")
    if !follow { logError = "查看输出需要「网络活动与日志」权限。" }
  }
  func load() async {
    await work.run {
      if mode == 1 {
        tasks = Resource.parse(try await client.read("get_configuration")).filter {
          $0.task
        }
      } else {
        engines = try await listEngines()
      }
    }
  }
  func perform(_ action: QXCommand) {
    Task {
      await work.run {
        let raw = try await client.execute(action)
        if case .stop(let e) = action {
          engines.removeAll { $0.identifier == e.identifier }
          if e.index == selected?.index { follow = false }
          work.note = "已停止 " + e.title
        } else {
          guard let obj = raw.json as? Object, let e = Engine(obj) else {
            throw Problem("QX 已响应，但没有返回引擎编号。请刷新运行引擎，勿重复执行。")
          }
          work.note = "QX 已启动引擎 #\(e.index)，请查看控制台。"
          engines.removeAll { $0.index == e.index }
          engines.append(e)
          watch(e)
        }
      }
    }
  }
}
