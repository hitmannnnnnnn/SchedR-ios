import CryptoKit
import XCTest
@testable import SchedR

/// 密码加密。
///
/// 分两层测：
///  · **算法与格式**：用注入的密钥测，任何环境都能跑（这是主路径）；
///  · **Keychain 密钥管理**：只在有 Keychain 权限时可跑，否则 `XCTSkip` 并说明原因 ——
///    CI 是未签名构建，`SecItemAdd` 会返回 -34018，这一层在 CI 上跑不了。
///    不能因为「green」就假装它被覆盖了。
final class CryptoTests: XCTestCase {

    /// 固定的 32 字节密钥（AES-256）。用常量而不是随机，
    /// 这样「密文长度」这类断言不会因密钥长度变化而飘。
    private let testKey = SymmetricKey(
        data: Data((0..<32).map { UInt8($0) })
    )
    private var otherKey: SymmetricKey {
        SymmetricKey(data: Data((0..<32).map { UInt8(255 - $0) }))
    }

    // MARK: - 算法层（总能跑）

    func testSealOpenRoundTripASCII() throws {
        let plain = "tjpU-2021-abc"
        let sealed = try Crypto.seal(plain, key: testKey)
        XCTAssertEqual(try Crypto.open(sealed, key: testKey), plain)
    }

    func testSealOpenRoundTripChineseAndSymbols() throws {
        let plain = "密码 pass·word！@#￥%…&*（）"
        XCTAssertEqual(try Crypto.open(try Crypto.seal(plain, key: testKey), key: testKey), plain)
    }

    func testSealOpenEmptyString() throws {
        XCTAssertEqual(try Crypto.open(try Crypto.seal("", key: testKey), key: testKey), "")
    }

    func testSealOpenLongInput() throws {
        let plain = String(repeating: "很长的一串密码", count: 200)
        XCTAssertEqual(try Crypto.open(try Crypto.seal(plain, key: testKey), key: testKey), plain)
    }

    /// 与 Android 逐字节兼容的前提：`iv(12) || ciphertext || tag(16)`。
    func testCiphertextLayoutMatchesAndroid() throws {
        let sealed = try Crypto.seal("abc", key: testKey)   // 3 字节明文
        let data = try XCTUnwrap(Data(base64Encoded: sealed))

        XCTAssertEqual(data.count, 12 + 3 + 16, "nonce + 明文 + tag")
        XCTAssertEqual(sealed, data.base64EncodedString(), "应为合法 base64")
    }

    func testNonceIsRandomPerEncryption() throws {
        // 相同明文两次加密必须不同，否则泄露「两个密码是否相同」
        let a = try Crypto.seal("same-password", key: testKey)
        let b = try Crypto.seal("same-password", key: testKey)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(try Crypto.open(a, key: testKey), "same-password")
        XCTAssertEqual(try Crypto.open(b, key: testKey), "same-password")
    }

    func testWrongKeyCannotOpen() throws {
        // 换设备、密钥不同 → 解不开。上层据此提示「请重新登录」。
        let sealed = try Crypto.seal("secret", key: testKey)
        XCTAssertThrowsError(try Crypto.open(sealed, key: otherKey))
    }

    func testDecryptRejectsGarbage() {
        XCTAssertNil(Crypto.decryptOrNil("不是 base64"))
        XCTAssertNil(Crypto.decryptOrNil(""))

        XCTAssertThrowsError(try Crypto.open("@@@not-base64@@@", key: testKey)) { error in
            guard let cryptoError = error as? CryptoError,
                  case .badPayload = cryptoError else {
                return XCTFail("应报 badPayload，实际：\(error)")
            }
        }
    }

    func testTruncatedPayloadIsRejected() throws {
        let sealed = try Crypto.seal("hello", key: testKey)
        let data = try XCTUnwrap(Data(base64Encoded: sealed))
        let truncated = data.prefix(20)          // 不足以构成 nonce+tag
        XCTAssertThrowsError(
            try Crypto.open(truncated.base64EncodedString(), key: testKey)
        )
    }

    func testTamperedTagFailsAuthentication() throws {
        let sealed = try Crypto.seal("hello world", key: testKey)
        var data = [UInt8](try XCTUnwrap(Data(base64Encoded: sealed)))
        data[data.count - 1] ^= 0xFF             // 翻转 tag 最后一字节
        XCTAssertThrowsError(try Crypto.open(Data(data).base64EncodedString(), key: testKey))
    }

    func testTamperedNonceFailsAuthentication() throws {
        let sealed = try Crypto.seal("hello world", key: testKey)
        var data = [UInt8](try XCTUnwrap(Data(base64Encoded: sealed)))
        data[0] ^= 0x01                          // 改 nonce
        XCTAssertThrowsError(try Crypto.open(Data(data).base64EncodedString(), key: testKey))
    }

    // MARK: - Keychain 层（环境依赖）

    private func requireKeychain() throws {
        do {
            _ = try Crypto.encrypt("probe")
        } catch CryptoError.keychain {
            throw XCTSkip("当前构建无法访问 Keychain（未签名），跳过密钥管理测试")
        }
    }

    func testKeychainRoundTrip() throws {
        try requireKeychain()
        let sealed = try Crypto.encrypt("persist-me")
        XCTAssertEqual(Crypto.decryptOrNil(sealed), "persist-me")
    }

    func testKeyIsStableAcrossCalls() throws {
        try requireKeychain()
        let sealed = try Crypto.encrypt("persist-me")
        for _ in 0..<5 {
            XCTAssertEqual(Crypto.decryptOrNil(sealed), "persist-me")
        }
    }

    func testProductionCiphertextIsAndroidCompatible() throws {
        try requireKeychain()
        // 走真实密钥的那条路径，密文格式同样必须是 nonce+密文+tag
        let data = try XCTUnwrap(Data(base64Encoded: try Crypto.encrypt("abc")))
        XCTAssertEqual(data.count, 12 + 3 + 16)
    }
}
