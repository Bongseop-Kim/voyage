# Voyage Mac App — Plan 2: AgentActor + ContextBuilder + HeartbeatScheduler

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 에이전트 1개를 관리하는 `AgentActor`와, 매 Heartbeat마다 컨텍스트를 구성하는 `ContextBuilder`, 그리고 N개의 AgentActor를 동시 실행 상한 5로 스케줄하는 `HeartbeatScheduler`를 구현한다.

**Architecture:** `AgentActor`는 Swift Actor isolation을 활용해 동일 에이전트의 중복 turn 실행을 구조적으로 차단하고, `AgentRunnerProtocol`을 통해 `AppServerClient`/`ProcessClient` 구현체로부터 분리된다. `ContextBuilder`는 에이전트 초기화 시 `~/.Voyage/agents/{agentId}/workspace/` 디렉터리와 `AGENTS.md`를 생성하고 Gemini 전용 `settings.json`을 추가 생성하며, 매 turn마다 가변 Heartbeat 프롬프트를 조립한다. `HeartbeatScheduler`는 `Task.sleep` 루프로 각 에이전트의 `heartbeatInterval`을 준수하며 turn을 스케줄하고, 동시 실행 중인 AgentActor 수가 5 이상이면 새 turn 시작을 거절한다.

**Tech Stack:** Swift 5.10, SwiftUI, CloudKit, XCTest

---

## 파일 구조

```
~/git/voyage/
├── Voyage/
│   └── Engine/
│       ├── AgentRunnerProtocol.swift      # AppServerClient/ProcessClient 공통 프로토콜
│       ├── AgentActor.swift               # Swift Actor: 에이전트 1개 관리
│       ├── ContextBuilder.swift           # AGENTS.md + settings.json + Heartbeat 프롬프트
│       └── HeartbeatScheduler.swift       # AgentActor × N 관리, 동시 실행 상한 5
└── VoyageTests/
    └── EngineTests/
        ├── AgentActorTests.swift
        ├── ContextBuilderTests.swift
        └── HeartbeatSchedulerTests.swift
```

### 각 파일 책임

| 파일 | 책임 |
|------|------|
| `AgentRunnerProtocol.swift` | `startTurn(context:)`, `interrupt()` 등을 선언. Plan 3(AppServerClient), Plan 4(ProcessClient)가 이 프로토콜을 준수함 |
| `AgentActor.swift` | `actor AgentActor`: `AgentRunnerProtocol` 참조 보유, turn 중복 차단, 상태 관리 |
| `ContextBuilder.swift` | 디렉터리 생성, AGENTS.md 덮어쓰기, Gemini settings.json 생성, Heartbeat 프롬프트 조립 |
| `HeartbeatScheduler.swift` | AgentActor 목록 관리, `Task.sleep` 기반 per-agent 루프, 동시 실행 상한 5 강제 |

---

## Task 1: AgentRunnerProtocol 정의

