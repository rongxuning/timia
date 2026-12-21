import XCTest
@testable import Timia

final class SharedMobileSessionTests: XCTestCase {
    override func tearDown() {
        SharedMobileSession.clearAccessToken()
        super.tearDown()
    }

    func testFreshTokenSkipsRefresh() {
        SharedMobileSession.saveAccessToken("token-1", expiresAt: Date().addingTimeInterval(120))
        XCTAssertEqual(SharedMobileSession.accessTokenIfFresh(), "token-1")
    }

    func testTokenInsideThirtySecondsIsStale() {
        SharedMobileSession.saveAccessToken("token-2", expiresAt: Date().addingTimeInterval(10))
        XCTAssertNil(SharedMobileSession.accessTokenIfFresh())
    }
}
