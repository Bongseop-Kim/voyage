import XCTest
import CloudKit
@testable import Voyage

final class BudgetIncidentTests: XCTestCase {
    func test_toCKRecord_allFields() {
        let now = Date(); let approvalId = UUID()
        let incident = BudgetIncident(id: UUID(), agentId: UUID(), policyId: UUID(), thresholdKind: .hardStop, triggeredAt: now, resolvedAt: nil, linkedApprovalId: approvalId)
        let record = incident.toCKRecord()
        XCTAssertEqual(record.recordType, "BudgetIncident")
        XCTAssertEqual(record["thresholdKind"] as? String, "hard_stop")
        XCTAssertEqual(record["linkedApprovalId"] as? String, approvalId.uuidString)
        XCTAssertNil(record["resolvedAt"])
    }
    func test_roundTrip_withResolvedAt() {
        let now = Date()
        let original = BudgetIncident(id: UUID(), agentId: UUID(), policyId: UUID(), thresholdKind: .warn, triggeredAt: now, resolvedAt: now, linkedApprovalId: nil)
        let restored = BudgetIncident(record: original.toCKRecord())
        XCTAssertNotNil(restored); XCTAssertEqual(restored?.thresholdKind, .warn); XCTAssertNil(restored?.linkedApprovalId)
    }
}
