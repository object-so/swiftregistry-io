import XCTest
import RegistryCore

final class JFrogAuthResultTests: XCTestCase {
    func testClassification() {
        for hasToken in [false, true] {
            // 2xx 는 도달 가능하다는 뜻일 뿐, 토큰이 통했다는 증거가 아니다.
            for code in [200, 204, 299] {
                let result = JFrogAuthResult.classify(statusCode: code, hasToken: hasToken)
                XCTAssertEqual(result.status, .ok)
                XCTAssertNil(result.authenticated)
            }
            // 인증 실패를 확정하는 것은 401 뿐이다.
            let unauthorized = JFrogAuthResult.classify(statusCode: 401, hasToken: hasToken)
            XCTAssertEqual(unauthorized.status, .unauthorized)
            XCTAssertEqual(unauthorized.authenticated, hasToken ? false : nil)
            // 403 은 올바른 토큰의 권한 부족일 수 있다.
            let forbidden = JFrogAuthResult.classify(statusCode: 403, hasToken: hasToken)
            XCTAssertEqual(forbidden.status, .forbidden)
            XCTAssertNil(forbidden.authenticated)
            for code in [199, 300, 302, 404, 500] {
                XCTAssertEqual(JFrogAuthResult.classify(statusCode: code, hasToken: hasToken).status, .unexpected)
            }
            XCTAssertEqual(JFrogAuthResult.classify(statusCode: nil, hasToken: hasToken).status, .unreachable)
        }
    }
}
