import SwiftUI

struct Rule: Identifiable {
  static let kinds = [
    "host", "host-suffix", "host-keyword", "host-wildcard", "ip-cidr", "ip6-cidr", "geoip",
    "ip-asn", "user-agent", "final",
  ]
  var id = UUID()
  var row: Int?
  var kind = "host-suffix"
  var target = ""
  var policy = "proxy"
  var options = ""
  var enabled = true
  init(target: String = "") {
    self.target = target
    if !target.isEmpty {
      kind = "host"
      var address = in6_addr()
      let ip = target.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
      if inet_pton(AF_INET, ip, &address) == 1 {
        kind = "ip-cidr"
        self.target = ip + "/32"
      } else if inet_pton(AF_INET6, ip, &address) == 1 {
        kind = "ip6-cidr"
        self.target = ip + "/128"
      }
    }
  }
  init?(_ line: String, at index: Int) {
    var s = line.trimmed
    if s.hasPrefix(";") || s.hasPrefix("#") {
      enabled = false
      s.removeFirst()
    }
    let parts = s.components(separatedBy: ",").map(\.trimmed)
    guard let first = parts.first?.lowercased(), Self.kinds.contains(first) else { return nil }
    kind = first
    let i = first == "final" ? 1 : 2
    guard parts.count > i, !parts[i].isEmpty else { return nil }
    if i == 2 { target = parts[1] }
    policy = parts[i]
    options = parts.dropFirst(i + 1).joined(separator: ", ")
    row = index
  }
  var line: String {
    let fields = kind == "final" ? [kind, policy.trimmed] : [kind, target.trimmed, policy.trimmed]
    return (enabled ? "" : ";")
      + (fields + (options.isEmpty ? [] : [options])).joined(separator: ", ")
  }
  var error: String? {
    let value = target.trimmed
    if [target, policy].contains(where: {
      $0.contains(",") || $0.contains(where: \.isNewline) || $0.contains("\0")
    }) {
      return "字段不能包含逗号、换行或空字符。"
    }
    if policy.trimmed.isEmpty || (kind != "final" && value.isEmpty) { return "请填写匹配内容和策略。" }
    if kind.hasPrefix("host")
      && (value.contains(where: \.isWhitespace) || value.contains("/") || value.contains(":"))
    {
      return "请输入域名，不含协议、路径或端口。"
    }
    if kind == "ip-cidr" || kind == "ip6-cidr" {
      let v6 = kind == "ip6-cidr"
      var ip = in6_addr()
      let p = value.components(separatedBy: "/")
      guard p.count == 2, let bits = Int(p[1]), (0...(v6 ? 128 : 32)).contains(bits),
        inet_pton(v6 ? AF_INET6 : AF_INET, p[0], &ip) == 1
      else { return "地址段格式不正确，请检查 IP 和前缀长度。" }
    }
    if kind == "geoip" && value.range(of: "^[a-zA-Z]{2}$", options: .regularExpression) == nil {
      return "请输入两位地区代码。"
    }
    if kind == "ip-asn" && UInt32(value) == nil { return "请输入有效的 ASN 编号。" }
    return nil
  }
}
struct Book {
  var lines: [String] = []
  var rules: [Rule] { lines.enumerated().compactMap { Rule($1, at: $0) } }
  var text: String { lines.joined(separator: "\n") }
  init() {}
  init(_ input: String, requireSection: Bool = false) throws {
    guard !input.contains("\0") else { throw Problem("需要 UTF-8 文本文件。") }
    let all = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
      of: "\r", with: "\n"
    ).components(separatedBy: "\n")
    if requireSection
      || all.contains(where: { $0.trimmed.hasPrefix("[") || $0.hasPrefix("\u{feff}[") })
    {
      lines = Array(all[try Self.section(in: all)])
    } else {
      guard
        all.allSatisfy({ s in
          s.trimmed.isEmpty || s.trimmed.hasPrefix("#") || s.trimmed.hasPrefix(";")
            || Rule(s, at: 0) != nil
        }), all.contains(where: { Rule($0, at: 0) != nil })
      else { throw Problem("未发现支持的分流规则。") }
      lines = all
    }
  }
  static func section(in rows: [String]) throws -> Range<Int> {
    let headers = rows.indices.filter {
      rows[$0].trimmed.hasPrefix("[") || rows[$0].hasPrefix("\u{feff}[")
    }
    let hits = headers.filter {
      rows[$0].trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}")).lowercased()
        == "[filter_local]"
    }
    guard hits.count == 1, let pos = hits.first else {
      throw Problem("配置必须包含唯一的 [filter_local] 段。")
    }
    var tail = headers.first(where: { $0 > pos }) ?? rows.count
    while tail > pos + 1 && rows[tail - 1].trimmed.isEmpty { tail -= 1 }
    return (pos + 1)..<tail
  }
  mutating func put(_ rule: Rule) throws {
    if let err = rule.error { throw Problem(err) }
    if rule.enabled && rule.kind != "final",
      rules.contains(where: {
        $0.enabled && $0.kind == rule.kind
          && $0.target.caseInsensitiveCompare(rule.target) == .orderedSame && $0.row != rule.row
      })
    {
      throw Problem("同一匹配条件已有启用的规则，请编辑原规则。")
    }
    if rule.kind == "final", rule.enabled,
      rules.contains(where: { $0.kind == "final" && $0.enabled && $0.row != rule.row })
    {
      throw Problem("已存在启用的 final 规则，请编辑原规则。")
    }
    if let row = rule.row {
      guard lines.indices.contains(row) else { throw Problem("规则已变化，请重新选择。") }
      if rule.kind == "final", rule.enabled, row != lines.count - 1 {
        lines.remove(at: row)
        lines.append(rule.line)
      } else {
        lines[row] = rule.line
      }
    } else if rule.kind == "final" {
      lines.append(rule.line)
    } else {
      lines.insert(rule.line, at: rules.first(where: { $0.kind == "final" })?.row ?? lines.count)
    }
  }
}
/// Only the filter section is editable. Never serialize a redacted MCP configuration back to disk.
struct QXProfile {
  let range: Range<Int>
  let lines: [String]
  let newline: String
  let book: Book

