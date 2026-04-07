// VoyageTests/EngineTests/CKSubscriptionSetupTests.swift
import XCTest
import CloudKit
@testable import Voyage

final class CKSubscriptionSetupTests: XCTestCase {

    func test_buildSubscription_hasCorrectRecordType() {
        let sub = CKSubscriptionSetup.buildApprovalRequestSubscription()
        guard let querySub = sub as? CKQuerySubscription else {
            XCTFail("CKQuerySubscription이어야 한다")
            return
        }
        XCTAssertEqual(querySub.recordType, "ApprovalRequest")
    }

    func test_buildSubscription_hasCorrectSubscriptionID() {
        let sub = CKSubscriptionSetup.buildApprovalRequestSubscription()
        XCTAssertEqual(sub.subscriptionID, CKSubscriptionSetup.subscriptionID)
    }

    func test_buildSubscription_firesOnRecordCreation() {
        let sub = CKSubscriptionSetup.buildApprovalRequestSubscription()
        guard let querySub = sub as? CKQuerySubscription else {
            XCTFail("CKQuerySubscription이어야 한다")
            return
        }
        XCTAssertTrue(querySub.querySubscriptionOptions.contains(.firesOnRecordCreation))
        XCTAssertFalse(querySub.querySubscriptionOptions.contains(.firesOnRecordUpdate))
        XCTAssertFalse(querySub.querySubscriptionOptions.contains(.firesOnRecordDeletion))
    }

    func test_buildSubscription_notificationInfo_configured() {
        let sub = CKSubscriptionSetup.buildApprovalRequestSubscription()
        XCTAssertNotNil(sub.notificationInfo)
        XCTAssertNotNil(sub.notificationInfo?.alertLocalizationKey)
        XCTAssertTrue(sub.notificationInfo?.shouldBadge == true)
    }

    func test_subscriptionID_isStableConstant() {
        XCTAssertEqual(CKSubscriptionSetup.subscriptionID, "approval-request-push")
    }
}
