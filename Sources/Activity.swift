import SwiftUI

struct ActivityEntry: Identifiable {
  let id = UUID()
  let fields: Object
  let host: String?
  let title, method, info, detail: String
  static func value(_ source: Object, _ keys: [String]) -> String {
    for k in keys {
      if let text = source[k] as? String, !text.isEmpty { return text }
      if let num = source[k] as? NSNumber { return num.stringValue }
      if let list = source[k] as? [String] { return list.joined(separator: " → ") }
    }
    return ""
  }
  init(_ row: Object) {
    fields = row
    let request = row["request"] as? Object ?? [:]
    let merged = row.merging(request) { a, _ in a }
    host = destinationHost(
      Self.value(
        merged,
        [
          "url", "request_url", "host", "hostname", "domain", "destination", "remote_address",
          "target_address", "address",
        ]))
    let target = Self.value(
      merged,
      [
        "url", "request_url", "host", "hostname", "domain", "destination", "remote_address",
        "target_address", "address", "name", "file", "filename", "path", "session", "date", "id",
        "index",
      ])
    if let u = URLComponents(string: target), let host = u.host {
      title = host + u.path
    } else {
      title = String(target.prefix(while: { $0 != "?" && $0 != "#" }))
    }
    method = Self.value(merged, ["method", "http_method", "protocol", "type"])
    info = Self.value(
      row,
      [
        "status_code", "status", "response_code", "policy_route", "policy", "route", "count",
        "size",
      ])
    detail = Self.value(
      row,
      [
        "started_at", "time", "timestamp", "start_time", "started_at", "created_at", "date",
        "modified", "start",
        "id", "index",
      ])
  }
  static func parse(_ raw: String) throws -> [Self] {
    guard let json = raw.json else {
      let lines = raw.split(whereSeparator: \.isNewline)
      let items = lines.compactMap { String($0).json as? Object }
      if !items.isEmpty { return items.map(Self.init) }
      if raw.trimmed.isEmpty { return [] }
      throw Problem("无法识别此列表格式。请检查 QX 版本和读取权限。")
    }
    func list(_ root: Any, level: Int) -> [Any]? {
      guard level < 4 else { return nil }
      if let rows = root as? [Any] { return rows }
      if let obj = root as? Object {
        for key in [
          "sessions", "http_capture_sessions", "capture_sessions", "captures", "http_captures",
          "request_logs", "logs", "requests", "entries", "records", "files", "items", "data",
          "result", "list", "log",
        ] {
          if let child = obj[key], let rows = list(child, level: level + 1) { return rows }
        }
        if (obj["total"] as? Int) == 0 { return [] }
        let arrays = obj.values.compactMap { $0 as? [Any] }
        if arrays.count == 1 { return arrays[0] }
      }
      return nil
    }
    guard let rows = list(json, level: 0) else { throw Problem("当前服务未返回可识别的列表，请检查 QX 权限。") }
    return rows.compactMap { value in
      if let row = value as? Object { return Self(row) }
      if value is String || value is NSNumber { return Self(["id": value, "name": value]) }
      return nil
    }
  }
  static func arguments(_ schema: Object, session: Object, item: Object, side: String?) throws
    -> Object
  {
    let props = schema["properties"] as? Object ?? [:]
    let required = schema["required"] as? [String] ?? []
    var result = Object()
    for key in Set(props.keys).union(required) {
      if key == "kind" { continue }
      let normalized = StatusItem.normalize(key)
      let definition = props[key] as? Object ?? [:]
      if let side,
        ["part", "side", "direction", "component", "section", "type"].contains(normalized),
        let choices = definition["enum"] as? [String],
        let value = choices.first(where: { $0.lowercased() == side })
      {
        result[key] = value
        continue
      }
      let isSession = normalized.contains("session") || item.isEmpty
      let source = isSession ? session : item
      let aliases =
        isSession
        ? ["session", "session_id", "id", "name", "index", "timestamp", "date"]
        : ["id", "capture_id", "log_id", "index", "file", "filename", "name", "path", "timestamp"]
      let identifiers = [
        "id", "index", "name", "file", "filename", "path", "date", "log", "logid", "session",
        "sessionid", "sessionindex", "capture", "captureid", "captureindex", "timestamp",
        "requestid",
      ]
      guard required.contains(key) || identifiers.contains(normalized) else { continue }
      let matches =
        [key] + source.keys.filter { StatusItem.normalize($0) == normalized }
        + (identifiers.contains(normalized) ? aliases : [])
      if let v = matches.compactMap({ source[$0] }).first(where: { $0 is String || $0 is NSNumber })
      {
        if definition["type"] as? String == "integer" {
          result[key] = Int(String(describing: v))
        } else if definition["type"] as? String == "string" {
          result[key] = String(describing: v)
        } else {
          result[key] = v
        }
      }
      if result[key] == nil && required.contains(key) {
        throw Problem("QX 需要参数 " + key + "，当前记录未提供。请刷新列表。")
      }
    }
    return result
  }
}

