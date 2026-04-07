import XCTest
@testable import Voyage

final class ContextBuilderTests: XCTestCase {
    var tempDir: URL!
    var builder: ContextBuilder!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("VoyageTest-\(UUID().uuidString)")
        builder = ContextBuilder(baseDirectory: tempDir)
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func test_prepareWorkspace_codex_createsWorkspaceDirectory() throws {
        let agentId = UUID()
        try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: "# 에이전트 지침")
        let path = tempDir.appendingPathComponent("agents/\(agentId.uuidString)/workspace")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
    }

    func test_prepareWorkspace_codex_writesAgentsMd() throws {
        let agentId = UUID()
        let content = "# 테스트\n목표: AI 오케스트레이션"
        try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: content)
        let path = tempDir.appendingPathComponent("agents/\(agentId.uuidString)/workspace/AGENTS.md")
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), content)
    }

    func test_prepareWorkspace_codex_doesNotCreateSettingsJson() throws {
        let agentId = UUID()
        try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: "내용")
        let path = tempDir.appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    func test_prepareWorkspace_gemini_createsSettingsJson() throws {
        let agentId = UUID()
        try builder.prepareWorkspace(agentId: agentId, llmKind: .gemini, content: "# 지침")
        let path = tempDir.appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
    }

    func test_prepareWorkspace_gemini_settingsJsonContainsContextAndHooks() throws {
        let agentId = UUID()
        try builder.prepareWorkspace(agentId: agentId, llmKind: .gemini, content: "내용")
        let path = tempDir.appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as! [String: Any]
        let context = json["context"] as! [String: Any]
        XCTAssertEqual(context["fileName"] as! [String], ["AGENTS.md"])
        let hooks = json["hooks"] as! [String: Any]
        let beforeTool = hooks["BeforeTool"] as! [[String: Any]]
        XCTAssertFalse(beforeTool.isEmpty)
        XCTAssertEqual(beforeTool[0]["matcher"] as! String, "run_shell_command|write_file|replace")
    }

    func test_prepareWorkspace_gemini_hookCommandPath() throws {
        let agentId = UUID()
        try builder.prepareWorkspace(agentId: agentId, llmKind: .gemini, content: "내용")
        let path = tempDir.appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as! [String: Any]
        let hooks = (json["hooks"] as! [String: Any])["BeforeTool"] as! [[String: Any]]
        let command = (hooks[0]["hooks"] as! [[String: Any]])[0]["command"] as! String
        XCTAssertEqual(command, "~/.Voyage/hooks/approval.sh")
    }

    func test_prepareWorkspace_gemini_hookTimeout_is86400000() throws {
        let agentId = UUID()
        try builder.prepareWorkspace(agentId: agentId, llmKind: .gemini, content: "내용")
        let path = tempDir.appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as! [String: Any]
        let hooks = (json["hooks"] as! [String: Any])["BeforeTool"] as! [[String: Any]]
        let timeout = (hooks[0]["hooks"] as! [[String: Any]])[0]["timeout"] as! Int
        XCTAssertEqual(timeout, 86_400_000)
    }

    func test_prepareWorkspace_overwritesExistingAgentsMd() throws {
        let agentId = UUID()
        try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: "초기 내용")
        try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: "갱신된 내용")
        let path = tempDir.appendingPathComponent("agents/\(agentId.uuidString)/workspace/AGENTS.md")
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), "갱신된 내용")
    }

    func test_buildHeartbeatPrompt_containsAllSections() {
        let agentId = UUID()
        let runId = "run-\(UUID().uuidString)"
        let prompt = builder.buildHeartbeatPrompt(agentId: agentId, runId: runId, budgetRemaining: 42_000, taskList: "- [x] API 설계\n- [ ] DB 마이그레이션", recentLogs: "2026-04-06 info: 작업 시작")
        XCTAssertTrue(prompt.contains("AGENT_ID=\(agentId.uuidString)"))
        XCTAssertTrue(prompt.contains("RUN_ID=\(runId)"))
        XCTAssertTrue(prompt.contains("BUDGET_REMAINING=42000"))
        XCTAssertTrue(prompt.contains("현재 Task:"))
        XCTAssertTrue(prompt.contains("최근 로그 (최대 20건):"))
    }

    func test_buildHeartbeatPrompt_format_matchesSpec() {
        let agentId = UUID()
        let prompt = builder.buildHeartbeatPrompt(agentId: agentId, runId: "test-run", budgetRemaining: 0, taskList: "없음", recentLogs: "없음")
        let agentLine = prompt.range(of: "AGENT_ID=")!.lowerBound
        let runLine = prompt.range(of: "RUN_ID=")!.lowerBound
        let budgetLine = prompt.range(of: "BUDGET_REMAINING=")!.lowerBound
        let taskSection = prompt.range(of: "현재 Task:")!.lowerBound
        let logSection = prompt.range(of: "최근 로그 (최대 20건):")!.lowerBound
        XCTAssertLessThan(agentLine, runLine)
        XCTAssertLessThan(runLine, budgetLine)
        XCTAssertLessThan(budgetLine, taskSection)
        XCTAssertLessThan(taskSection, logSection)
    }
}
