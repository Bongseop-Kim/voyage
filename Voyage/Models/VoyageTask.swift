import CloudKit

struct VoyageTask {
    let id: UUID
    var projectId: UUID
    var assignedAgentId: UUID?
    var title: String
    var status: TaskStatus
    var priority: TaskPriority
    var executionRunId: String?
    var executionLockedAt: Date?
    var requestDepth: Int
    var parentId: UUID?
    var startedAt: Date?
    var completedAt: Date?
}

extension VoyageTask {
    static let recordType = "Task"
    init?(record: CKRecord) {
        guard
            let idString = record["id"] as? String, let id = UUID(uuidString: idString),
            let projectIdString = record["projectId"] as? String, let projectId = UUID(uuidString: projectIdString),
            let title = record["title"] as? String,
            let statusRaw = record["status"] as? String, let status = TaskStatus(rawValue: statusRaw),
            let priorityRaw = record["priority"] as? String, let priority = TaskPriority(rawValue: priorityRaw),
            let requestDepth = record["requestDepth"] as? Int
        else { return nil }
        self.id = id; self.projectId = projectId
        self.assignedAgentId = (record["assignedAgentId"] as? String).flatMap(UUID.init(uuidString:))
        self.title = title; self.status = status; self.priority = priority
        self.executionRunId = record["executionRunId"] as? String
        self.executionLockedAt = record["executionLockedAt"] as? Date
        self.requestDepth = requestDepth
        self.parentId = (record["parentId"] as? String).flatMap(UUID.init(uuidString:))
        self.startedAt = record["startedAt"] as? Date; self.completedAt = record["completedAt"] as? Date
    }
    func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
        let record = existingRecord ?? CKRecord(recordType: VoyageTask.recordType, recordID: CKRecord.ID(recordName: id.uuidString))
        record["id"] = id.uuidString; record["projectId"] = projectId.uuidString
        record["assignedAgentId"] = assignedAgentId?.uuidString; record["title"] = title
        record["status"] = status.rawValue; record["priority"] = priority.rawValue
        record["executionRunId"] = executionRunId; record["executionLockedAt"] = executionLockedAt
        record["requestDepth"] = requestDepth; record["parentId"] = parentId?.uuidString
        record["startedAt"] = startedAt; record["completedAt"] = completedAt
        return record
    }
}
