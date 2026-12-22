import SwiftUI

private struct FocusSearch: FocusedValueKey {
  typealias Value = () -> Void
}
extension FocusedValues {
  var focusSearch: (() -> Void)? {
    get { self[FocusSearch.self] }
    set { self[FocusSearch.self] = newValue }
  }
}
struct FindCommands: Commands {
  @FocusedValue(\.focusSearch) private var focus
  var body: some Commands {
    CommandGroup(after: .textEditing) {
      Button("在当前页面查找") { focus?() }.keyboardShortcut("f", modifiers: .command).disabled(
        focus == nil)
    }
  }
}
struct PageSearch: View {
  let prompt: String
  @Binding var query: String
  var onFocus: () -> Void = {}
  @FocusState private var active: Bool
  private func focusField() {
    onFocus()
    active = true
  }
  var body: some View {
    HStack {
      Button("在当前页面查找", systemImage: "magnifyingglass", action: focusField)
        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        .keyboardShortcut("f", modifiers: .command)
      TextField(prompt, text: $query).textFieldStyle(.plain).focused($active).accessibilityLabel(
        prompt)
      if !query.isEmpty {
        Button("清除", systemImage: "xmark.circle.fill") {
          query = ""
          active = true
        }.labelStyle(.iconOnly).buttonStyle(.plain)
      }
    }.padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
      .overlay(
        RoundedRectangle(cornerRadius: 10).stroke(active ? Color.accentColor : .clear, lineWidth: 2)
      )
      .focusedSceneValue(\.focusSearch, focusField)
      .help("在当前页面查找 ⌘F")
  }
}
extension String {
  func filteredLines(_ query: String) -> String {
    guard !query.isEmpty else { return self }
    let hits = components(separatedBy: .newlines).filter {
      $0.localizedCaseInsensitiveContains(query)
    }
    return hits.isEmpty ? "没有匹配的行" : hits.joined(separator: "\n")
  }
}
