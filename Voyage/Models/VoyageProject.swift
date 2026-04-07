import CloudKit

struct VoyageProject {
    let id: UUID
    var name: String
    var goal: String
    var stack: String
    var context: String
    let createdAt: Date
}

extension VoyageProject {
    static let recordType = "Project"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let name = record["name"] as? String, let goal = record["goal"] as? String,
            let stack = record["stack"] as? String, let context = record["context"] as? String,
            let createdAt = record["createdAt"] as? Date
        else { return nil }
        self.id = id; self.name = name; self.goal = goal; self.stack = stack; self.context = context; self.createdAt = createdAt
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: VoyageProject.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["name"] = name; record["goal"] = goal
        record["stack"] = stack; record["context"] = context; record["createdAt"] = createdAt
        return record
    }
}
