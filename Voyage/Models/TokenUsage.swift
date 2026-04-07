import CloudKit

struct TokenUsage {
    let id: UUID
    var agentId: UUID
    var runId: String
    var provider: TokenProvider
    var inputTokens: Int
    var outputTokens: Int
    var cachedInputTokens: Int
    var partial: Bool
    var recordedAt: Date
}

extension TokenUsage {
    static let recordType = "TokenUsage"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let agentIdString = record["agentId"] as? String, let agentId = UUID(uuidString: agentIdString),
            let runId = record["runId"] as? String,
            let providerRaw = record["provider"] as? String, let provider = TokenProvider(rawValue: providerRaw),
            let inputTokens = record["inputTokens"] as? Int,
            let outputTokens = record["outputTokens"] as? Int,
            let cachedInputTokens = record["cachedInputTokens"] as? Int,
            let partialInt = record["partial"] as? Int,
            let recordedAt = record["recordedAt"] as? Date
        else { return nil }
        self.id = id; self.agentId = agentId; self.runId = runId; self.provider = provider
        self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cachedInputTokens = cachedInputTokens; self.partial = partialInt != 0; self.recordedAt = recordedAt
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: TokenUsage.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["agentId"] = agentId.uuidString; record["runId"] = runId
        record["provider"] = provider.rawValue; record["inputTokens"] = inputTokens
        record["outputTokens"] = outputTokens; record["cachedInputTokens"] = cachedInputTokens
        record["partial"] = partial ? 1 : 0; record["recordedAt"] = recordedAt
        return record
    }
}
