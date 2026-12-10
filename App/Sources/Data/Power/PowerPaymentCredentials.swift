import Foundation
import Security

/// 缴费登录独立保存，不进入 JSON 备份。
enum PowerPaymentCredentials {
    struct Account: Codable { var username: String; var password: String }
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.schedr.power.payment",
         kSecAttrAccount as String: "login"]
    }
    static func load() -> Account? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }
    static func save(_ account: Account) throws {
        let data = try JSONEncoder().encode(account)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var request = query
            request[kSecValueData as String] = data
            request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(request as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw PowerAPI.PowerError.message("登录凭据保存失败（\(status)）")
        }
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
}

/// 网页会话键来自官网 Login mutation；限制为已核实的同源页面。
enum PowerPaymentPortal {
    static let startURL = URL(string: "http://wxykt.tiangong.edu.cn/plat/shouyeUser?synAccessSource=h5")!
    static func bootstrapScript(token: String) -> String {
        let encoded = String(data: try! JSONSerialization.data(withJSONObject: [token]), encoding: .utf8)!
        return """
        if (location.origin === 'http://wxykt.tiangong.edu.cn') {
            sessionStorage.setItem('access_token', \(encoded)[0]);
            sessionStorage.setItem('token_type', 'bearer');
            sessionStorage.setItem('agentType', 'h5');
        }
        """
    }
}