enum BodyPreview {
  static func text(_ data: String, side: String) -> String {
    let key = side == "request" ? "请求" : "响应"
    let missing = "未记录" + key + "正文。请确认 QX 已实际捕获该内容。"
    let content: String
    if let obj = data.json as? Object {
      let sub = obj[side] as? Object
      let body =
        sub?["body"] ?? obj[side + "_body"] ?? obj[side + "Body"] ?? obj["body"] ?? obj[side]
      if let body = body as? String {
        content = body
      } else if let body, JSONSerialization.isValidJSONObject(body) {
        content = pretty(body)
      } else {
        return missing
      }
    } else {
      let normalized = data.replacingOccurrences(of: "\r\n", with: "\n")
      let parts = normalized.components(separatedBy: "\nHTTP/")
      if side == "response" && parts.count > 1 {
        content = "HTTP/" + parts.dropFirst().joined(separator: "\nHTTP/")
      } else if side == "request" && parts.count > 1 {
        content = parts[0]
      } else if normalized.hasPrefix("HTTP/") && side == "request" {
        return missing
      } else if normalized.prefix(512).contains(" HTTP/") && side == "response" {
        return missing
      } else {
        content = normalized
      }
    }
    var body = content.replacingOccurrences(of: "\r\n", with: "\n")
    if body.hasPrefix("HTTP/")
      || body.first?.isUppercase == true && body.prefix(512).contains(" HTTP/")
    {
      guard let separator = body.range(of: "\n\n") else { return missing }
      body = String(body[separator.upperBound...])
    }
    if body.trimmed.isEmpty { return missing }
    let readable = body.json.map(pretty) ?? body
    return redact(String(readable.prefix(262144))) + (readable.count > 262144 ? "\n…已截断预览" : "")
  }
  static func redact(_ text: String) -> String {
    text.replacingOccurrences(
      of: #"(?im)^([ \t]*(?:authorization|proxy-authorization|set-cookie|cookie|x-api-key)\s*:).*"#,
      with: "$1 [已隐藏]", options: .regularExpression
    )
    .replacingOccurrences(
      of:
        #"(?i)("(?:[^"]*token|password|secret|authorization|cookie|api[_-]?key)"\s*:\s*)"(?:[^"\\]|\\.)*""#,
      with: "$1\"[已隐藏]\"", options: .regularExpression
    )
    .replacingOccurrences(
      of: #"(?i)((?:^|[?&])(?:[\w-]*token|password|secret|api[_-]?key)=)[^&\s]*"#, with: "$1[已隐藏]",
      options: .regularExpression)
  }
}

