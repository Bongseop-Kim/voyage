import XCTest
import CloudKit
@testable import Voyage

final class BudgetPolicyTests: XCTestCase {
    func test_toCKRecord_allFields() {
        let id = UUID(); let agentId = UUID()
        let policy = BudgetPolicy(id: id, agentId: agentId, windowKind: .monthly, limitTokens: 1_000_000, warnPercent: 75, hardStopEnabled: true, maxTokensPerRun: 50_000)
        let record = policy.toCKRecord()
        XCTAssertEqual(record.recordType, "BudgetPolicy")
        XCTAssertEqual(record["windowKind"] as? String, "monthly")
        XCTAssertEqual(record["limitTokens"] as? Int, 1_000_000)
        XCTAssertEqual(record["hardStopEnabled"] as? Int, 1)
        XCTAssertEqual(record["maxTokensPerRun"] as? Int, 50_000)
    }
    func test_toCKRecord_nilMaxTokensPerRun() {
        let policy = BudgetPolicy(id: UUID(), agentId: UUID(), windowKind: .lifetime, limitTokens: 500_000, warnPercent: 80, hardStopEnabled: false, maxTokensPerRun: nil)
        XCTAssertNil(policy.toCKRecord()["maxTokensPerRun"])
    }
    func test_roundTrip() {
        let original = BudgetPolicy(id: UUID(), agentId: UUID(), windowKind: .monthly, limitTokens: 200_000, warnPercent: 75, hardStopEnabled: true, maxTokensPerRun: 10_000)
        let restored = BudgetPolicy(record: original.toCKRecord())
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored?.hardStopEnabled, true); XCTAssertEqual(restored?.maxTokensPerRun, 10_000)
    }
}
