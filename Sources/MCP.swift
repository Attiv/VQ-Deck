import Foundation

typealias Object = [String: Any]
struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
extension String {
  var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
  var json: Any? { try? JSONSerialization.jsonObject(with: Data(utf8)) }
}
struct Endpoint {
  let url: URL
  let token: String
  init(_ address: String, _ key: String) throws {
    guard let url = URL(string: address.trimmed), url.scheme == "http",
      ["127.0.0.1", "localhost", "[::1]"].contains(url.host),
      url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
      url.path == "/mcp",
      let port = url.port, (1...65535).contains(port)
    else { throw Problem("只接受本机地址，例如 http://127.0.0.1:端口/mcp。") }
    var t = key.trimmed
    if t.lowercased().hasPrefix("bearer ") { t = String(t.dropFirst(7)).trimmed }
    guard !t.isEmpty, t.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else {
      throw Problem("请检查令牌，或重新复制客户端配置。")
    }
    self.url = url
    token = t
  }
  static func parse(_ input: String) throws -> Self {
    guard let obj = input.json as? Object else { throw Problem("剪贴板中没有客户端 JSON，请重新复制或手动输入。") }
    let list = obj["mcpServers"] as? Object ?? obj["servers"] as? Object
    let servers = list?.compactMap { $0.value as? Object } ?? [obj]
    guard servers.count == 1, let config = servers.first,
      let address = (config["url"] ?? config["httpUrl"] ?? config["serverUrl"]) as? String
    else { throw Problem("请只复制一个服务器配置，或手动输入地址与令牌。") }
    let headers = (config["headers"] ?? config["http_headers"]) as? [String: String] ?? [:]
    let auth = headers.first { $0.key.lowercased() == "authorization" }?.value
    return try Endpoint(address, auth ?? config["token"] as? String ?? "")
  }
}
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
actor MCP {
  let endpoint: Endpoint
  private let session: URLSession
  private var sessionID: String?
  private var schemas = [String: Object]()
  private var version = "2025-06-18"
  init(_ e: Endpoint) {
    endpoint = e
    let options = URLSessionConfiguration.ephemeral
    options.urlCache = nil
    options.httpCookieStorage = nil
    options.urlCredentialStorage = nil
    options.connectionProxyDictionary = [:]
    options.timeoutIntervalForRequest = 8
    options.timeoutIntervalForResource = 16
    session = URLSession(configuration: options, delegate: NoRedirect(), delegateQueue: nil)
  }
  deinit { session.invalidateAndCancel() }
  private func request(_ url: URL, body: Data? = nil) async throws -> Data {
    guard url.scheme == endpoint.url.scheme, url.host == endpoint.url.host,
      url.port == endpoint.url.port, url.user == nil, url.password == nil
    else { throw Problem("拒绝跨地址下载。") }
    var req = URLRequest(url: url)
    req.setValue("Bearer " + endpoint.token, forHTTPHeaderField: "Authorization")
    if let body {
      req.httpMethod = "POST"
      req.httpBody = body
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
      req.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
      req.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
    }
    let (data, resp) = try await session.data(for: req)
    guard let h = resp as? HTTPURLResponse else { throw Problem("MCP 响应无效。") }
    if [401, 403].contains(h.statusCode) { throw Problem("访问被拒绝，请检查令牌和 Quantumult X 的读取权限。") }
    guard (200...299).contains(h.statusCode) else {
      throw Problem("本机服务返回 HTTP \(h.statusCode)，请检查地址或重新连接。")
    }
    if let id = h.value(forHTTPHeaderField: "Mcp-Session-Id"), body != nil { sessionID = id }
    guard data.count < 16 * 1024 * 1024 else { throw Problem("响应超过 16 MB，请缩小数据范围。") }
    return data
  }
  private func rpc(_ method: String, _ params: Object = [:]) async throws -> Object {
    let id = UUID().uuidString
    var msg: Object = ["jsonrpc": "2.0", "method": method, "params": params]
    let notify = method == "notifications/initialized"
    if !notify { msg["id"] = id }
    let data = try await request(endpoint.url, body: JSONSerialization.data(withJSONObject: msg))
    if notify { return [:] }
    let raw = String(decoding: data, as: UTF8.self)
    let replies =
      (raw.json as? Object).map { [$0] }
      ?? raw.split(whereSeparator: \.isNewline).compactMap {
        $0.hasPrefix("data:") ? String($0.dropFirst(5)).json as? Object : nil
      }
    guard let reply = replies.first(where: { $0["id"] as? String == id }) else {
      throw Problem("无法识别 MCP 响应，请核对服务器版本。")
    }
    guard let res = reply["result"] as? Object, res["isError"] as? Bool != true else {
      throw Problem("QX 未接受请求，请检查权限、目标和工具参数。")
    }
    return res
  }
  func connect() async throws -> [String] {
    let r = try await rpc(
      "initialize",
      [
        "protocolVersion": version, "capabilities": Object(),
        "clientInfo": ["name": "VQ Deck", "version": "2.0"],
      ])
    guard let proto = r["protocolVersion"] as? String else { throw Problem("服务器未返回 MCP 版本。") }
    version = proto
    _ = try await rpc("notifications/initialized")
    var cursor: String?
    var names = [String]()
    repeat {
      let page = try await rpc("tools/list", cursor.map { ["cursor": $0] } ?? [:])
      guard let tools = page["tools"] as? [Object] else { throw Problem("服务器未返回工具列表。") }
      for tool in tools {
        guard let name = tool["name"] as? String else { continue }
        names.append(name)
        schemas[name] = tool["inputSchema"] as? Object ?? [:]
      }
      cursor = page["nextCursor"] as? String
      if tools.isEmpty || names.count > 500 { break }
    } while cursor != nil && cursor != ""
    return names.sorted()
  }
  func toolLabels() -> [String] {
    schemas.keys.sorted().map { name in
      let fields = schemas[name]?["properties"] as? Object ?? [:]
      let required = schemas[name]?["required"] as? [String] ?? []
      let params = fields.keys.sorted().map { required.contains($0) ? $0 : $0 + "?" }
      return name + "(" + params.joined(separator: ", ") + ")"
    }
  }
  static let activityTools: Set<String> = [
    "list_request_logs", "get_request_log", "list_http_capture_sessions", "list_http_captures",
    "get_http_capture",
  ]
  func logKinds() -> [String] {
    let props = schemas["list_request_logs"]?["properties"] as? Object
    let spec = props?["kind"] as? Object
    if let options = spec?["enum"] as? [String], !options.isEmpty { return options }
    if let value = spec?["default"] as? String { return [value] }
    if (schemas["list_request_logs"]?["required"] as? [String])?.contains("kind") == true {
      return ["tcp", "udp", "dns", "http"]
    }
    return []
  }
  func activity(
    _ tool: String, session: Object = [:], item: Object = [:], side: String? = nil,
    kind: String = "", cursor: String? = nil
  )
    async throws -> String
  {
    guard Self.activityTools.contains(tool), let schema = schemas[tool] else {
      throw Problem("QX 未提供该工具，请核对网络活动和 HTTP 抓包的读取权限，再重新连接。")
    }
    var args = try ActivityEntry.arguments(schema, session: session, item: item, side: side)
    if tool == "list_request_logs" || tool == "get_request_log" {
      let kinds = logKinds()
      if let value = kind.isEmpty ? kinds.first : kind { args["kind"] = value }
    }
    if let cursor { args["cursor"] = cursor }
    return try await call(tool, args)
  }
  func read(_ tool: String) async throws -> String {
    guard Self.isReadable(tool) else { throw Problem("此工具不在只读范围内。") }
    let raw = try await call(tool, [:])
    guard ["list_active_connections", "list_policies", "get_traffic"].contains(tool),
      var obj = raw.json as? Object,
      var cursor = obj["next_cursor"] as? String, !cursor.isEmpty,
      let key = ["connections", "policies", "traffic"].first(where: { obj[$0] is [Object] }),
      var rows = obj[key] as? [Object]
    else { return raw }
    var seen: Set<String> = []
    while !cursor.isEmpty && seen.count < 20 && seen.insert(cursor).inserted {
      try Task.checkCancellation()
      let next = try await call(tool, ["cursor": cursor])
      guard let page = next.json as? Object, let extra = page[key] as? [Object], !extra.isEmpty
      else { break }
      rows += extra
      cursor = page["next_cursor"] as? String ?? ""
    }
    obj[key] = rows
    obj["next_cursor"] = cursor.isEmpty ? nil : cursor
    return pretty(obj)
  }
  func execute(_ command: QXCommand) async throws -> String {
    let (name, args) = try command.request()
    return try await call(name, args)
  }
  func engineLog(_ index: Int) async throws -> String {
    Engine.log(try await call("get_engine_log", ["engine_index": index]))
  }
  func resource(_ row: Resource) async throws -> String {
    try await call("get_resource", ["type": row.type, "location": row.location])
  }
  func records(_ name: String, family: String = "ipv4") async throws -> Object {
    guard
      let key = [
        "get_dns_cache": "records", "list_js_engines": "engines", "tailscale_status": "peers",
      ][name]
    else { throw Problem("不支持此列表。") }
    var args: Object = name == "get_dns_cache" ? ["family": family, "limit": 200] : [:]
    var full = Object()
    var rows = [Object]()
    var seen = Set<String>()
    repeat {
      try Task.checkCancellation()
      guard let page = try await call(name, args).json as? Object else {
        throw Problem("无法识别列表格式。")
      }
      if full.isEmpty { full = page }
      rows += page[key] as? [Object] ?? []
      guard let cursor = page["next_cursor"] as? String, !cursor.isEmpty else {
        full["next_cursor"] = nil
        break
      }
      full["next_cursor"] = cursor
      if !seen.insert(cursor).inserted { break }
      args["cursor"] = cursor
    } while seen.count < 20
    full[key] = rows
    return full
  }
  func tunnelLog() async throws -> String { try await call("get_tunnel_log", [:]) }
  private func call(_ tool: String, _ args: Object) async throws -> String {
    guard schemas[tool] != nil else { throw Problem("QX 未开放 " + tool + "，请检查 MCP 权限并重新连接。") }
    let r = try await rpc("tools/call", ["name": tool, "arguments": args])
    let blocks = r["content"] as? [Object] ?? []
    let text = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
    let structured = r["structuredContent"] as? Object
    if tool == "get_request_log" || tool == "get_http_capture" {
      let fields = [structured, text.json as? Object].compactMap { $0 }
      let linked = blocks.filter { $0["type"] as? String == "resource_link" }.compactMap {
        $0["uri"] as? String
      }
      let files = fields.compactMap {
        ($0["download_url"] ?? $0["downloadURL"] ?? $0["uri"] ?? $0["download"]) as? String
      }
      let match = text.range(of: #"https?://[^\s"<>\)\]]+"#, options: .regularExpression)
      let inlineURL = match.map { String(text[$0]) }.flatMap { candidate in
        guard candidate.hasPrefix(endpoint.url.deletingLastPathComponent().absoluteString),
          !text.contains(" HTTP/")
        else { return nil as String? }
        return candidate
      }
      if let address = linked.first ?? files.first ?? inlineURL,
        let url = URL(string: address, relativeTo: endpoint.url)?.absoluteURL
      {
        let data = try await request(url)
        guard let raw = String(data: data, encoding: .utf8), !raw.contains("\0") else {
          throw Problem("QX 返回了二进制内容，无法作为文本展示。")
        }
        return raw
      }
    }
    if ["get_configuration", "get_resource", "get_engine_log", "get_tunnel_log"].contains(tool) {
      if tool == "get_configuration", text.contains("[filter_local]") { return text }
      let fields = [structured, text.json as? Object].compactMap { $0 } + blocks
      let link = fields.compactMap { ($0["uri"] ?? $0["url"] ?? $0["download_url"]) as? String }
        .first
      let match = text.range(of: #"https?://[^\s"<>\)\]]+"#, options: .regularExpression)
      if let address = link ?? match.map({ String(text[$0]) }),
        let url = URL(string: address, relativeTo: endpoint.url)?.absoluteURL
      {
        return String(decoding: try await request(url), as: UTF8.self)
      }
      throw Problem("未找到文件链接，请核对 QX 权限。")
    }
    if let structured { return pretty(structured) }
    return text.json.map(pretty) ?? text
  }
  nonisolated static func isReadable(_ tool: String) -> Bool {
    let t = tool.lowercased()
    return (t.hasPrefix("get_") || t.hasPrefix("list_"))
      && ["connection", "policy", "policies", "state", "status", "traffic", "memory", "statistic"]
        .contains(where: t.contains)
      || t == "get_configuration" || t == "get_overview"
  }
}
func pretty(_ obj: Any) -> String {
  guard JSONSerialization.isValidJSONObject(obj),
    let data = try? JSONSerialization.data(
      withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
  else { return String(describing: obj) }
  return String(decoding: data, as: UTF8.self)
}
