import Foundation

@main
struct Checks {
  @MainActor static func main() async throws {
    let sample =
      "[general]\r\nfoo = private\r\n[filter_local]\r\n# note\r\n;host, example.test, direct, force-cellular\r\nfinal, proxy\r\n[mitm]\r\nsecret = private"
    var b = try Book(sample)
    assert(b.rules.count == 2 && b.rules[0].enabled == false && !b.text.contains("private"))
    assert(b.rules[0].line == ";host, example.test, direct, force-cellular")
    var r = b.rules[0]
    r.enabled = true
    r.policy = "日本 01"
    try b.put(r)
    assert(b.lines[1] == "host, example.test, 日本 01, force-cellular")
    try b.put(Rule(target: "app.example.test"))
    assert(b.lines.last == "final, proxy" && b.rules[1].target == "app.example.test")
    var ip = Rule(target: "203.0.113.0/24")
    ip.kind = "ip-cidr"
    assert(ip.error == nil)
    ip.target = "203.0.113.1/50"
    assert(ip.error != nil)
    assert(Rule(target: "x\n[mitm]").error != nil)
    assert(Rule(target: "x, reject").error != nil)
    assert((try? Book("host, example.test, direct", requireSection: true)) == nil)
    assert((try? Book("[general]\nx = private")) == nil)
    assert((try? Book("abc, xxx, yyy")) == nil)
    assert(Bytes(down: 7, up: 10).change(from: Bytes(down: 8, up: 6), seconds: 2).down == 0)
    assert(Bytes(down: 7, up: 10).change(from: Bytes(down: 8, up: 6), seconds: 2).up == 2)
    assert(Bytes.snapshot() != nil)
    assert(Rule(target: "2001:db8::42").line == "ip6-cidr, 2001:db8::42/128, proxy")
    assert(Rule(target: "192.0.2.1").target == "192.0.2.1/32")
    assert(destinationHost("https://example.net:443/a?query=private#data") == "example.net")
    assert(destinationHost("[2001:db8::9]:443") == "2001:db8::9")
    assert(destinationHost("2001:db8::9") == "2001:db8::9")
    assert(destinationHost("api.example.net:443") == "api.example.net")
    assert(ActivityEntry(["session": "7", "name": "not-a-host"]).host == nil)
    assert(ActivityEntry(["url": "https://api.example.net/a?q=private"]).host == "api.example.net")
    let metrics = StatusItem.parse(#"{"vpn":{"running":true,"traffic":512}}"#)
    assert(metrics.count == 2 && metrics[0].value == "是" && metrics[1].value == "512")
    assert(!MCP.isReadable("set_policy") && !MCP.isReadable("get_resource"))
    for bad in [
      "http://10.0.0.1:5555/mcp", "http://127.0.0.1@host:5555/mcp",
      "http://localhost:5555/mcp?token=t", "http://localhost:5555/other",
    ] {
      assert((try? Endpoint(bad, "fake")) == nil)
    }
    let url = CommandLine.arguments[1]
    let endpoint = try Endpoint.parse(
      #"{"mcpServers":{"QX":{"url":"\#(url)","headers":{"Authorization":"Bearer test-key"}}}}"#)
    assert(endpoint.token == "test-key")
    let server = MCP(endpoint)
    let tools = try await server.connect()
    assert(Set(tools).isSuperset(of: MCP.activityTools))
    let keychain = ConnectionStore(service: "local.vqdeck.tests." + UUID().uuidString)
    defer { try? keychain.remove() }
    try keychain.save(endpoint)
    let first = try keychain.load()
    assert(first?.url == endpoint.url && first?.token == endpoint.token)
    try keychain.save(Endpoint(url, "updated-test-key"))
    let second = try keychain.load()
    assert(second?.token == "updated-test-key")
    try keychain.remove()
    let deleted = try keychain.load()
    assert(deleted == nil)
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appending(path: "profile.conf")
    let backup = dir.appending(path: "backup")
    let previous = backup.appending(path: "Previous-filter_local.list")
    let raw = "\u{feff}" + sample
    try Data(raw.utf8).write(to: file)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    let initial = try Book(sample, requireSection: true)
    let added = try QXProfile.update(file, expected: initial, backupFolder: backup) {
      try $0.put(Rule(target: "app.example.test"))
    }
    let firstSaved = try Data(contentsOf: file)
    assert(
      firstSaved
        == Data(
          raw.replacingOccurrences(
            of: "final, proxy", with: "host, app.example.test, proxy\r\nfinal, proxy"
          ).utf8))
    let mode = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
    assert(mode?.intValue == 0o600)
    let firstBackup = try String(contentsOf: previous, encoding: .utf8)
    assert(firstBackup == initial.text && !firstBackup.contains("private"))
    do {
      _ = try QXProfile.update(file, expected: initial, backupFolder: backup) { $0.lines = [] }
      assertionFailure("stale write accepted")
    } catch is Problem {}
    let stillSaved = try Data(contentsOf: file)
    assert(stillSaved == firstSaved)
    _ = try QXProfile.update(file, expected: added, backupFolder: backup) {
      var edited = $0.rules[1]
      edited.enabled = false
      try $0.put(edited)
    }
    let backups = try fm.contentsOfDirectory(atPath: backup.path)
    let lastBackup = try String(contentsOf: previous, encoding: .utf8)
    assert(backups.count == 1 && lastBackup == added.text)
    let edited = try QXProfile(url: file).book
    assert(!edited.rules[1].enabled)
    _ = try QXProfile.update(file, expected: edited, backupFolder: backup) {
      $0.lines.remove(at: 2)
    }
    let restored = try Data(contentsOf: file)
    assert(restored == Data(raw.utf8))
    for invalid in [
      "[general]\nfoo", "[filter_local]\n[filter_local]\n", "[filter_local]\nfoo\r\n",
    ] {
      try Data(invalid.utf8).write(to: file)
      assert((try? QXProfile(url: file)) == nil)
    }
    try Data("[filter_local]\n\n[mitm]\nkey = private\n".utf8).write(to: file)
    _ = try QXProfile.update(file, expected: Book(), backupFolder: backup) {
      try $0.put(Rule(target: "example.test"))
    }
    let filled = try String(contentsOf: file, encoding: .utf8)
    assert(filled == "[filter_local]\nhost, example.test, proxy\n\n[mitm]\nkey = private\n")
    let live = try Book(await server.read("get_configuration"), requireSection: true)
    assert(live.lines == ["final, proxy"] && live.lines != added.lines)
    var report = VPNReport(try await server.read("get_overview"))
    report.includePolicies(try await server.read("list_policies"))
    report.includeTraffic(try await server.read("get_traffic"))
    assert(report.running == true && report.traffic.count == 1 && report.metrics.count == 5)
    assert(report.policies.count == 1 && report.policies[0].value == "Proxy → Test")
    assert(VPNReport(#"{"mcp":{"connected":true}}"#).running == nil)
    let group = try Policy.parse(await server.read("list_policies"))[0]
    assert(group.current == "Proxy" && group.choices == ["Proxy", "Demo"])
    let policies = try Policy.parse(
      """
      {"policies":[
        {"name":"proxy","type":"proxy","route":["proxy","Tokyo"]},
        {"name":"Auto","type":"available","selectable":[],"candidates":["Osaka","Tokyo","Osaka",""]},
        {"name":"Media","type":"static","route":["Media","Auto","Osaka"],
         "selectable":["Auto","DIRECT","reject","Seoul"],"candidates":["Hidden"]},
        {"name":"Other","type":"static","route":["Other","Paris"]}
      ]}
      """)
    assert(policies[1].choices == ["Osaka", "Tokyo"] && !policies[1].editable)
    assert(policies[2].choices == ["Auto", "DIRECT", "reject", "Seoul"])
    assert(policies[2].matchingTags(policies[2].choices, query: "osaka") == ["Auto"])
    assert(policies[2].matchingTags(policies[2].choices, query: "seoul") == ["Seoul"])
    assert(
      policies[0].choices.isEmpty
        && policies[0].displayTags(in: policies) == ["Tokyo", "Osaka", "Seoul", "Paris"])
    assert(policies[3].displayTags(in: policies) == ["Paris"])
    assert(Policy.preferred(in: policies, route: [])?.name == "Media")
    assert(Policy.preferred(in: policies, route: ["proxy", "Tokyo"])?.name == "proxy")
    let automatic = Policy(name: "Auto", kind: "available", route: [], choices: ["Demo"])
    assert((try? QXCommand.select(automatic, "Demo").request()) == nil)
    assert((try? QXCommand.dns("192.0.2.1", "A").request()) == nil)
    assert((try? QXCommand.latency((0...10).map(String.init)).request()) == nil)
    assert((try? QXCommand.run(String(repeating: "字", count: 11000)).request()) == nil)
    assert(!MCP.isReadable("run_script") && !MCP.isReadable("select_policy"))
    _ = try await server.execute(.select(group, "Demo"))
    let after = try Policy.parse(await server.read("list_policies"))
    assert(after.first?.current == "Demo")
    let ms = try Measurement.parse(await server.execute(.latency(["Demo"])), requested: ["Demo"])
    assert(ms.first?.total == "52 ms" && ms.first?.handshake == "14 ms")
    let tags = ["failed", "Tokyo 02", "missing", "Osaka 01", "tie"]
    let measurements = try Measurement.parse(
      """
      {"results":[{"server":"failed","failed":true,"total_milliseconds":0},
                  {"server":"Tokyo 02","total_milliseconds":82},
                  {"server":"Osaka 01","total_milliseconds":46.5},
                  {"server":"tie","total_milliseconds":82}]}
      """, requested: tags)
    let timings = Dictionary(uniqueKeysWithValues: measurements.map { ($0.tag, $0) })
    assert(timings["failed"]?.milliseconds == nil && timings["missing"]?.milliseconds == nil)
    assert(timings["Osaka 01"]?.milliseconds == 46.5)
    assert(NodeOrder.original.sorted(tags, using: timings) == tags)
    assert(
      NodeOrder.latency.sorted(tags, using: timings) == [
        "Osaka 01", "Tokyo 02", "tie", "failed", "missing",
      ])
    assert(NodeOrder.name.sorted(["JP 10", "JP 2"], using: timings) == ["JP 2", "JP 10"])
    let cache = try await server.records("get_dns_cache")
    assert((cache["records"] as? [Object])?.count == 2)
    let dns = try await server.execute(.dns("example.test", "A"))
    assert(dns.contains("192.0.2.1"))
    _ = try await server.execute(.clear)
    let files = Resource.parse(
      "[task_local]\n0,15 * * * * test.js, tag=Daily\n;event-network ignored.js\n[filter_remote]\nhttps://example.test/filter?token=hidden, tag=Docs\n"
    )
    assert(files.count == 2 && files[0].location == "test.js" && files[1].title == "Docs")
    let rewrite = Resource.parse(
      "[rewrite_local]\n^https://sample.test url script-response-body helper.js")[0]
    assert(
      !rewrite.task && rewrite.location == "helper.js"
        && (try? QXCommand.task(rewrite).request()) == nil)
    _ = try await server.resource(files[1])
    _ = try await server.execute(.task(files[0]))
    let script = try await server.execute(.run("$done();"))
    let engine = Engine(script.json as! Object)!
    let logText = try await server.engineLog(engine.index)
    assert(logText == "hello\nworld")
    _ = try await server.records("list_js_engines")
    _ = try await server.execute(.stop(engine))
    _ = try await server.tunnelLog()
    _ = try await server.records("tailscale_status")
    _ = try await server.execute(.ping("100.64.0.1"))
    print(
      "PASS: policy readback, latency, DNS pagination, action validation, tasks, scripts, base64 logs, resources and peers"
    )
    let kinds = await server.logKinds()
    assert(kinds == ["tcp", "udp", "dns_reject", "engine"])
    let page2 = try ActivityEntry.parse(
      await server.activity("list_request_logs", kind: "udp", cursor: "page2"))
    assert(page2.first?.title == "Next")
    let http =
      "POST /demo HTTP/1.1\r\nContent-Type: text/plain\r\n\r\nrequest-test\r\nHTTP/1.1 200 OK\r\n\r\nresponse-test"
    assert(BodyPreview.text(http, side: "request") == "request-test")
    assert(BodyPreview.text(http, side: "response") == "response-test")
    let log = try ActivityEntry.parse(await server.activity("list_request_logs"))[0]
    let content = try await server.activity("get_request_log", item: log.fields)
    assert(content.contains("GET /test"))
    let session = try ActivityEntry.parse(await server.activity("list_http_capture_sessions"))[0]
    let record = try ActivityEntry.parse(
      await server.activity("list_http_captures", session: session.fields))[0]
    assert(record.title == "example.test/api")
    let body = try await server.activity(
      "get_http_capture", session: session.fields, item: record.fields)
    assert(BodyPreview.text(body, side: "request") == "hello")
    let response = BodyPreview.text(body, side: "response")
    assert(response.contains("world") && !response.contains("test-placeholder"))
    assert("apple\npear".filteredLines("PEA") == "pear")
    assert(!BodyPreview.redact("Authorization: Bearer test-key").contains("test-key"))
    assert(!BodyPreview.redact("token=secret&ok=1").contains("secret"))
    print(
      "PASS: isolated test keychain CRUD, QX section writes, stale edit rejection, single backup, MCP readback, VPN metrics, policies, HTTP activity metadata, body separation and redaction, local search"
    )
    let rows = Connection.parse(try await server.read("list_active_connections"))
    assert(
      rows.count == 2 && rows[1].policy == "Media → Proxy" && rows[0].host == "test.example"
        && rows[0].policy == "DIRECT")
    let config = try await server.read("get_configuration")
    let rules = try Book(config, requireSection: true)
    assert(rules.text == "final, proxy")
    print(
      "PASS: rule edits, validation, section isolation, network counters, local endpoint, MCP session, SSE, connections, configuration link"
    )
  }
}
