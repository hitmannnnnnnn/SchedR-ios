import XCTest
@testable import SchedR

/// 密码加密（Keychain 密钥 + CryptoKit AES-GCM）。
///
/// 这块之前**零测试**，而它保护的是教务密码 —— 出问题不是崩溃，是数据泄露
/// 或者换设备后密码永久解不开。用真实 Keychain 跑，不做 mock：
/// mock 掉了就等于没测密钥管理。
final class CryptoTests: XCTestCase {

    /// 有些环境（没有 Keychain 权限的 runner）连密钥都建不出来。
    /// 那种情况下**跳过并说明原因**，而不是让整套测试红掉 —— 也不伪造结果。
    private func requireKeychain() throws {
        do {
            _ = try Crypto.encrypt("probe")
        } catch CryptoError.keychain {
            throw XCTSkip("当前环境无法访问 Keychain，跳过加密测试")
        }
    }

    // MARK: - 往返

    func testRoundTripASCII() throws {
        try requireKeychain()
        let plain = "tjpU-2021-abc"
        let sealed = try Crypto.encrypt(plain)
        XCTAssertEqual(try Crypto.decrypt(sealed), plain)
        XCTAssertEqual(Crypto.decryptOrNil(sealed), plain)
    }

    func testRoundTripChineseAndSymbols() throws {
        try requireKeychain()
        let plain = "密码 pass·word！@#￥%…&*（）"
        let sealed = try Crypto.encrypt(plain)
        XCTAssertEqual(try Crypto.decrypt(sealed), plain)
    }

    func testRoundTripEmptyString() throws {
        try requireKeychain()
        // 空密码虽然业务上不该出现，但加密层不该崩
        let sealed = try Crypto.encrypt("")
        XCTAssertEqual(try Crypto.decrypt(sealed), "")
    }

    func testLongInputRoundTrip() throws {
        try requireKeychain()
        let plain = String(repeating: "很长的一串密码", count: 200)
        XCTAssertEqual(try Crypto.decrypt(try Crypto.encrypt(plain)), plain)
    }

    // MARK: - 密文形态

    /// 与 Android 逐字节兼容的前提：`iv(12) || ciphertext || tag(16)`。
    func testCiphertextLayoutMatchesAndroid() throws {
        try requireKeychain()
        let plain = "abc"                       // 3 字节明文
        let sealed = try Crypto.encrypt(plain)
        let data = try XCTUnwrap(Data(base64Encoded: sealed))

        XCTAssertEqual(data.count, 12 + 3 + 16, "nonce + 明文 + tag")
        XCTAssertEqual(sealed, data.base64EncodedString(), "应为合法 base64")
    }

    func testNonceIsRandomPerEncryption() throws {
        try requireKeychain()
        // 相同明文两次加密必须得到不同密文，否则等于暴露「两个密码是否相同」
        let plain = "same-password"
        let a = try Crypto.encrypt(plain)
        let b = try Crypto.encrypt(plain)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(try Crypto.decrypt(a), plain)
        XCTAssertEqual(try Crypto.decrypt(b), plain)
    }

    // MARK: - 失败路径

    func testDecryptRejectsGarbage() {
        XCTAssertNil(Crypto.decryptOrNil("不是 base64"))
        XCTAssertNil(Crypto.decryptOrNil(""))

        // 非法 base64 必须报 badPayload，而不是别的错
        XCTAssertThrowsError(try Crypto.decrypt("@@@not-base64@@@")) { error in
            guard let cryptoError = error as? CryptoError,
                  case .badPayload = cryptoError else {
                return XCTFail("应报 badPayload，实际：\(error)")
            }
        }
    }

    func testDecryptRejectsTruncatedPayload() throws {
        try requireKeychain()
        let sealed = try Crypto.encrypt("hello")
        let data = try XCTUnwrap(Data(base64Encoded: sealed))
        let truncated = data.prefix(20)          // 不足以构成 nonce+tag
        XCTAssertNil(Crypto.decryptOrNil(truncated.base64EncodedString()))
    }

    /// 篡改密文任意一个字节，解密必须失败（AES-GCM 的认证标签会拒绝）。
    ///
    /// 这正是「换了设备、密钥不同」时的表现：解不开 → 上层提示重新登录。
    func testTamperedCiphertextFailsAuthentication() throws {
        try requireKeychain()
        let sealed = try Crypto.encrypt("hello world")
        var data = [UInt8](try XCTUnwrap(Data(base64Encoded: sealed)))
        data[data.count - 1] ^= 0xFF             // 翻转 tag 的最后一字节

        XCTAssertNil(Crypto.decryptOrNil(Data(data).base64EncodedString()))
    }

    func testTamperedNonceFails() throws {
        try requireKeychain()
        let sealed = try Crypto.encrypt("hello world")
        var data = [UInt8](try XCTUnwrap(Data(base64Encoded: sealed)))
        data[0] ^= 0x01                          // 改 nonce
        XCTAssertNil(Crypto.decryptOrNil(Data(data).base64EncodedString()))
    }

    // MARK: - 密钥稳定性

    /// 同一台设备上密钥必须稳定：否则本次加密、下次启动就解不开了。
    func testKeyIsStableAcrossCalls() throws {
        try requireKeychain()
        let sealed = try Crypto.encrypt("persist-me")
        // 多次加解密走的是同一个 Keychain 密钥
        for _ in 0..<5 {
            XCTAssertEqual(Crypto.decryptOrNil(sealed), "persist-me")
        }
    }
}
