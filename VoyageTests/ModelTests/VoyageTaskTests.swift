import XCTest
import CloudKit
@testable import Voyage

final class VoyageTaskTests: XCTestCase {
    func test_toCKRecord_allFields() {
        let id = UUID(); let projectId = UUID(); let agentId = UUID(); let parentId = UUID(); let now = Date()
        let task = VoyageTask(id: id, projectId: projectId, assignedAgentId: agentId, title: "기능 구현", status: .inProgress, priority: .high, executionRunId: "run-001", executionLockedAt: now, requestDepth: 2, parentId: parentId, startedAt: now, completedAt: nil)
        let record = task.toCKRecord()
        XCTAssertEqual(record.recordType, "Task")
        XCTAssertEqual(record["status"] as? String, "in_progress")
        XCTAssertEqual(record["priority"] as? String, "high")
        XCTAssertEqual(record["requestDepth"] as? Int, 2)
        XCTAssertEqual(record["parentId"] as? String, parentId.uuidString)
        XCTAssertNil(record["completedAt"])
    }
    func test_roundTrip_minimalFields() {
        let original = VoyageTask(id: UUID(), projectId: UUID(), assignedAgentId: nil, title: "미할당", status: .backlog, priority: .normal, executionRunId: nil, executionLockedAt: nil, requestDepth: 0, parentId: nil, startedAt: nil, completedAt: nil)
        let restored = VoyageTask(record: original.toCKRecord())
        XCTAssertNotNil(restored); XCTAssertNil(restored?.assignedAgentId); XCTAssertEqual(restored?.requestDepth, 0)
    }
}
