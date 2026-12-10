import Security

/// 移除已下线缴费功能的独立凭据；不读取或影响电量查询账户。
enum RetiredPowerPaymentCleanup {
    static func clear() {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.schedr.power.payment",
            kSecAttrAccount as String: "login"
        ] as CFDictionary)
    }
}
