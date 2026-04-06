import XCTest
import CloudKit
@testable import Voyage

final class AgentSessionTests: XCTestCase {
    func test_toCKRecord_withRateLimitResetsAt() {
        let now = Date()
        let session = AgentSession(id: UUID(), agentId: UUID(), threadId: "thread-abc123", lastTurnAt: now, lastRunId: "run-001", rateLimitResetsAt: now)
        let record = session.toCKRecord()
        XCTAssertEqual(record.recordType, "AgentSession")
        XCTAssertEqual(record["threadId"] as? String, "thread-abc123")
        XCTAssertNotNil(record["rateLimitResetsAt"])
    }
    func test_roundTrip_nilRateLimitResetsAt() {
        let original = AgentSession(id: UUID(), agentId: UUID(), threadId: "thread-xyz", lastTurnAt: Date(), lastRunId: "run-002", rateLimitResetsAt: nil)
        let restored = AgentSession(record: original.toCKRecord())
        XCTAssertNotNil(restored); XCTAssertNil(restored?.rateLimitResetsAt)
    }
}
