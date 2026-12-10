import XCTest
@testable import TGYou

final class WeComPaymentLinkTests: XCTestCase {
    func testTargetFragmentSurvivesNestedURL() throws {
        let launch = try XCTUnwrap(URLComponents(url: WeComPaymentLink.launchURL, resolvingAgainstBaseURL: false))
        XCTAssertEqual(launch.scheme, "wxwork")
        XCTAssertEqual(launch.host, "openurl")
        XCTAssertNil(launch.fragment)
        XCTAssertEqual(launch.percentEncodedQuery,
                       "url=http%3A%2F%2Fwxykt.tiangong.edu.cn%2Fcharge-app%2F%23%2Fpays%3Fid%3D468")
        XCTAssertEqual(launch.queryItems?.first(where: { $0.name == "url" })?.value,
                       "http://wxykt.tiangong.edu.cn/charge-app/#/pays?id=468")
    }
}
