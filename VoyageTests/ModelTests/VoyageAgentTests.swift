import XCTest
import CloudKit
@testable import Voyage

final class VoyageAgentTests: XCTestCase {
    func test_toCKRecord_codexAgent_containsAllFields() {
        let id = UUID(); let projectId = UUID()
        let agent = VoyageAgent(id: id, projectId: projectId, name: "코덱스 에이전트", llmKind: .codex, heartbeatInterval: 3600, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
        let record = agent.toCKRecord()
        XCTAssertEqual(record.recordType, "Agent")
        XCTAssertEqual(record["llmKind"] as? String, "codex")
        XCTAssertEqual(record["heartbeatInterval"] as? Int, 3600)
        XCTAssertEqual(record["status"] as? String, "active")
        XCTAssertNil(record["pauseReason"]); XCTAssertNil(record["authKind"])
    }
    func test_toCKRecord_geminiAgent_authKindPresent() {
        let agent = VoyageAgent(id: UUID(), projectId: UUID(), name: "제미나이", llmKind: .gemini, heartbeatInterval: 1800, status: .paused, pauseReason: .rateLimit, reportsTo: nil, authKind: .oauth, lastHeartbeatAt: Date())
        let record = agent.toCKRecord()
        XCTAssertEqual(record["llmKind"] as? String, "gemini")
        XCTAssertEqual(record["pauseReason"] as? String, "rateLimit")
        XCTAssertEqual(record["authKind"] as? String, "oauth")
    }
    func test_initFromCKRecord_roundTrip_withOptionals() {
        let id = UUID(); let reportsToId = UUID(); let now = Date()
        let original = VoyageAgent(id: id, projectId: UUID(), name: "에이전트", llmKind: .gemini, heartbeatInterval: 900, status: .stopped, pauseReason: .budget, reportsTo: reportsToId, authKind: .vertexAI, lastHeartbeatAt: now)
        let restored = VoyageAgent(record: original.toCKRecord())
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored?.id, id); XCTAssertEqual(restored?.llmKind, .gemini)
        XCTAssertEqual(restored?.pauseReason, .budget); XCTAssertEqual(restored?.reportsTo, reportsToId)
    }
    func test_initFromCKRecord_invalidLLMKind_returnsNil() {
        let record = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString))
        record["id"] = UUID().uuidString; record["projectId"] = UUID().uuidString
        record["name"] = "에이전트"; record["llmKind"] = "unknown_llm"
        record["heartbeatInterval"] = 3600; record["status"] = "active"
        XCTAssertNil(VoyageAgent(record: record))
    }
}
