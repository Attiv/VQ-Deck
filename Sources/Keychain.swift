import Foundation
import Security

struct ConnectionStore {
  let service: String
  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: "Quantumult X",
    ]
  }
  private func check(_ status: OSStatus) throws {
    if status != errSecSuccess {
      throw Problem("钥匙串操作失败（\(status)），请检查本机钥匙串权限。")
    }
  }
  func load() throws -> Endpoint? {
    var req = query
    req[kSecReturnData as String] = true
    req[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let code = SecItemCopyMatching(req as CFDictionary, &result)
    if code == errSecItemNotFound { return nil }
    try check(code)
    guard let data = result as? Data else { throw Problem("钥匙串中的连接信息不可用。") }
    return try Endpoint.parse(String(decoding: data, as: UTF8.self))
  }
  func save(_ e: Endpoint) throws {
    let data = try JSONSerialization.data(withJSONObject: [
      "url": e.url.absoluteString, "token": e.token,
    ])
    var record = query
    record[kSecAttrLabel as String] = "VQ Deck · Quantumult X"
    record[kSecValueData as String] = data
    let code = SecItemAdd(record as CFDictionary, nil)
    if code == errSecDuplicateItem {
      try check(
        SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary))
    } else {
      try check(code)
    }
  }
  func remove() throws {
    let code = SecItemDelete(query as CFDictionary)
    if code != errSecItemNotFound { try check(code) }
  }
}
