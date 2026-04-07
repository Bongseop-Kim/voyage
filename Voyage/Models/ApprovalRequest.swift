import CloudKit

struct ApprovalRequest {
    let id: UUID
    var agentId: UUID
    var kind: ApprovalKind
    var payload: String
    var status: ApprovalStatus
    var triggerKind: ApprovalTriggerKind
    var toolName: String?
    var decidedByKind: DecidedByKind?
    var decidedById: String?
    var decidedAt: Date?
    var decisionNote: String?
    let createdAt: Date
}

extension ApprovalRequest {
    static let recordType = "ApprovalRequest"
    init?(record: CKRecord) {
        guard
            record.recordType == ApprovalRequest.recordType,
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let agentIdString = record["agentId"] as? String, let agentId = UUID(uuidString: agentIdString),
            let kindRaw = record["kind"] as? String, let kind = ApprovalKind(rawValue: kindRaw),
            let payload = record["payload"] as? String,
            let statusRaw = record["status"] as? String, let status = ApprovalStatus(rawValue: statusRaw),
            let triggerRaw = record["triggerKind"] as? String, let triggerKind = ApprovalTriggerKind(rawValue: triggerRaw),
            let createdAt = record["createdAt"] as? Date
        else { return nil }
        self.id = id; self.agentId = agentId; self.kind = kind; self.payload = payload
        self.status = status; self.triggerKind = triggerKind
        self.toolName = record["toolName"] as? String
        self.decidedByKind = (record["decidedByKind"] as? String).flatMap(DecidedByKind.init(rawValue:))
        self.decidedById = record["decidedById"] as? String; self.decidedAt = record["decidedAt"] as? Date
        self.decisionNote = record["decisionNote"] as? String; self.createdAt = createdAt
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let matchedRecord = existingRecord.flatMap { $0.recordID.recordName == id.uuidString ? $0 : nil }
        let record = matchedRecord ?? CKRecord(recordType: ApprovalRequest.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["agentId"] = agentId.uuidString; record["kind"] = kind.rawValue
        record["payload"] = payload; record["status"] = status.rawValue; record["triggerKind"] = triggerKind.rawValue
        record["toolName"] = toolName; record["decidedByKind"] = decidedByKind?.rawValue
        record["decidedById"] = decidedById; record["decidedAt"] = decidedAt
        record["decisionNote"] = decisionNote; record["createdAt"] = createdAt
        return record
    }
}
