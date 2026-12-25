import XCTest
@testable import OneRoofCore

/// ONR-122 (2026-12-17 validation): a red foundations check froze One Roof on a modal dialog with nobody at the Mac.
final class LaunchAttentionTests: XCTestCase {
    func test_ONR122_onlyAnOwnerLaunchAtAnActiveAppIsAttended() {
        XCTAssertFalse(LaunchAttention.unattended(hasParent: false, isReview: false, scheduled: false, requested: false, appActive: true))
        XCTAssertTrue(LaunchAttention.unattended(hasParent: true, isReview: false, scheduled: false, requested: false, appActive: true))   // helper
        XCTAssertTrue(LaunchAttention.unattended(hasParent: false, isReview: true, scheduled: false, requested: false, appActive: true))   // companion
        XCTAssertTrue(LaunchAttention.unattended(hasParent: false, isReview: false, scheduled: true, requested: false, appActive: true))   // 11 pm run
        XCTAssertTrue(LaunchAttention.unattended(hasParent: false, isReview: false, scheduled: false, requested: true, appActive: true))   // agent / iPad
        XCTAssertTrue(LaunchAttention.unattended(hasParent: false, isReview: false, scheduled: false, requested: false, appActive: false)) // away
    }
}
