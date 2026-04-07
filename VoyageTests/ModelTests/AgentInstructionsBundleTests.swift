import XCTest
import CloudKit
@testable import Voyage

final class AgentInstructionsBundleTests: XCTestCase {
    func test_toCKRecord_managedMode() {
        let bundle = AgentInstructionsBundle(id: UUID(), agentId: UUID(), mode: .managed, content: "지시문 내용", filePath: "", updatedAt: Date())
        let record = bundle.toCKRecord()
        XCTAssertEqual(record.recordType, "AgentInstructionsBundle")
        XCTAssertEqual(record["mode"] as? String, "managed")
        XCTAssertEqual(record["content"] as? String, "지시문 내용")
    }
    func test_roundTrip() {
        let now = Date()
        let original = AgentInstructionsBundle(id: UUID(), agentId: UUID(), mode: .managed, content: "내용", filePath: "", updatedAt: now)
        let restored = AgentInstructionsBundle(record: original.toCKRecord())
        XCTAssertNotNil(restored); XCTAssertEqual(restored?.mode, .managed); XCTAssertEqual(restored?.updatedAt, now)
    }
}
