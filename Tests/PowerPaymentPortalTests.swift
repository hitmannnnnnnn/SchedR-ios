import XCTest
import JavaScriptCore
@testable import TGYou

final class PowerPaymentPortalTests: XCTestCase {
    func testSessionInjectionPreservesEscapedSyntheticToken() throws {
        // 合成 token：验证引号和换行不能逃逸为脚本，不是真实凭据。
        let token = "synthetic\";globalThis.leaked=true;//\nnext"
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("var location={origin:'http://wxykt.tiangong.edu.cn'};var values={};var sessionStorage={setItem:function(k,v){values[k]=v;}};")
        context.evaluateScript(PowerPaymentPortal.bootstrapScript(token: token))
        XCTAssertNil(context.exception)
        XCTAssertEqual(context.evaluateScript("values.access_token")?.toString(), token)
        XCTAssertTrue(context.evaluateScript("typeof leaked === 'undefined'")?.toBool() == true)
        XCTAssertEqual(context.evaluateScript("values.token_type")?.toString(), "bearer")
    }
    func testSessionIsNotInjectedIntoOtherOrigins() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("var location={origin:'http://example.invalid'};var count=0;var sessionStorage={setItem:function(){count++;}};")
        context.evaluateScript(PowerPaymentPortal.bootstrapScript(token: "synthetic"))
        XCTAssertNil(context.exception)
        XCTAssertEqual(context.evaluateScript("count")?.toInt32(), 0)
        XCTAssertFalse(PowerPaymentPortal.startURL.absoluteString.contains("synthetic"))
    }
}