  init(url: URL) throws {
    let meta = try url.resourceValues(forKeys: [
      .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard url.isFileURL, meta.isRegularFile == true, meta.isSymbolicLink != true,
      (meta.fileSize ?? Int.max) <= 16 * 1024 * 1024
    else {
      throw Problem("请选择 16 MB 以内的 QX 配置文件，不支持符号链接。")
    }
    let input = try Data(contentsOf: url)
    let raw = String(decoding: input, as: UTF8.self)
    guard raw.utf8.elementsEqual(input), !raw.contains("\0") else {
      throw Problem("配置必须为 UTF-8 文本。")
    }
    let eol = raw.contains("\r\n") ? "\r\n" : (raw.contains("\r") ? "\r" : "\n")
    let rows = raw.components(separatedBy: eol)
    guard !rows.contains(where: { $0.contains("\r") || $0.contains("\n") }) else {
      throw Problem("混合换行格式，未更改文件。")
    }
    range = try Book.section(in: rows)
    var section = Book()
    section.lines = Array(rows[range])
    lines = rows
    newline = eol
    book = section
  }
  static func update(
    _ url: URL, expected: Book, backupFolder: URL, change: (inout Book) throws -> Void
  ) throws -> Book {
    var coordinationError: NSError?
    var result: Result<Book, Error>?
    NSFileCoordinator().coordinate(
      writingItemAt: url, options: .forReplacing, error: &coordinationError
    ) { target in
      result = Result {
        let current = try Self(url: target)
        if expected.lines != current.book.lines {
          throw Problem("分流规则已变化，未写入。请重新读取配置，再选择要修改的规则。")
        }
        var next = current.book
        try change(&next)
        guard next.lines != current.book.lines else { return next }
        var content = current.lines
        content.replaceSubrange(current.range, with: next.lines)
        let fm = FileManager.default
        try fm.createDirectory(
          at: backupFolder, withIntermediateDirectories: true,
          attributes: [.posixPermissions: 0o700])
        let backup = backupFolder.appending(path: "Previous-filter_local.list")
        guard backup.standardizedFileURL != url.standardizedFileURL else {
          throw Problem("不能将备份作为配置。")
        }
        let oldData = Data(current.lines.joined(separator: current.newline).utf8)
        let temp = try fm.url(
          for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: temp) }
        let staged = temp.appending(path: "profile.conf")
        try Data(content.joined(separator: current.newline).utf8).write(
          to: staged, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
        guard try Data(contentsOf: target) == oldData else { throw Problem("文件已在其他应用中更改，本次没有写入。") }
        try Data(current.book.text.utf8).write(to: backup, options: .atomic)
        _ = try fm.replaceItemAt(target, withItemAt: staged)
        return next
      }
    }
    if let coordinationError { throw coordinationError }
    guard let result else { throw Problem("无法取得配置文件写入权限。") }
    return try result.get()
  }
}

@MainActor @Observable final class RuleStore {
  private static let key = "linkedQXProfile"
  private(set) var file = UserDefaults.standard.url(forKey: RuleStore.key)
  private(set) var book = Book()
  private(set) var rules = [Rule]()
  private(set) var loaded = false
  private(set) var live = false
  var editing: Rule?
  var message = ""
  var failure: String?
  var notice = ""
  private(set) var revision = 0

  func display(_ next: Book, _ status: String, live: Bool = false) {
    self.live = live
    book = next
    rules = next.rules
    loaded = true
    message = status
  }
  func loadFile() {
    loaded = false
    live = false
    book = Book()
    rules = []
    message = "连接 QX 或选择已关联的配置"
    if let file {
      apply { display(try QXProfile(url: file).book, "已关联文件 · 未核对 QX") }
    }
  }
  func apply(_ work: () throws -> Void) {
    do { try work() } catch { failure = error.localizedDescription }
  }
  @discardableResult func bind(writing: Bool = false) throws -> Bool {
    let panel = NSOpenPanel()
    panel.message = "选择 QX 当前关联的本地或 iCloud 配置，不要选择导出副本。只修改 [filter_local]，仅保留上一版规则。"
    panel.prompt = writing ? "关联并写入" : "关联"
    guard panel.runModal() == .OK, let url = panel.url else { return false }
    let next = try QXProfile(url: url).book
    if loaded && (writing || live || editing?.row != nil) && next.lines != book.lines {
      throw Problem("文件与当前分流规则不同，未关联或写入。请确认 QX 关联的配置后刷新。")
    }
    UserDefaults.standard.set(url, forKey: Self.key)
    file = url
    if !loaded || (!writing && !live) { display(next, "已关联文件") }
    return true
  }
  @discardableResult func write(_ change: (inout Book) throws -> Void) throws -> Bool {
    if file == nil, try !bind(writing: true) { return false }
    guard let file, loaded else { throw Problem("请先重新关联可读取的 QX 配置。") }
    let next = try QXProfile.update(
      file, expected: book,
      backupFolder: URL.applicationSupportDirectory.appending(path: "VQ Deck/Backup"),
      change: change)
    display(next, "已写入 " + file.lastPathComponent)
    revision += 1
    return true
  }
  func export() {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "VQ-Deck.list"
    panel.message = "仅导出规则内容，不包含完整配置。请另存为新文件。"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    apply {
      guard !FileManager.default.fileExists(atPath: url.path) else {
        throw Problem("为避免覆盖原配置，请使用新文件名。")
      }
      try Data((book.text + "\n").utf8).write(to: url, options: .withoutOverwriting)
      message = "已导出 " + url.lastPathComponent
    }
  }
}
struct Editor: View {
  @State var item: Rule
  let store: RuleStore
  @Environment(\.dismiss) private var dismiss
  @State private var error = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(item.row == nil ? "新建规则" : "编辑规则").font(.title2.bold())
      Form {
        Picker("匹配类型", selection: $item.kind) {
          ForEach(Rule.kinds, id: \.self) { Text($0).tag($0) }
        }
        if item.kind != "final" {
          TextField("匹配内容", text: $item.target, prompt: Text("example.com"))
        }
        HStack {
          TextField("策略", text: $item.policy, prompt: Text("输入已有策略组名"))
          Menu("选择") {
            ForEach(
              ["direct", "proxy", "reject"]
                + Set(store.rules.map(\.policy)).subtracting(["direct", "proxy", "reject"]).sorted(),
              id: \.self
            ) { p in Button(p) { item.policy = p } }
          }.fixedSize()
        }
        Toggle("启用", isOn: $item.enabled)
      }
      Text(item.line).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
        .lineLimit(4).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(
          .quaternary, in: RoundedRectangle(cornerRadius: 10))
      Text("只修改关联配置的 [filter_local]，保留上一版规则。保存后自动核对 QX。").font(.callout).foregroundStyle(.secondary)
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      HStack {
        Button(store.file?.lastPathComponent ?? "选择 QX 配置…", systemImage: "folder") {
          do {
            try store.bind()
            error = ""
          } catch { self.error = error.localizedDescription }
        }.lineLimit(1).truncationMode(.middle).help(store.file?.path ?? "选择 QX 已关联的配置")
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(store.file == nil ? "关联并写入…" : "写入 QX 配置") {
          do {
            if let problem = item.error { throw Problem(problem) }
            if try store.write({ try $0.put(item) }) { dismiss() }
          } catch { self.error = error.localizedDescription }
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 460)
  }
}
struct RuleList: View {
  let store: RuleStore
  let connected: Bool
  let read: () -> Void
  @State private var query = ""
  @State private var removal: Rule?
  @State private var filter = 0
  var body: some View {
    let visible = store.rules.filter {
      (query.isEmpty || $0.line.localizedCaseInsensitiveContains(query))
        && (filter == 0 || $0.enabled == (filter == 1))
    }
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Button(store.file?.lastPathComponent ?? "关联 QX 配置…", systemImage: "folder") {
          store.apply { try store.bind() }
        }.keyboardShortcut("o").lineLimit(1).truncationMode(.middle).help(
          store.file?.path ?? "选择 QX 已关联的配置")
        if connected {
          Button("刷新 QX", systemImage: "arrow.clockwise", action: read).keyboardShortcut("r")
        }
        Menu("导出", systemImage: "square.and.arrow.up") {
          Button("另存为 .list 文件") { store.export() }
          Button("复制规则内容") {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(store.book.text, forType: .string) {
              store.message = "已复制，不含节标题"
            }
          }
        }.disabled(store.book.lines.isEmpty).fixedSize()
        Spacer()
        Button("新建规则", systemImage: "plus") { store.editing = Rule() }.buttonStyle(
          .borderedProminent
        ).keyboardShortcut("n")
      }
      HStack {
        PageSearch(prompt: "搜索域名、类型或策略", query: $query)
        Picker("筛选", selection: $filter) {
          Text("全部").tag(0)
          Text("启用").tag(1)
          Text("停用").tag(2)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 180)
      }
      if visible.isEmpty {
        ContentUnavailableView {
          Label(
            store.rules.isEmpty ? "没有可显示的本地分流规则" : "没有匹配的规则",
            systemImage: "point.3.connected.trianglepath.dotted")
        } description: {
          Text(
            store.rules.isEmpty
              ? (store.loaded
                ? "当前只显示 [filter_local]，不包含远程订阅。" : "连接 QX 自动读取，或关联 QX 正在使用的配置。")
              : "换个关键词或清除筛选。")
        } actions: {
          if !store.rules.isEmpty {
            Button("清除筛选") {
              query = ""
              filter = 0
            }
          }
        }
      } else {
        Table(visible) {
          TableColumn("启用") { r in
            Toggle(
              "启用 " + r.target,
              isOn: Binding(
                get: { r.enabled },
                set: { value in
                  store.apply {
                    var edited = r
                    edited.enabled = value
                    try store.write { try $0.put(edited) }
                  }
                })
            ).toggleStyle(.switch).controlSize(.mini).labelsHidden()
          }.width(44)
          TableColumn("类型", value: \.kind).width(min: 78, ideal: 105)
          TableColumn("匹配内容") { r in Text(r.kind == "final" ? "其余请求" : r.target).help(r.line) }
            .width(min: 96, ideal: 146)
          TableColumn("策略") { r in Text(r.policy).fontWeight(.medium).help(r.policy) }.width(
            min: 66, ideal: 90)
          TableColumn("操作") { r in
            HStack(spacing: 8) {
              Button("编辑", systemImage: "pencil") { store.editing = r }.help("编辑规则")
              Button("删除", systemImage: "trash") { removal = r }.help("删除规则")
            }.buttonStyle(.borderless).labelStyle(.iconOnly)
          }.width(66)
        }.clipShape(RoundedRectangle(cornerRadius: 12))
      }
      HStack {
        Text("\(visible.count) / \(store.rules.count) 条")
        Spacer()
        Text(store.message).lineLimit(1)
      }.foregroundStyle(.secondary)
      Label("默认读取 QX。修改会直接写入所选文件的 [filter_local]，只保留上一版规则。", systemImage: "info.circle")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }.padding(24)
      .alert(
        "从 QX 配置中删除规则？",
        isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
        presenting: removal
      ) { r in
        Button("取消", role: .cancel) {}
        Button("删除", role: .destructive) {
          store.apply {
            try store.write { next in
              guard let idx = r.row, next.lines.indices.contains(idx) else {
                throw Problem("规则已变化，请重新选择。")
              }
              next.lines.remove(at: idx)
            }
          }
        }
      } message: { r in
        Text(r.line)
      }
  }
}
