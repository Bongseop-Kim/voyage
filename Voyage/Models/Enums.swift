// Voyage/Models/Enums.swift

enum LLMKind: String, Codable, CaseIterable {
    case codex
    case gemini
}

enum AgentStatus: String, Codable {
    case active
    case paused
    case stopped
}

enum PauseReason: String, Codable {
    case manual
    case budget
    case system
    case rateLimit
}

enum AuthKind: String, Codable {
    case oauth
    case vertexAI
}

enum BudgetWindowKind: String, Codable {
    case monthly
    case lifetime
}

enum BudgetThresholdKind: String, Codable {
    case warn
    case hardStop = "hard_stop"
}

enum TaskStatus: String, Codable {
    case backlog
    case todo
    case inProgress = "in_progress"
    case blocked
    case done
    case cancelled
}

enum TaskPriority: String, Codable {
    case high
    case normal
    case low
}

enum ApprovalKind: String, Codable {
    case fileWrite = "file_write"
    case shell
    case hire
    case budget
    case other
}

enum ApprovalStatus: String, Codable {
    case pending
    case approved
    case rejected
}

enum ApprovalTriggerKind: String, Codable {
    case commandExecution
    case fileChange
    case hook
}

enum DecidedByKind: String, Codable {
    case user
    case agent
}

enum LogStream: String, Codable {
    case output
    case system
}

enum LogLevel: String, Codable {
    case info
    case warn
    case error
}

enum TokenProvider: String, Codable {
    case codex
    case gemini
}

enum InstructionsBundleMode: String, Codable {
    case managed
    case external
}
