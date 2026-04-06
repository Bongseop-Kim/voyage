import XCTest
import CloudKit
@testable import Voyage

final class ActivityLogTests: XCTestCase {
    func test_toCKRecord_allFields() {
        let id = UUID(); let now = Date()
        let log = ActivityLog(id: id, agentId: UUID(), runId: "run-abc", stream: .output, level: .warn, redactedPayload: "API_KEY=***", summary: "마지막 500자", createdAt: now)
        let record = log.toCKRecord()
        XCTAssertEqual(record.recordType, "ActivityLog")
        XCTAssertEqual(record["stream"] as? String, "output")
        XCTAssertEqual(record["level"] as? String, "warn")
        XCTAssertEqual(record["summary"] as? String, "마지막 500자")
    }
    func test_roundTrip_nilSummary() {
        let original = ActivityLog(id: UUID(), agentId: UUID(), runId: "run-xyz", stream: .system, level: .error, redactedPayload: "오류", summary: nil, createdAt: Date())
        let restored = ActivityLog(record: original.toCKRecord())
        XCTAssertNotNil(restored); XCTAssertEqual(restored?.stream, .system); XCTAssertNil(restored?.summary)
    }
}