struct ActivityPage: View {
  let client: MCP
  let tools: [String]
  let add: (String) -> Void
  @State private var kinds: [String] = []
  @State private var kind = ""
  @State private var nextCursor: String?
  @Binding var captures: Bool
  @State private var query = ""
  @State private var session: ActivityEntry?
  @State private var rows: [ActivityEntry] = []
  @State private var selection: UUID?
  @State private var error = ""
  @State private var loading = false
  @State private var refresh = 0
  @State private var side = "request"
  @State private var preview = ""
  @State private var fetching = false
  var sessions: Bool { captures && tools.contains("list_http_capture_sessions") && session == nil }
  var visible: [ActivityEntry] {
    rows.filter {
      query.isEmpty
        || [$0.title, $0.info, $0.detail, $0.method].joined(separator: " ")
          .localizedCaseInsensitiveContains(query)
    }
  }
  var body: some View {
    let matches = visible
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        Picker("记录类型", selection: $captures) {
          Text("请求日志").tag(false)
          Text("HTTP 抓包").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 218, height: 32, alignment: .leading)
        if !captures && !kinds.isEmpty {
          Picker(
            "日志类型",
            selection: Binding(
              get: { kind },
              set: {
                kind = $0
                reset()
              })
          ) {
            ForEach(kinds, id: \.self) { k in Text(k.uppercased()).tag(k) }
          }.labelsHidden().frame(width: 130)
        } else {
          Color.clear.frame(width: 130, height: 1).accessibilityHidden(true)
        }
        Spacer(minLength: 0)
        if let session {
          Button("返回会话", systemImage: "chevron.left") {
            self.session = nil
            reset()
          }.help(session.title)
        }
        Button("刷新", systemImage: "arrow.clockwise") { reset() }.keyboardShortcut("r")
      }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 32).disabled(
        loading || fetching)
      PageSearch(prompt: sessions ? "搜索抓包会话" : "搜索域名、路径、状态或策略", query: $query)
      if loading {
        ProgressView("正在读取 QX…").frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if !error.isEmpty {
        ContentUnavailableView {
          Label("无法读取记录", systemImage: "exclamationmark.triangle")
        } description: {
          Text(error)
        } actions: {
          Button("重试") { reset() }
        }
      } else if matches.isEmpty {
        ContentUnavailableView {
          Label(
            query.isEmpty ? (sessions ? "没有抓包会话" : "暂无记录") : "没有匹配的记录",
            systemImage: "doc.text.magnifyingglass")
        } description: {
          Text(
            !query.isEmpty
              ? "换个关键词或清除搜索。"
              : captures ? "只有 QX 已记录并允许读取的 HTTP 抓包才会显示在这里。" : "请确认 QX 已记录网络活动并允许 MCP 读取。")
        } actions: {
          if !query.isEmpty { Button("清除搜索") { query = "" } }
        }
      } else {
        Table(matches, selection: $selection) {
          TableColumn(sessions ? "会话" : "目标 / 记录") { row in
            Text(row.title.isEmpty ? "未命名记录" : row.title).lineLimit(1).help(row.title)
          }.width(min: 120, ideal: 265)
          TableColumn("类型") { row in
            Text(row.method.isEmpty && !captures ? kind.uppercased() : row.method)
          }.width(min: 44, ideal: 64)
          TableColumn(sessions ? "数量" : "状态 / 策略", value: \.info).width(min: 55, ideal: 86)
          TableColumn("时间 / 编号", value: \.detail).width(min: 74, ideal: 116)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
          if let row = matches.first(where: { ids.contains($0.id) }) {
            if sessions {
              Button("查看会话", systemImage: "arrow.right") {
                session = row
                reset()
              }.disabled(fetching)
            } else {
              if captures {
                Button("查看请求体") { open(row, "request") }.disabled(fetching)
                Button("查看响应体") { open(row, "response") }.disabled(fetching)
              } else {
                Button("查看日志", systemImage: "doc.text") { open(row) }.disabled(fetching)
              }
              if let host = row.host {
                DestinationActions(
                  route: row.fields["policy_route"] as? [String] ?? [],
                  host: host,
                  add: {
                    selection = row.id
                    add($0)
                  })
              }
            }
            if !row.title.isEmpty && row.title != row.host {
              Button(sessions ? "复制会话名称" : "复制记录标题") { copyValue(row.title) }
            }
            if !row.info.isEmpty && !sessions { Button("复制状态或策略") { copyValue(row.info) } }
          }
        }
        .frame(minHeight: 125).clipShape(RoundedRectangle(cornerRadius: 12))
        if let row = matches.first(where: { $0.id == selection }) {
          HStack {
            if sessions {
              Text(row.title).lineLimit(1)
              Spacer()
              Button("查看会话", systemImage: "arrow.right") {
                session = row
                reset()
              }.buttonStyle(.borderedProminent)
            } else {
              if captures {
                Picker("正文", selection: $side) {
                  Text("请求体").tag("request")
                  Text("响应体").tag("response")
                }.labelsHidden().pickerStyle(.segmented).frame(width: 170)
              }
              if let host = row.host { Button("添加规则") { add(host) } }
              Spacer()
              if fetching { ProgressView().controlSize(.small) }
              Button(captures ? "读取正文" : "查看日志") { Task { await show(row) } }.buttonStyle(
                .borderedProminent)
            }
          }.disabled(fetching)
          if !preview.isEmpty {
            ScrollView {
              Text(preview).textSelection(.enabled).font(.system(.callout, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 90, idealHeight: 165, maxHeight: 260).panel()
          }
        }
      }
      HStack {
        if nextCursor != nil { Button("加载更多") { refresh += 1 }.disabled(loading || fetching) }
        Text(
          "\(matches.count) 条 · "
            + (captures ? "只显示 QX 已捕获的内容。正文仅在点按后读取，不保存到磁盘。" : "选择记录查看详情。请求和响应正文请切换到 HTTP 抓包。")
        ).font(.callout).foregroundStyle(.secondary)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(20)
      .onChange(of: captures) {
        session = nil
        reset()
      }
      .onChange(of: selection) { preview = "" }
      .onChange(of: side) { preview = "" }
      .onChange(of: query) {
        selection = nil
        preview = ""
      }
      .task(id: refresh) {
        loading = true
        defer { loading = false }
        do {
          let tool =
            captures
            ? (sessions ? "list_http_capture_sessions" : "list_http_captures") : "list_request_logs"
          if !captures, kind.isEmpty {
            kinds = await client.logKinds()
            kind = kinds.first ?? ""
          }
          let raw = try await client.activity(
            tool, session: session?.fields ?? [:], kind: kind, cursor: nextCursor)
          try Task.checkCancellation()
          rows += try ActivityEntry.parse(raw)
          let next = (raw.json as? Object)?["next_cursor"] as? String
          nextCursor = next == nextCursor || next == "" ? nil : next
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
      }
  }
  func reset() {
    selection = nil
    preview = ""
    error = ""
    rows = []
    nextCursor = nil
    query = ""
    refresh += 1
  }
  func open(_ row: ActivityEntry, _ part: String = "request") {
    guard !fetching else { return }
    selection = row.id
    side = part
    Task { await show(row) }
  }
  func show(_ row: ActivityEntry) async {
    fetching = true
    defer { fetching = false }
    do {
      let result = try await client.activity(
        captures ? "get_http_capture" : "get_request_log", session: session?.fields ?? [:],
        item: row.fields, side: captures ? side : nil, kind: kind)
      guard row.id == selection else { return }
      preview =
        captures
        ? BodyPreview.text(result, side: side) : BodyPreview.redact(String(result.prefix(262144)))
    } catch { if row.id == selection { preview = error.localizedDescription } }
  }
}
