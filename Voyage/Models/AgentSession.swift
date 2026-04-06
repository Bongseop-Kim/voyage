import CloudKit

struct AgentSession {
    let id: UUID
    var agentId: UUID
    var threadId: String
    var lastTurnAt: Date
    var lastRunId: String
    var rateLimitResetsAt: Date?
}

extension AgentSession {
    static let recordType = "AgentSession"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let agentIdString = record["agentId"] as? String, let agentId = UUID(uuidString: agentIdString),
            let threadId = record["threadId"] as? String,
            let lastTurnAt = record["lastTurnAt"] as? Date,
            let lastRunId = record["lastRunId"] as? String
        else { return nil }
        self.id = id; self.agentId = agentId; self.threadId = threadId
        self.lastTurnAt = lastTurnAt; self.lastRunId = lastRunId
        self.rateLimitResetsAt = record["rateLimitResetsAt"] as? Date
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: AgentSession.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["agentId"] = agentId.uuidString; record["threadId"] = threadId
        record["lastTurnAt"] = lastTurnAt; record["lastRunId"] = lastRunId; record["rateLimitResetsAt"] = rateLimitResetsAt
        return record
    }
}
