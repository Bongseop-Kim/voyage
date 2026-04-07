import CloudKit

struct BudgetPolicy {
    let id: UUID
    var agentId: UUID
    var windowKind: BudgetWindowKind
    var limitTokens: Int
    var warnPercent: Int
    var hardStopEnabled: Bool
    var maxTokensPerRun: Int?
}

extension BudgetPolicy {
    static let recordType = "BudgetPolicy"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let agentIdString = record["agentId"] as? String, let agentId = UUID(uuidString: agentIdString),
            let windowKindRaw = record["windowKind"] as? String, let windowKind = BudgetWindowKind(rawValue: windowKindRaw),
            let limitTokens = record["limitTokens"] as? Int,
            let warnPercent = record["warnPercent"] as? Int,
            let hardStopInt = record["hardStopEnabled"] as? Int
        else { return nil }
        guard limitTokens >= 0, (0...100).contains(warnPercent) else { return nil }
        let maxTokensPerRun = record["maxTokensPerRun"] as? Int
        if let max = maxTokensPerRun, max < 0 { return nil }
        self.id = id; self.agentId = agentId; self.windowKind = windowKind
        self.limitTokens = limitTokens; self.warnPercent = warnPercent; self.hardStopEnabled = hardStopInt != 0
        self.maxTokensPerRun = maxTokensPerRun
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: BudgetPolicy.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["agentId"] = agentId.uuidString; record["windowKind"] = windowKind.rawValue
        record["limitTokens"] = limitTokens; record["warnPercent"] = warnPercent
        record["hardStopEnabled"] = hardStopEnabled ? 1 : 0; record["maxTokensPerRun"] = maxTokensPerRun
        return record
    }
}
