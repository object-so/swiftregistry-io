import Testing
import RegistryCore

struct JFrogAuthResultTests {
    @Test
    func classification() {
        for hasToken in [false, true] {
            // 2xx 는 도달 가능하다는 뜻일 뿐, 토큰이 통했다는 증거가 아니다.
            for code in [200, 204, 299] {
                let result = JFrogAuthResult.classify(statusCode: code, hasToken: hasToken)
                #expect(result.status == .ok)
                #expect(result.authenticated == nil)
            }
            // 인증 실패를 확정하는 것은 401 뿐이다.
            let unauthorized = JFrogAuthResult.classify(statusCode: 401, hasToken: hasToken)
            #expect(unauthorized.status == .unauthorized)
            #expect(unauthorized.authenticated == (hasToken ? false : nil))
            // 403 은 올바른 토큰의 권한 부족일 수 있다.
            let forbidden = JFrogAuthResult.classify(statusCode: 403, hasToken: hasToken)
            #expect(forbidden.status == .forbidden)
            #expect(forbidden.authenticated == nil)
            for code in [199, 300, 302, 404, 500] {
                #expect(JFrogAuthResult.classify(statusCode: code, hasToken: hasToken).status == .unexpected)
            }
            #expect(JFrogAuthResult.classify(statusCode: nil, hasToken: hasToken).status == .unreachable)
        }
    }
}
