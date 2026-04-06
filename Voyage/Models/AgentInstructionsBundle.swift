import CloudKit

struct AgentInstructionsBundle {
    let id: UUID
    var agentId: UUID
    var mode: InstructionsBundleMode
    var content: String
    var filePath: String
    var updatedAt: Date
}

extension AgentInstructionsBundle {
    static let recordType = "AgentInstructionsBundle"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let agentIdString = record["agentId"] as? String, let agentId = UUID(uuidString: agentIdString),
            let modeRaw = record["mode"] as? String, let mode = InstructionsBundleMode(rawValue: modeRaw),
            let content = record["content"] as? String,
            let filePath = record["filePath"] as? String,
            let updatedAt = record["updatedAt"] as? Date
        else { return nil }
        self.id = id; self.agentId = agentId; self.mode = mode
        self.content = content; self.filePath = filePath; self.updatedAt = updatedAt
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: AgentInstructionsBundle.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["agentId"] = agentId.uuidString; record["mode"] = mode.rawValue
        record["content"] = content; record["filePath"] = filePath; record["updatedAt"] = updatedAt
        return record
    }
}
