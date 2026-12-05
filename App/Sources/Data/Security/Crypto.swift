import Foundation
import CryptoKit
import Security

/// 本机加密保存教务密码。
///
/// Android 用 Android Keystore 里的 AES-256-GCM 密钥；iOS 用 Keychain 里存的一把
/// 随机 256 位对称密钥。硬件差异：
///  · Android Keystore 可以是硬件-backed（TEE/StrongBox）；
///  · iOS 的 Secure Enclave **只支持 P-256 非对称密钥**，不做 AES，
///    所以这里只能是「Keychain（软件保护）+ CryptoKit AES-GCM」。
///    仍然满足「密钥不出 Keychain、密文不落明文密码」的目标。
///
/// ★ 密文格式与 Android 逐字节兼容：
///   Android 的 `Cipher(AES/GCM/NoPadding).doFinal()` 返回 `ciphertext || tag`，
///   拼上 `cipher.iv`（12 字节）后 base64，即 `iv || ciphertext || tag`；
///   CryptoKit 的 `AES.GCM.SealedBox.combined` 正是 `nonce || ciphertext || tag`。
///   两边格式一致，所以备份包可以跨平台搬迁 —— 只是密钥在各自设备上，
///   搬过去解不开时会走 decryptOrNil 返回 nil（和 Android 行为相同）。
enum CryptoError: Error {
    case keychain(OSStatus)
    case sealFailed
    case badPayload
}

enum Crypto {
    private static let service = "com.schedr.crypto"
    private static let account = "timetable_master_key"
    private static let keyLock = NSLock()
    nonisolated(unsafe) private static var cachedKey: SymmetricKey?

    static func encrypt(_ plain: String) throws -> String {
        try seal(plain, key: try masterKey())
    }

    /// 解密失败返回 nil。
    ///
    /// 最常见的场景：从另一台设备（或重装后）导入备份 —— 里面的密文是用旧设备的
    /// 密钥加的，本机解不开。上层拿到 nil 就给「请重新登录」，
    /// 不要把异常名甩到界面上。
    static func decryptOrNil(_ encoded: String) -> String? {
        try? decrypt(encoded)
    }

    static func decrypt(_ encoded: String) throws -> String {
        try open(encoded, key: try masterKey())
    }

    // MARK: - 纯算法（密钥由参数给，便于测试）

    /// 加密。格式 `nonce(12) || ciphertext || tag(16)`，与 Android 的
    /// `iv || ciphertext || tag` 逐字节一致。
    ///
    /// 把密钥做成参数是为了让测试能在**没有 Keychain 的环境**（CI 未签名构建）
    /// 里验证算法与格式；生产路径仍然只用 `masterKey()`。
    static func seal(_ plain: String, key: SymmetricKey) throws -> String {
        let sealed = try AES.GCM.seal(Data(plain.utf8), using: key)
        guard let combined = sealed.combined else { throw CryptoError.sealFailed }
        return combined.base64EncodedString()
    }

    static func open(_ encoded: String, key: SymmetricKey) throws -> String {
        guard let data = Data(base64Encoded: encoded) else { throw CryptoError.badPayload }
        let box = try AES.GCM.SealedBox(combined: data)
        let opened = try AES.GCM.open(box, using: key)
        guard let text = String(data: opened, encoding: .utf8) else { throw CryptoError.badPayload }
        return text
    }

    // MARK: - 密钥管理

    private static func masterKey() throws -> SymmetricKey {
        keyLock.lock()
        defer { keyLock.unlock() }
        if let cachedKey { return cachedKey }
        let data = try existingKeyData() ?? createKeyData()
        let key = SymmetricKey(data: data)
        cachedKey = key
        return key
    }

    private static func existingKeyData() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            return item as? Data
        case errSecItemNotFound:
            return nil
        default:
            throw CryptoError.keychain(status)
        }
    }

    private static func createKeyData() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        let randomStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard randomStatus == errSecSuccess else { throw CryptoError.keychain(randomStatus) }

        let data = Data(bytes)
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            // 首次解锁后可读：避免锁屏时后台任务读不到设置里的凭据
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw CryptoError.keychain(status) }
        return data
    }
}
