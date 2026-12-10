import XCTest
@testable import TGYou

final class WeComPaymentLinkTests: XCTestCase {
    func testTargetFragmentSurvivesNestedURL() throws {
        let launch = try XCTUnwrap(URLComponents(url: WeComPaymentLink.launchURL, resolvingAgainstBaseURL: false))
        XCTAssertEqual(launch.scheme, "wxwork")
        XCTAssertEqual(launch.host, "openurl")
        XCTAssertNil(launch.fragment)
        XCTAssertEqual(launch.queryItems?.first(where: { $0.name == "url" })?.value,
                       "http://wxykt.tiangong.edu.cn/charge-app/#/pays?id=468")
    }
}
