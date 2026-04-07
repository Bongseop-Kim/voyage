import XCTest
import CloudKit
@testable import Voyage

final class ApprovalRequestTests: XCTestCase {
    func test_toCKRecord_pendingCodexRequest() {
        let now = Date()
        let request = ApprovalRequest(id: UUID(), agentId: UUID(), kind: .shell, payload: #"{"command":"rm -rf /tmp"}"#, status: .pending, triggerKind: .commandExecution, toolName: nil, decidedByKind: nil, decidedById: nil, decidedAt: nil, decisionNote: nil, createdAt: now)
        let record = request.toCKRecord()
        XCTAssertEqual(record.recordType, "ApprovalRequest")
        XCTAssertEqual(record["kind"] as? String, "shell")
        XCTAssertEqual(record["status"] as? String, "pending")
        XCTAssertEqual(record["triggerKind"] as? String, "commandExecution")
        XCTAssertNil(record["toolName"])
    }
    func test_toCKRecord_approvedGeminiRequest() {
        let now = Date()
        let request = ApprovalRequest(id: UUID(), agentId: UUID(), kind: .fileWrite, payload: "{}", status: .approved, triggerKind: .hook, toolName: "write_file", decidedByKind: .user, decidedById: "user-123", decidedAt: now, decisionNote: "승인", createdAt: now)
        let record = request.toCKRecord()
        XCTAssertEqual(record["kind"] as? String, "file_write")
        XCTAssertEqual(record["triggerKind"] as? String, "hook")
        XCTAssertEqual(record["toolName"] as? String, "write_file")
        XCTAssertEqual(record["decidedByKind"] as? String, "user")
    }
    func test_roundTrip() {
        let now = Date()
        let original = ApprovalRequest(id: UUID(), agentId: UUID(), kind: .hire, payload: "{}", status: .rejected, triggerKind: .fileChange, toolName: nil, decidedByKind: .agent, decidedById: "agent-456", decidedAt: now, decisionNote: "거절", createdAt: now)
        let restored = ApprovalRequest(record: original.toCKRecord())
        XCTAssertNotNil(restored); XCTAssertEqual(restored?.kind, .hire); XCTAssertEqual(restored?.status, .rejected)
    }
}
