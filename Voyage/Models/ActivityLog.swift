import CloudKit

struct ActivityLog {
    let id: UUID
    var agentId: UUID
    var runId: String
    var stream: LogStream
    var level: LogLevel
    var redactedPayload: String
    var summary: String?
    let createdAt: Date
}

extension ActivityLog {
    static let recordType = "ActivityLog"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let agentIdString = record["agentId"] as? String, let agentId = UUID(uuidString: agentIdString),
            let runId = record["runId"] as? String,
            let streamRaw = record["stream"] as? String, let stream = LogStream(rawValue: streamRaw),
            let levelRaw = record["level"] as? String, let level = LogLevel(rawValue: levelRaw),
            let redactedPayload = record["redactedPayload"] as? String,
            let createdAt = record["createdAt"] as? Date
        else { return nil }
        self.id = id; self.agentId = agentId; self.runId = runId; self.stream = stream
        self.level = level; self.redactedPayload = redactedPayload
        self.summary = record["summary"] as? String; self.createdAt = createdAt
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: ActivityLog.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["agentId"] = agentId.uuidString; record["runId"] = runId
        record["stream"] = stream.rawValue; record["level"] = level.rawValue
        record["redactedPayload"] = redactedPayload; record["summary"] = summary; record["createdAt"] = createdAt
        return record
    }
}
