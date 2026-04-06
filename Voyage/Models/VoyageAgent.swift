import CloudKit

struct VoyageAgent {
    let id: UUID
    var projectId: UUID
    var name: String
    var llmKind: LLMKind
    var heartbeatInterval: Int
    var status: AgentStatus
    var pauseReason: PauseReason?
    var reportsTo: UUID?
    var authKind: AuthKind?
    var lastHeartbeatAt: Date?
}

extension VoyageAgent {
    static let recordType = "Agent"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let projectIdString = record["projectId"] as? String, let projectId = UUID(uuidString: projectIdString),
            let name = record["name"] as? String,
            let llmKindRaw = record["llmKind"] as? String, let llmKind = LLMKind(rawValue: llmKindRaw),
            let heartbeatInterval = record["heartbeatInterval"] as? Int,
            let statusRaw = record["status"] as? String, let status = AgentStatus(rawValue: statusRaw)
        else { return nil }
        self.id = id; self.projectId = projectId; self.name = name; self.llmKind = llmKind
        self.heartbeatInterval = heartbeatInterval; self.status = status
        self.pauseReason = (record["pauseReason"] as? String).flatMap(PauseReason.init(rawValue:))
        self.reportsTo = (record["reportsTo"] as? String).flatMap(UUID.init(uuidString:))
        self.authKind = (record["authKind"] as? String).flatMap(AuthKind.init(rawValue:))
        self.lastHeartbeatAt = record["lastHeartbeatAt"] as? Date
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: VoyageAgent.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["projectId"] = projectId.uuidString; record["name"] = name
        record["llmKind"] = llmKind.rawValue; record["heartbeatInterval"] = heartbeatInterval
        record["status"] = status.rawValue; record["pauseReason"] = pauseReason?.rawValue
        record["reportsTo"] = reportsTo?.uuidString; record["authKind"] = authKind?.rawValue
        record["lastHeartbeatAt"] = lastHeartbeatAt
        return record
    }
}
