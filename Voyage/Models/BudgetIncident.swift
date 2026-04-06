import CloudKit

struct BudgetIncident {
    let id: UUID
    var agentId: UUID
    var policyId: UUID
    var thresholdKind: BudgetThresholdKind
    var triggeredAt: Date
    var resolvedAt: Date?
    var linkedApprovalId: UUID?
}

extension BudgetIncident {
    static let recordType = "BudgetIncident"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let agentIdString = record["agentId"] as? String, let agentId = UUID(uuidString: agentIdString),
            let policyIdString = record["policyId"] as? String, let policyId = UUID(uuidString: policyIdString),
            let thresholdRaw = record["thresholdKind"] as? String, let thresholdKind = BudgetThresholdKind(rawValue: thresholdRaw),
            let triggeredAt = record["triggeredAt"] as? Date
        else { return nil }
        self.id = id; self.agentId = agentId; self.policyId = policyId; self.thresholdKind = thresholdKind
        self.triggeredAt = triggeredAt; self.resolvedAt = record["resolvedAt"] as? Date
        self.linkedApprovalId = (record["linkedApprovalId"] as? String).flatMap(UUID.init(uuidString:))
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: BudgetIncident.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["agentId"] = agentId.uuidString; record["policyId"] = policyId.uuidString
        record["thresholdKind"] = thresholdKind.rawValue; record["triggeredAt"] = triggeredAt
        record["resolvedAt"] = resolvedAt; record["linkedApprovalId"] = linkedApprovalId?.uuidString
        return record
    }
}
