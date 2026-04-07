import Foundation

struct ContextBuilder {
    let baseDirectory: URL

    init(baseDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Voyage")) {
        self.baseDirectory = baseDirectory
    }

    func prepareWorkspace(agentId: UUID, llmKind: LLMKind, content: String) throws {
        let workspaceURL = workspaceDirectory(for: agentId)
        try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
        try content.write(to: workspaceURL.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        if llmKind == .gemini {
            try writeGeminiSettings(workspaceURL: workspaceURL)
        }
    }

    func buildHeartbeatPrompt(agentId: UUID, runId: String, budgetRemaining: Int, taskList: String, recentLogs: String) -> String {
        let trimmedLogs = recentLogs
            .split(separator: "\n", omittingEmptySubsequences: false)
            .suffix(20)
            .joined(separator: "\n")
        return "AGENT_ID=\(agentId.uuidString)\nRUN_ID=\(runId)\nBUDGET_REMAINING=\(budgetRemaining)\n\n현재 Task:\n\(taskList)\n\n최근 로그 (최대 20건):\n\(trimmedLogs)"
    }

    func workspaceDirectory(for agentId: UUID) -> URL {
        baseDirectory.appendingPathComponent("agents/\(agentId.uuidString)/workspace")
    }

    private func writeGeminiSettings(workspaceURL: URL) throws {
        let geminiDir = workspaceURL.appendingPathComponent(".gemini")
        try FileManager.default.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        let settings: [String: Any] = [
            "context": ["fileName": ["AGENTS.md"]],
            "hooks": ["BeforeTool": [
                ["matcher": "run_shell_command|write_file|replace",
                 "hooks": [["type": "command", "name": "Voyage-approval", "command": baseDirectory.appendingPathComponent("hooks/approval.sh").path, "timeout": 86_400_000]]]
            ]]
        ]
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: geminiDir.appendingPathComponent("settings.json"), options: .atomic)
    }
}
