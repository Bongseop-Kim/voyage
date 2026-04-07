import XCTest
import CloudKit
@testable import Voyage

final class VoyageProjectTests: XCTestCase {
    func test_toCKRecord_containsAllFields() {
        let id = UUID()
        let now = Date()
        let project = VoyageProject(id: id, name: "테스트 프로젝트", goal: "AI 에이전트 오케스트레이션", stack: "Swift, CloudKit", context: "1인 개발자 툴", createdAt: now)
        let record = project.toCKRecord()
        XCTAssertEqual(record.recordType, "Project")
        XCTAssertEqual(record["id"] as? String, id.uuidString)
        XCTAssertEqual(record["name"] as? String, "테스트 프로젝트")
        XCTAssertEqual(record["goal"] as? String, "AI 에이전트 오케스트레이션")
        XCTAssertEqual(record["stack"] as? String, "Swift, CloudKit")
        XCTAssertEqual(record["context"] as? String, "1인 개발자 툴")
        XCTAssertEqual(record["createdAt"] as? Date, now)
    }
    func test_initFromCKRecord_roundTrip() {
        let id = UUID()
        let now = Date()
        let original = VoyageProject(id: id, name: "왕복 테스트", goal: "목표", stack: "스택", context: "맥락", createdAt: now)
        let record = original.toCKRecord()
        let restored = VoyageProject(record: record)
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored?.id, id)
        XCTAssertEqual(restored?.name, "왕복 테스트")
    }
    func test_initFromCKRecord_missingField_returnsNil() {
        let record = CKRecord(recordType: "Project", recordID: CKRecord.ID(recordName: UUID().uuidString))
        record["id"] = UUID().uuidString
        XCTAssertNil(VoyageProject(record: record))
    }
}