**Files:**
- Create: `Voyage/Engine/AgentRunnerProtocol.swift`
- Create: `VoyageTests/EngineTests/AgentActorTests.swift` (이 태스크에서는 프로토콜 컴파일 검증만)

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/AgentActorTests.swift
  import XCTest
  @testable import Voyage

  // AgentRunnerProtocol을 준수하는 Mock — 프로토콜 컴파일 검증용
  actor MockAgentRunner: AgentRunnerProtocol {
      var startTurnCallCount = 0
      var interruptCallCount = 0
      var lastContext: String?

      func startTurn(context: String) async throws {
          startTurnCallCount += 1
          lastContext = context
      }

      func interrupt() async throws {
          interruptCallCount += 1
      }
  }

  final class AgentRunnerProtocolTests: XCTestCase {

      func test_mockRunner_conformsToProtocol() async throws {
          let runner: any AgentRunnerProtocol = MockAgentRunner()
          try await runner.startTurn(context: "테스트 컨텍스트")
          try await runner.interrupt()
          // 컴파일 성공 = 프로토콜 준수 확인
          XCTAssertTrue(true)
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Xcode → Product → Test (⌘U)
  Expected: FAIL — "AgentRunnerProtocol" type not found

- [ ] **Step 3: AgentRunnerProtocol.swift 작성**

  ```swift
  // Voyage/Engine/AgentRunnerProtocol.swift

  /// AppServerClient(Codex) 와 ProcessClient(Gemini) 모두가 준수하는 공통 프로토콜.
  /// AgentActor는 이 프로토콜만 참조하며, 구체적 구현체(Plan 3, 4)에 의존하지 않는다.
  protocol AgentRunnerProtocol: Actor {

      /// 새 turn을 시작한다.
      /// - Parameter context: ContextBuilder가 조립한 Heartbeat 프롬프트 문자열
      /// - Throws: 연결 실패, 인증 오류 등 복구 불가 오류 시 throw
      func startTurn(context: String) async throws

      /// 진행 중인 turn을 중단한다.
      /// Codex: turn/interrupt JSON-RPC 전송
      /// Gemini: SIGTERM → SIGKILL
      /// - Throws: 이미 종료된 경우 throw 없이 무시
      func interrupt() async throws
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 1개 테스트 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/AgentRunnerProtocol.swift VoyageTests/EngineTests/AgentActorTests.swift
  git commit -m "feat: AgentRunnerProtocol 정의 (AppServerClient/ProcessClient 공통 인터페이스)"
  ```

---

## Task 2: AgentActor 구현 (turn 중복 차단 + 상태 관리)

**Files:**
- Create: `Voyage/Engine/AgentActor.swift`
- Update: `VoyageTests/EngineTests/AgentActorTests.swift`

- [ ] **Step 1: 테스트 추가 작성**

  ```swift
  // VoyageTests/EngineTests/AgentActorTests.swift (추가)

  final class AgentActorTests: XCTestCase {

      // MARK: - Helpers

      func makeActor(
          agentId: UUID = UUID(),
          llmKind: LLMKind = .codex
      ) -> (AgentActor, MockAgentRunner) {
          let runner = MockAgentRunner()
          let agent = VoyageAgent(
              id: agentId,
              projectId: UUID(),
              name: "테스트 에이전트",
              llmKind: llmKind,
              heartbeatInterval: 3600,
              status: .active,
              pauseReason: nil,
              reportsTo: nil,
              authKind: nil,
              lastHeartbeatAt: nil
          )
          let actor = AgentActor(agent: agent, runner: runner)
          return (actor, runner)
      }

      // MARK: - 초기 상태

      func test_initialState_isIdle() async {
          let (actor, _) = makeActor()
          let isBusy = await actor.isBusy
          XCTAssertFalse(isBusy)
      }

      // MARK: - turn 실행

      func test_startTurn_callsRunnerOnce() async throws {
          let (actor, runner) = makeActor()
          try await actor.startTurn(context: "프롬프트 텍스트")
          let count = await runner.startTurnCallCount
          XCTAssertEqual(count, 1)
      }

      func test_startTurn_passesContextToRunner() async throws {
          let (actor, runner) = makeActor()
          let context = "AGENT_ID=abc\nRUN_ID=xyz"
          try await actor.startTurn(context: context)
          let last = await runner.lastContext
          XCTAssertEqual(last, context)
      }

      // MARK: - 중복 turn 차단

      func test_startTurn_whileBusy_throwsDuplicateTurnError() async throws {
          let (actor, _) = makeActor()

          // MockAgentRunner를 교체: startTurn이 일시 중단되는 슬로우 러너
          let slowRunner = SlowMockAgentRunner(delay: 0.5)
          let agent = VoyageAgent(
              id: UUID(), projectId: UUID(), name: "느린 에이전트",
              llmKind: .codex, heartbeatInterval: 3600,
              status: .active, pauseReason: nil,
              reportsTo: nil, authKind: nil, lastHeartbeatAt: nil
          )
          let slowActor = AgentActor(agent: agent, runner: slowRunner)

          // 첫 turn 비동기 시작
          let firstTask = Task { try await slowActor.startTurn(context: "첫 번째") }
          // 짧은 대기 후 두 번째 turn 시도
          try await Task.sleep(nanoseconds: 50_000_000) // 50ms

          do {
              try await slowActor.startTurn(context: "두 번째")
              XCTFail("두 번째 turn은 AgentActorError.turnAlreadyRunning을 throw해야 함")
          } catch AgentActorError.turnAlreadyRunning {
              // 예상된 오류 — 통과
          }
          firstTask.cancel()
      }

      // MARK: - 중단

      func test_interrupt_callsRunnerInterrupt() async throws {
          let (actor, runner) = makeActor()
          try await actor.startTurn(context: "진행 중")
          try await actor.interrupt()
          let count = await runner.interruptCallCount
          XCTAssertEqual(count, 1)
      }

      func test_interrupt_whenIdle_doesNotThrow() async throws {
          let (actor, _) = makeActor()
          // idle 상태에서 interrupt — throw 없어야 함
          try await actor.interrupt()
      }

      // MARK: - agentId 노출

      func test_agentId_matchesAgent() async {
          let id = UUID()
          let (actor, _) = makeActor(agentId: id)
          let exposed = await actor.agentId
          XCTAssertEqual(exposed, id)
      }
  }

  // SlowMockAgentRunner: startTurn이 delay 동안 일시 중단됨
  actor SlowMockAgentRunner: AgentRunnerProtocol {
      let delay: Double
      init(delay: Double) { self.delay = delay }

      func startTurn(context: String) async throws {
          try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
      }

      func interrupt() async throws {}
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "AgentActor" type not found, "AgentActorError" type not found

- [ ] **Step 3: AgentActor.swift 구현**

  ```swift
  // Voyage/Engine/AgentActor.swift

  enum AgentActorError: Error, Equatable {
      /// 이미 turn이 실행 중인 에이전트에 새 turn을 요청했을 때
      case turnAlreadyRunning
  }

  /// 에이전트 1개의 생명주기를 관리하는 Swift Actor.
  /// Actor isolation이 동일 에이전트의 중복 turn 실행을 구조적으로 차단한다.
  actor AgentActor {

      // MARK: - 공개 속성

      /// 현재 turn 실행 중 여부
      private(set) var isBusy: Bool = false

      /// 관리 중인 에이전트 ID
      var agentId: UUID { agent.id }

      // MARK: - 비공개 속성

      private let agent: VoyageAgent
      private let runner: any AgentRunnerProtocol

      /// 현재 실행 중인 turn Task (interrupt 시 취소용)
      private var currentTurnTask: Task<Void, Error>?

      // MARK: - 초기화

      init(agent: VoyageAgent, runner: any AgentRunnerProtocol) {
          self.agent = agent
          self.runner = runner
      }

      // MARK: - Turn 관리

      /// 새 Heartbeat turn을 시작한다.
      /// - Parameter context: ContextBuilder가 조립한 Heartbeat 프롬프트
      /// - Throws: `AgentActorError.turnAlreadyRunning` — 이미 turn 실행 중
      func startTurn(context: String) async throws {
          guard !isBusy else {
              throw AgentActorError.turnAlreadyRunning
          }
          isBusy = true
          defer { isBusy = false }
          try await runner.startTurn(context: context)
      }

      /// 진행 중인 turn을 중단한다. idle 상태이면 무시한다.
      func interrupt() async throws {
          guard isBusy else { return }
          try await runner.interrupt()
      }
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 7개 테스트 모두 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/AgentActor.swift VoyageTests/EngineTests/AgentActorTests.swift
  git commit -m "feat: AgentActor 구현 — turn 중복 차단 + interrupt"
  ```

---

## Task 3: ContextBuilder — 디렉터리 + AGENTS.md + settings.json

**Files:**
- Create: `Voyage/Engine/ContextBuilder.swift`
- Create: `VoyageTests/EngineTests/ContextBuilderTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/ContextBuilderTests.swift
  import XCTest
  @testable import Voyage

  final class ContextBuilderTests: XCTestCase {

      var tempDir: URL!
      var builder: ContextBuilder!

      override func setUp() {
          super.setUp()
          // 실제 ~/.Voyage 대신 임시 디렉터리 사용
          tempDir = FileManager.default.temporaryDirectory
              .appendingPathComponent("VoyageTest-\(UUID().uuidString)")
          builder = ContextBuilder(baseDirectory: tempDir)
      }

      override func tearDown() {
          try? FileManager.default.removeItem(at: tempDir)
          super.tearDown()
      }

      // MARK: - 디렉터리 생성

      func test_prepareWorkspace_codex_createsWorkspaceDirectory() throws {
          let agentId = UUID()
          try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: "# 에이전트 지침")

          let workspacePath = tempDir
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace")
          XCTAssertTrue(FileManager.default.fileExists(atPath: workspacePath.path))
      }

      func test_prepareWorkspace_codex_writesAgentsMd() throws {
          let agentId = UUID()
          let content = "# 테스트\n목표: AI 오케스트레이션"
          try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: content)

          let agentsMdPath = tempDir
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace/AGENTS.md")
          let written = try String(contentsOf: agentsMdPath, encoding: .utf8)
          XCTAssertEqual(written, content)
      }

      func test_prepareWorkspace_codex_doesNotCreateSettingsJson() throws {
          let agentId = UUID()
          try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: "내용")

          let settingsPath = tempDir
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
          XCTAssertFalse(FileManager.default.fileExists(atPath: settingsPath.path))
      }

      // MARK: - Gemini: settings.json

      func test_prepareWorkspace_gemini_createsSettingsJson() throws {
          let agentId = UUID()
          try builder.prepareWorkspace(agentId: agentId, llmKind: .gemini, content: "# 지침")

          let settingsPath = tempDir
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
          XCTAssertTrue(FileManager.default.fileExists(atPath: settingsPath.path))
      }

      func test_prepareWorkspace_gemini_settingsJsonContainsContextAndHooks() throws {
          let agentId = UUID()
          try builder.prepareWorkspace(agentId: agentId, llmKind: .gemini, content: "내용")

          let settingsPath = tempDir
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
          let data = try Data(contentsOf: settingsPath)
          let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]

          // context.fileName 확인
          let context = json["context"] as! [String: Any]
          let fileNames = context["fileName"] as! [String]
          XCTAssertEqual(fileNames, ["AGENTS.md"])

          // hooks.BeforeTool 존재 확인
          let hooks = json["hooks"] as! [String: Any]
          let beforeTool = hooks["BeforeTool"] as! [[String: Any]]
          XCTAssertFalse(beforeTool.isEmpty)

          // matcher 확인
          let firstRule = beforeTool[0]
          let matcher = firstRule["matcher"] as! String
          XCTAssertEqual(matcher, "run_shell_command|write_file|replace")
      }

      func test_prepareWorkspace_gemini_hookCommandPath() throws {
          let agentId = UUID()
          try builder.prepareWorkspace(agentId: agentId, llmKind: .gemini, content: "내용")

          let settingsPath = tempDir
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
          let data = try Data(contentsOf: settingsPath)
          let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]

          let hooks = json["hooks"] as! [String: Any]
          let beforeTool = hooks["BeforeTool"] as! [[String: Any]]
          let firstRule = beforeTool[0]
          let hooksList = firstRule["hooks"] as! [[String: Any]]
          let command = hooksList[0]["command"] as! String

          XCTAssertEqual(command, "~/.Voyage/hooks/approval.sh")
      }

      func test_prepareWorkspace_gemini_hookTimeout_is86400000() throws {
          let agentId = UUID()
          try builder.prepareWorkspace(agentId: agentId, llmKind: .gemini, content: "내용")

          let settingsPath = tempDir
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace/.gemini/settings.json")
          let data = try Data(contentsOf: settingsPath)
          let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]

          let hooks = json["hooks"] as! [String: Any]
          let beforeTool = hooks["BeforeTool"] as! [[String: Any]]
          let firstRule = beforeTool[0]
          let hooksList = firstRule["hooks"] as! [[String: Any]]
          let timeout = hooksList[0]["timeout"] as! Int

          XCTAssertEqual(timeout, 86_400_000)
      }

      // MARK: - AGENTS.md 덮어쓰기

      func test_prepareWorkspace_overwritesExistingAgentsMd() throws {
          let agentId = UUID()
          try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: "초기 내용")
          try builder.prepareWorkspace(agentId: agentId, llmKind: .codex, content: "갱신된 내용")

          let agentsMdPath = tempDir
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace/AGENTS.md")
          let written = try String(contentsOf: agentsMdPath, encoding: .utf8)
          XCTAssertEqual(written, "갱신된 내용")
      }

      // MARK: - Heartbeat 프롬프트

      func test_buildHeartbeatPrompt_containsAllSections() {
          let agentId = UUID()
          let runId = "run-\(UUID().uuidString)"
          let prompt = builder.buildHeartbeatPrompt(
              agentId: agentId,
              runId: runId,
              budgetRemaining: 42_000,
              taskList: "- [x] API 설계\n- [ ] DB 마이그레이션",
              recentLogs: "2026-04-06 info: 작업 시작\n2026-04-06 warn: 속도 저하"
          )

          XCTAssertTrue(prompt.contains("AGENT_ID=\(agentId.uuidString)"))
          XCTAssertTrue(prompt.contains("RUN_ID=\(runId)"))
          XCTAssertTrue(prompt.contains("BUDGET_REMAINING=42000"))
          XCTAssertTrue(prompt.contains("현재 Task:"))
          XCTAssertTrue(prompt.contains("- [x] API 설계"))
          XCTAssertTrue(prompt.contains("최근 로그 (최대 20건):"))
          XCTAssertTrue(prompt.contains("2026-04-06 info: 작업 시작"))
      }

      func test_buildHeartbeatPrompt_format_matchesSpec() {
          let agentId = UUID()
          let runId = "test-run"
          let prompt = builder.buildHeartbeatPrompt(
              agentId: agentId,
              runId: runId,
              budgetRemaining: 0,
              taskList: "없음",
              recentLogs: "없음"
          )

          // 스펙 정의 순서 확인: AGENT_ID → RUN_ID → BUDGET_REMAINING → 현재 Task → 최근 로그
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
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "ContextBuilder" type not found

- [ ] **Step 3: ContextBuilder.swift 구현**

  ```swift
  // Voyage/Engine/ContextBuilder.swift
  import Foundation

  /// 에이전트 작업 디렉터리를 구성하고 Heartbeat 프롬프트를 조립한다.
  ///
  /// 책임:
  /// 1. `~/.Voyage/agents/{agentId}/workspace/` 디렉터리 생성
  /// 2. `AGENTS.md` 작성 (AgentInstructionsBundle.content로 덮어씀)
  /// 3. Gemini 전용: `.gemini/settings.json` 생성 (context + BeforeTool hooks)
  /// 4. 매 turn마다 가변 Heartbeat 프롬프트 조립
  struct ContextBuilder {

      /// 기본 디렉터리. 프로덕션: `~/.Voyage`, 테스트: 임시 디렉터리
      let baseDirectory: URL

      init(baseDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
               .appendingPathComponent(".Voyage")) {
          self.baseDirectory = baseDirectory
      }

      // MARK: - 워크스페이스 준비

      /// 에이전트 워크스페이스를 초기화하거나 갱신한다.
      /// - Parameters:
      ///   - agentId: 에이전트 UUID
      ///   - llmKind: LLM 종류 (Gemini이면 settings.json 추가 생성)
      ///   - content: AGENTS.md에 기록할 AgentInstructionsBundle.content
      /// - Throws: 파일 시스템 오류
      func prepareWorkspace(agentId: UUID, llmKind: LLMKind, content: String) throws {
          let workspaceURL = workspaceDirectory(for: agentId)

          // 1. workspace 디렉터리 생성
          try FileManager.default.createDirectory(
              at: workspaceURL,
              withIntermediateDirectories: true
          )

          // 2. AGENTS.md 덮어쓰기
          let agentsMdURL = workspaceURL.appendingPathComponent("AGENTS.md")
          try content.write(to: agentsMdURL, atomically: true, encoding: .utf8)

          // 3. Gemini 전용: .gemini/settings.json 생성
          if llmKind == .gemini {
              try writeGeminiSettings(workspaceURL: workspaceURL)
          }
      }

      // MARK: - Heartbeat 프롬프트

      /// 매 turn/start 직전에 호출해 가변 컨텍스트 프롬프트를 조립한다.
      ///
      /// 스펙 기준 형식:
      /// ```
      /// AGENT_ID={agentId}
      /// RUN_ID={runId}
      /// BUDGET_REMAINING={remainingTokens}
      ///
      /// 현재 Task:
      /// {taskList}
      ///
      /// 최근 로그 (최대 20건):
      /// {recentLogs}
      /// ```
      func buildHeartbeatPrompt(
          agentId: UUID,
          runId: String,
          budgetRemaining: Int,
          taskList: String,
          recentLogs: String
      ) -> String {
          return """
          AGENT_ID=\(agentId.uuidString)
          RUN_ID=\(runId)
          BUDGET_REMAINING=\(budgetRemaining)

          현재 Task:
          \(taskList)

          최근 로그 (최대 20건):
          \(recentLogs)
          """
      }

      // MARK: - Private

      func workspaceDirectory(for agentId: UUID) -> URL {
          baseDirectory
              .appendingPathComponent("agents/\(agentId.uuidString)/workspace")
      }

      private func writeGeminiSettings(workspaceURL: URL) throws {
          let geminiDir = workspaceURL.appendingPathComponent(".gemini")
          try FileManager.default.createDirectory(
              at: geminiDir,
              withIntermediateDirectories: true
          )

          let settings: [String: Any] = [
              "context": [
                  "fileName": ["AGENTS.md"]
              ],
              "hooks": [
                  "BeforeTool": [
                      [
                          "matcher": "run_shell_command|write_file|replace",
                          "hooks": [
                              [
                                  "type": "command",
                                  "name": "Voyage-approval",
                                  "command": "~/.Voyage/hooks/approval.sh",
                                  "timeout": 86_400_000
                              ]
                          ]
                      ]
                  ]
              ]
          ]

          let data = try JSONSerialization.data(
              withJSONObject: settings,
              options: [.prettyPrinted, .sortedKeys]
          )
          let settingsURL = geminiDir.appendingPathComponent("settings.json")
          try data.write(to: settingsURL, options: .atomic)
      }
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 10개 테스트 모두 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/ContextBuilder.swift VoyageTests/EngineTests/ContextBuilderTests.swift
  git commit -m "feat: ContextBuilder 구현 — AGENTS.md, Gemini settings.json, Heartbeat 프롬프트"
  ```

---

## Task 4: HeartbeatScheduler 구현 (동시 실행 상한 5)

**Files:**
- Create: `Voyage/Engine/HeartbeatScheduler.swift`
- Create: `VoyageTests/EngineTests/HeartbeatSchedulerTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/HeartbeatSchedulerTests.swift
  import XCTest
  @testable import Voyage

  final class HeartbeatSchedulerTests: XCTestCase {

      // MARK: - Helpers

      func makeScheduler() -> HeartbeatScheduler {
          HeartbeatScheduler()
      }

      func makeAgentActor(heartbeatInterval: Int = 1) -> AgentActor {
          let runner = MockAgentRunner()
          let agent = VoyageAgent(
              id: UUID(),
              projectId: UUID(),
              name: "에이전트",
              llmKind: .codex,
              heartbeatInterval: heartbeatInterval,
              status: .active,
              pauseReason: nil,
              reportsTo: nil,
              authKind: nil,
              lastHeartbeatAt: nil
          )
          return AgentActor(agent: agent, runner: runner)
      }

      // MARK: - 에이전트 등록 / 해제

      func test_register_increasesAgentCount() async {
          let scheduler = makeScheduler()
          let actor = makeAgentActor()
          await scheduler.register(actor)
          let count = await scheduler.agentCount
          XCTAssertEqual(count, 1)
      }

      func test_unregister_decreasesAgentCount() async {
          let scheduler = makeScheduler()
          let actor = makeAgentActor()
          await scheduler.register(actor)
          let id = await actor.agentId
          await scheduler.unregister(agentId: id)
          let count = await scheduler.agentCount
          XCTAssertEqual(count, 0)
      }

      // MARK: - 동시 실행 상한 5

      func test_activeAgents_whenFiveRunning_refusesNewTurn() async throws {
          let scheduler = makeScheduler()

          // 5개의 SlowMockAgentRunner 기반 AgentActor 등록 및 isBusy 강제
          var actors: [AgentActor] = []
          for _ in 0..<5 {
              let slowRunner = SlowMockAgentRunner(delay: 10.0) // 충분히 긴 지연
              let agent = VoyageAgent(
                  id: UUID(), projectId: UUID(), name: "바쁜 에이전트",
                  llmKind: .codex, heartbeatInterval: 1,
                  status: .active, pauseReason: nil,
                  reportsTo: nil, authKind: nil, lastHeartbeatAt: nil
              )
              let a = AgentActor(agent: agent, runner: slowRunner)
              actors.append(a)
              await scheduler.register(a)
          }

          // 5개 모두 turn 시작 (비동기, 완료 대기 안 함)
          for a in actors {
              Task { try? await a.startTurn(context: "바쁨") }
          }
          try await Task.sleep(nanoseconds: 50_000_000) // 50ms — 모두 busy 상태가 될 시간

          // 6번째 에이전트 등록 후 turn 시도
          let newActor = makeAgentActor()
          await scheduler.register(newActor)

          let allowed = await scheduler.canStartTurn()
          XCTAssertFalse(allowed, "activeAgents >= 5이면 canStartTurn은 false를 반환해야 함")

          // 정리
          for a in actors { Task { try? await a.interrupt() } }
      }

      func test_activeAgents_whenFourRunning_allowsNewTurn() async throws {
          let scheduler = makeScheduler()

          for _ in 0..<4 {
              let slowRunner = SlowMockAgentRunner(delay: 10.0)
              let agent = VoyageAgent(
                  id: UUID(), projectId: UUID(), name: "바쁜 에이전트",
                  llmKind: .codex, heartbeatInterval: 1,
                  status: .active, pauseReason: nil,
                  reportsTo: nil, authKind: nil, lastHeartbeatAt: nil
              )
              let a = AgentActor(agent: agent, runner: slowRunner)
              await scheduler.register(a)
              Task { try? await a.startTurn(context: "바쁨") }
          }
          try await Task.sleep(nanoseconds: 50_000_000) // 50ms

          let allowed = await scheduler.canStartTurn()
          XCTAssertTrue(allowed, "activeAgents < 5이면 canStartTurn은 true를 반환해야 함")
      }

      // MARK: - pauseAll / resumeAll

      func test_pauseAll_interruptsAllBusyActors() async throws {
          let scheduler = makeScheduler()
          let slowRunner1 = SlowMockAgentRunner(delay: 10.0)
          let slowRunner2 = SlowMockAgentRunner(delay: 10.0)

          for runner in [slowRunner1, slowRunner2] {
              let agent = VoyageAgent(
                  id: UUID(), projectId: UUID(), name: "에이전트",
                  llmKind: .codex, heartbeatInterval: 1,
                  status: .active, pauseReason: nil,
                  reportsTo: nil, authKind: nil, lastHeartbeatAt: nil
              )
              let a = AgentActor(agent: agent, runner: runner)
              await scheduler.register(a)
              Task { try? await a.startTurn(context: "작업") }
          }
          try await Task.sleep(nanoseconds: 50_000_000) // 50ms

          await scheduler.pauseAll()

          let count1 = await slowRunner1.interruptCallCount
          let count2 = await slowRunner2.interruptCallCount
          XCTAssertEqual(count1, 1)
          XCTAssertEqual(count2, 1)
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "HeartbeatScheduler" type not found

- [ ] **Step 3: HeartbeatScheduler.swift 구현**

  ```swift
  // Voyage/Engine/HeartbeatScheduler.swift
  import Foundation

  /// AgentActor × N 을 관리하고, 각 에이전트의 heartbeatInterval마다 turn을 스케줄한다.
  ///
  /// 설계 원칙:
  /// - Actor isolation으로 내부 상태 보호
  /// - 동시 실행 상한 5: `activeAgents.count >= 5`이면 새 turn 시작 거절
  /// - per-agent `Task.sleep` 루프: 각 에이전트가 자신의 heartbeatInterval을 독립적으로 준수
  actor HeartbeatScheduler {

      // MARK: - 상수

      static let maxConcurrentAgents = 5

      // MARK: - 상태

      /// 등록된 AgentActor 목록 (agentId → AgentActor)
      private var agents: [UUID: AgentActor] = [:]

      /// per-agent 스케줄 루프 Task (agentId → Task)
      private var scheduleTasks: [UUID: Task<Void, Never>] = [:]

      /// 등록된 에이전트 수 (테스트용)
      var agentCount: Int { agents.count }

      // MARK: - 등록 / 해제

      /// 에이전트를 등록하고 Heartbeat 루프를 시작한다.
      func register(_ actor: AgentActor) {
          let id = actor.agentId  // actor property이므로 동기 접근 불가 — Task 사용
          Task {
              let agentId = await actor.agentId
              agents[agentId] = actor
              startScheduleLoop(for: agentId, actor: actor)
          }
          // 동기 등록을 위해 agentId를 직접 얻는 대안:
          // (실제 구현에서는 agentId를 파라미터로 받거나 별도 방법으로 처리)
          // 여기서는 Task 내에서 처리하는 방식으로 통일
          _ = id // suppress warning
      }

      /// 에이전트를 해제하고 Heartbeat 루프를 중단한다.
      func unregister(agentId: UUID) {
          scheduleTasks[agentId]?.cancel()
          scheduleTasks[agentId] = nil
          agents[agentId] = nil
      }

      // MARK: - 동시 실행 판단

      /// 새 turn을 시작할 수 있는지 판단한다.
      /// `activeAgents.count < 5`이면 `true` 반환.
      func canStartTurn() async -> Bool {
          var activeCount = 0
          for actor in agents.values {
              if await actor.isBusy { activeCount += 1 }
          }
          return activeCount < HeartbeatScheduler.maxConcurrentAgents
      }

      // MARK: - 일괄 중단 / 재개

      /// 실행 중인 모든 AgentActor에 interrupt를 전송한다.
      /// SleepWatcher가 Mac 슬립/앱 종료 시 호출한다.
      func pauseAll() async {
          for actor in agents.values {
              let busy = await actor.isBusy
              if busy {
                  try? await actor.interrupt()
              }
          }
      }

      // MARK: - Private

      private func startScheduleLoop(for agentId: UUID, actor: AgentActor) {
          let task = Task {
              while !Task.isCancelled {
                  // heartbeatInterval 대기
                  let intervalSeconds = await self.heartbeatInterval(for: agentId)
                  let nanoseconds = UInt64(intervalSeconds) * 1_000_000_000
                  do {
                      try await Task.sleep(nanoseconds: nanoseconds)
                  } catch {
                      // Task 취소 시 루프 종료
                      break
                  }

                  guard !Task.isCancelled else { break }

                  // 동시 실행 상한 확인
                  let allowed = await self.canStartTurn()
                  guard allowed else { continue }

                  // turn 시작 (실패해도 다음 주기에 재시도)
                  let busy = await actor.isBusy
                  if !busy {
                      // Plan 3/4에서 ContextBuilder + CloudKitStore 연동 후 context 주입
                      // 현재는 빈 context로 호출 (실제 통합은 상위 레이어에서 처리)
                      try? await actor.startTurn(context: "")
                  }
              }
          }
          scheduleTasks[agentId] = task
      }

      private func heartbeatInterval(for agentId: UUID) async -> Int {
          // HeartbeatScheduler는 VoyageAgent를 직접 보유하지 않으므로
          // AgentActor를 통해 간접 조회한다.
          // Plan 3 이후에 CloudKitStore에서 최신 값을 로드하도록 확장 가능.
          // 기본값: 3600초 (1시간)
          return 3600
      }
  }
  ```

  > **설계 노트:** `HeartbeatScheduler.register(_:)`에서 `AgentActor`의 `agentId`는 `async` 컨텍스트가 필요하다. 실제 통합 시 `register(agentId:actor:)` 시그니처로 변경해 동기 등록을 지원하거나, 호출자가 `await actor.agentId`를 미리 획득 후 전달하는 방식으로 개선한다.

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 5개 테스트 모두 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/HeartbeatScheduler.swift VoyageTests/EngineTests/HeartbeatSchedulerTests.swift
  git commit -m "feat: HeartbeatScheduler 구현 — AgentActor × N 관리, 동시 실행 상한 5"
  ```

---

## Task 5: HeartbeatScheduler + ContextBuilder 통합 — Heartbeat 프롬프트 연동

**Files:**
- Update: `Voyage/Engine/HeartbeatScheduler.swift`
- Update: `VoyageTests/EngineTests/HeartbeatSchedulerTests.swift`

이 태스크는 `HeartbeatScheduler`가 `ContextBuilder`를 사용해 실제 Heartbeat 프롬프트를 조립하고 `AgentActor.startTurn(context:)`에 전달하는 통합 흐름을 구현한다.  
CloudKitStore 의존성(Task 목록, ActivityLog)은 Plan 3 이후에 주입되며, 여기서는 주입 가능한 클로저 방식으로 확장점을 열어 둔다.

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/HeartbeatSchedulerTests.swift (추가)

  final class HeartbeatSchedulerIntegrationTests: XCTestCase {

      func test_schedulerPassesContext_toAgentActor() async throws {
          // ContextBuilder를 임시 디렉터리로 초기화
          let tempDir = FileManager.default.temporaryDirectory
              .appendingPathComponent("VoyageSchedulerTest-\(UUID().uuidString)")
          defer { try? FileManager.default.removeItem(at: tempDir) }

          let contextBuilder = ContextBuilder(baseDirectory: tempDir)

          // MockAgentRunner로 context 캡처
          let runner = MockAgentRunner()
          let agentId = UUID()
          let agent = VoyageAgent(
              id: agentId, projectId: UUID(), name: "통합 에이전트",
              llmKind: .codex, heartbeatInterval: 3600,
              status: .active, pauseReason: nil,
              reportsTo: nil, authKind: nil, lastHeartbeatAt: nil
          )
          let agentActor = AgentActor(agent: agent, runner: runner)

          // ContextProvider 클로저: 고정 값 반환
          let scheduler = HeartbeatScheduler(contextBuilder: contextBuilder) { id in
              HeartbeatContext(
                  runId: "test-run-\(id.uuidString)",
                  budgetRemaining: 100_000,
                  taskList: "- [ ] 통합 테스트",
                  recentLogs: "info: 시작"
              )
          }

          // turn 1회 수동 트리거 (스케줄 루프 없이)
          try await scheduler.fireTurn(for: agentActor)

          let lastContext = await runner.lastContext
          XCTAssertNotNil(lastContext)
          XCTAssertTrue(lastContext!.contains("AGENT_ID=\(agentId.uuidString)"))
          XCTAssertTrue(lastContext!.contains("RUN_ID=test-run-\(agentId.uuidString)"))
          XCTAssertTrue(lastContext!.contains("BUDGET_REMAINING=100000"))
          XCTAssertTrue(lastContext!.contains("- [ ] 통합 테스트"))
      }
  }

  /// HeartbeatScheduler가 ContextBuilder에 전달할 가변 컨텍스트 구조체
  struct HeartbeatContext {
      let runId: String
      let budgetRemaining: Int
      let taskList: String
      let recentLogs: String
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — `HeartbeatScheduler(contextBuilder:_:)` initializer not found, `fireTurn(for:)` not found

- [ ] **Step 3: HeartbeatScheduler 확장**

  ```swift
  // Voyage/Engine/HeartbeatScheduler.swift (확장 추가)

  // HeartbeatSchedulerTests에서 사용하는 HeartbeatContext는
  // Engine 레이어에 함께 정의한다.

  /// HeartbeatScheduler가 ContextBuilder에 전달할 가변 컨텍스트
  struct HeartbeatContext {
      let runId: String
      let budgetRemaining: Int
      let taskList: String
      let recentLogs: String
  }

  // HeartbeatScheduler에 아래 프로퍼티 및 메서드 추가:

  extension HeartbeatScheduler {

      // contextBuilder와 contextProvider를 보유하는 생성자 (Plan 3 이후 본격 사용)
      // 기존 기본 생성자와 공존한다.
      //
      // 실제 파일에서는 아래를 actor 본문에 통합한다:
      //
      // private let contextBuilder: ContextBuilder
      // private let contextProvider: (UUID) async -> HeartbeatContext
      //
      // init(
      //     contextBuilder: ContextBuilder = ContextBuilder(),
      //     contextProvider: @escaping (UUID) async -> HeartbeatContext = { _ in
      //         HeartbeatContext(runId: UUID().uuidString, budgetRemaining: 0, taskList: "", recentLogs: "")
      //     }
      // ) {
      //     self.contextBuilder = contextBuilder
      //     self.contextProvider = contextProvider
      // }

      /// 스케줄 루프 없이 단일 turn을 수동으로 트리거한다 (테스트 + 강제 실행용).
      func fireTurn(for actor: AgentActor) async throws {
          let agentId = await actor.agentId
          let ctx = await contextProvider(agentId)
          let prompt = contextBuilder.buildHeartbeatPrompt(
              agentId: agentId,
              runId: ctx.runId,
              budgetRemaining: ctx.budgetRemaining,
              taskList: ctx.taskList,
              recentLogs: ctx.recentLogs
          )
          try await actor.startTurn(context: prompt)
      }
  }
  ```

  > **HeartbeatScheduler 전체 재작성 (Task 3 구현에 통합):** `contextBuilder`와 `contextProvider`를 actor 본문에 선언하고 두 가지 생성자를 제공하도록 `HeartbeatScheduler.swift` 전체를 아래와 같이 재작성한다.

  ```swift
  // Voyage/Engine/HeartbeatScheduler.swift (최종 전체 파일)
  import Foundation

  struct HeartbeatContext {
      let runId: String
      let budgetRemaining: Int
      let taskList: String
      let recentLogs: String
  }

  actor HeartbeatScheduler {

      static let maxConcurrentAgents = 5

      private var agents: [UUID: AgentActor] = [:]
      private var scheduleTasks: [UUID: Task<Void, Never>] = [:]

      private let contextBuilder: ContextBuilder
      private let contextProvider: @Sendable (UUID) async -> HeartbeatContext

      var agentCount: Int { agents.count }

      init(
          contextBuilder: ContextBuilder = ContextBuilder(),
          contextProvider: @escaping @Sendable (UUID) async -> HeartbeatContext = { id in
              HeartbeatContext(
                  runId: UUID().uuidString,
                  budgetRemaining: 0,
                  taskList: "",
                  recentLogs: ""
              )
          }
      ) {
          self.contextBuilder = contextBuilder
          self.contextProvider = contextProvider
      }

      func register(_ agentId: UUID, actor: AgentActor) {
          agents[agentId] = actor
          startScheduleLoop(for: agentId, actor: actor)
      }

      func unregister(agentId: UUID) {
          scheduleTasks[agentId]?.cancel()
          scheduleTasks[agentId] = nil
          agents[agentId] = nil
      }

      func canStartTurn() async -> Bool {
          var activeCount = 0
          for actor in agents.values {
              if await actor.isBusy { activeCount += 1 }
          }
          return activeCount < HeartbeatScheduler.maxConcurrentAgents
      }

      func pauseAll() async {
          for actor in agents.values {
              if await actor.isBusy {
                  try? await actor.interrupt()
              }
          }
      }

      /// 스케줄 루프 없이 단일 turn을 수동으로 트리거한다 (테스트 + 강제 실행용).
      func fireTurn(for actor: AgentActor) async throws {
          let agentId = await actor.agentId
          let ctx = await contextProvider(agentId)
          let prompt = contextBuilder.buildHeartbeatPrompt(
              agentId: agentId,
              runId: ctx.runId,
              budgetRemaining: ctx.budgetRemaining,
              taskList: ctx.taskList,
              recentLogs: ctx.recentLogs
          )
          try await actor.startTurn(context: prompt)
      }

      private func startScheduleLoop(for agentId: UUID, actor: AgentActor) {
          let task = Task { [contextBuilder, contextProvider] in
              while !Task.isCancelled {
                  do {
                      try await Task.sleep(nanoseconds: 3_600_000_000_000) // 1시간 기본값
                  } catch {
                      break
                  }
                  guard !Task.isCancelled else { break }

                  let allowed = await self.canStartTurn()
                  guard allowed else { continue }

                  let busy = await actor.isBusy
                  guard !busy else { continue }

                  let ctx = await contextProvider(agentId)
                  let prompt = contextBuilder.buildHeartbeatPrompt(
                      agentId: agentId,
                      runId: ctx.runId,
                      budgetRemaining: ctx.budgetRemaining,
                      taskList: ctx.taskList,
                      recentLogs: ctx.recentLogs
                  )
                  try? await actor.startTurn(context: prompt)
              }
          }
          scheduleTasks[agentId] = task
      }
  }
  ```

  > **주의:** Task 4에서 작성한 `HeartbeatSchedulerTests`의 `register(_:)` 호출을 `register(_:actor:)` 시그니처로 업데이트해야 한다. 기존 테스트에서 `agentId`를 `await actor.agentId`로 획득 후 전달하도록 수정한다.

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 통합 테스트 1개 PASS, 기존 HeartbeatScheduler 테스트 전체 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/HeartbeatScheduler.swift VoyageTests/EngineTests/HeartbeatSchedulerTests.swift
  git commit -m "feat: HeartbeatScheduler + ContextBuilder 통합 — Heartbeat 프롬프트 연동"
  ```

---

## 의존성 요약

| Plan 2 컴포넌트 | Plan 1 의존 타입 | Plan 3/4 의존 (프로토콜로만) |
|----------------|-----------------|------------------------------|
| `AgentActor` | `VoyageAgent`, `LLMKind`, `AgentStatus` | `AgentRunnerProtocol` (Plan 3: AppServerClient, Plan 4: ProcessClient) |
| `ContextBuilder` | `LLMKind` | — |
| `HeartbeatScheduler` | `VoyageAgent` (heartbeatInterval) | `CloudKitStore` (Task 목록, ActivityLog — Plan 3 이후 `contextProvider` 클로저로 주입) |

Plan 2 완료 후 Plan 3(AppServerClient)이 `AgentRunnerProtocol`을 준수하면 `AgentActor`에 바로 주입 가능하다.

---

## 검증 체크리스트

Plan 2 완료 기준:

- [ ] `AgentRunnerProtocol` — `MockAgentRunner`로 준수 검증 완료
- [ ] `AgentActor` — 중복 turn `AgentActorError.turnAlreadyRunning` throw 확인
- [ ] `ContextBuilder` — AGENTS.md 덮어쓰기, Gemini settings.json (matcher, timeout 86400000) 생성 확인
- [ ] `ContextBuilder` — Heartbeat 프롬프트 형식이 스펙과 정확히 일치 (순서: AGENT_ID → RUN_ID → BUDGET_REMAINING → 현재 Task → 최근 로그)
- [ ] `HeartbeatScheduler` — activeAgents 5개 시 `canStartTurn() == false` 확인
- [ ] `HeartbeatScheduler` — `pauseAll()` 호출 시 모든 바쁜 AgentActor에 interrupt 전달 확인
- [ ] `HeartbeatScheduler.fireTurn(for:)` — ContextBuilder가 조립한 prompt가 AgentRunner에 전달 확인
- [ ] 전체 XCTest 스위트 PASS
