import XCTest
import CloudKit
@testable import Voyage

final class WriteQueueTests: XCTestCase {
    func test_enqueue_storesRecord() async {
        let queue = WriteQueue()
        let record = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString))
        await queue.enqueue(record)
        let count = await queue.count
        XCTAssertEqual(count, 1)
    }
    func test_drainAll_returnsAndClearsQueue() async {
        let queue = WriteQueue()
        let r1 = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString))
        let r2 = CKRecord(recordType: "Project", recordID: CKRecord.ID(recordName: UUID().uuidString))
        await queue.enqueue(r1); await queue.enqueue(r2)
        let drained = await queue.drainAll()
        XCTAssertEqual(drained.count, 2)
        let countAfter = await queue.count
        XCTAssertEqual(countAfter, 0)
    }
    func test_enqueue_overflow_dropsOldestRecord() async {
        let queue = WriteQueue()
        let firstRecordName = UUID().uuidString
        let firstRecord = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: firstRecordName))
        await queue.enqueue(firstRecord)
        for _ in 0..<100 {
            await queue.enqueue(CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString)))
        }
        let count = await queue.count
        XCTAssertEqual(count, 100)
        let drained = await queue.drainAll()
        XCTAssertFalse(drained.map(\.recordID.recordName).contains(firstRecordName))
    }
    func test_enqueue_exactlyAtMaxSize_noOverflow() async {
        let queue = WriteQueue()
        for _ in 0..<100 {
            await queue.enqueue(CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString)))
        }
        let count = await queue.count
        XCTAssertEqual(count, 100)
    }
}
