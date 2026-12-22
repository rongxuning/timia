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

    func testRefreshLockSerializesConcurrentCalls() async throws {
        let counter = OverlapCounter()
        async let first: Void = SharedMobileSession.withRefreshLock {
            await counter.enter()
            try await Task.sleep(for: .milliseconds(80))
            await counter.leave()
            return ()
        }
        async let second: Void = SharedMobileSession.withRefreshLock {
            await counter.enter()
            try await Task.sleep(for: .milliseconds(80))
            await counter.leave()
            return ()
        }
        _ = try await (first, second)
        let maxOverlap = await counter.maxOverlap
        XCTAssertEqual(maxOverlap, 1)
    }
}

private actor OverlapCounter {
    private var inFlight = 0
    private(set) var maxOverlap = 0

    func enter() {
        inFlight += 1
        maxOverlap = max(maxOverlap, inFlight)
    }

    func leave() {
        inFlight -= 1
    }
}
