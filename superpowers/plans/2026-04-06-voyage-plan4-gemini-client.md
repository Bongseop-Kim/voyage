# Voyage Mac App — Plan 4: ProcessClient (Gemini) + HookServer + RedactionFilter

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Gemini CLI를 단기 프로세스로 spawn하는 `ProcessClient`, BeforeTool Hook 요청을 수신하는 `HookServer`, `approval.sh` 자동 설치, 그리고 CloudKit 저장 전 민감 정보를 마스킹하는 `RedactionFilter`를 구현한다.

**Architecture:** `ProcessClient`는 Heartbeat마다 `gemini` 프로세스를 spawn해 JSONL 이벤트를 파싱하고, 모든 로그는 `RedactionFilter`를 통과한 뒤 `CloudKitStore.appendLog()`로 저장된다. `HookServer`는 `NWListener`(Network.framework) 기반 경량 HTTP 서버로 Mac 앱 시작 시 랜덤 포트에 바인딩되며, `approval.sh`가 유일한 호출자다. `approval.sh`는 Mac 앱 시작 시 `~/.Voyage/hooks/`에 자동 설치/갱신된다.

**Tech Stack:** Swift 5.10, Foundation (Process, Pipe), Network.framework (NWListener), XCTest

---

## 파일 구조

```
~/git/voyage/
├── Voyage/
│   ├── Engine/
│   │   ├── ProcessClient.swift
│   │   ├── HookServer.swift
│   │   ├── HookInstaller.swift
│   │   └── RedactionFilter.swift
│   └── Models/
│       └── GeminiEvent.swift
└── VoyageTests/
    └── EngineTests/
        ├── ProcessClientTests.swift
        ├── HookServerTests.swift
        ├── HookInstallerTests.swift
        └── RedactionFilterTests.swift
```

---

## 의존성

- **Plan 1 완료 필수**: `CloudKitStore`, `ActivityLog`, `TokenUsage`, `ApprovalRequest` 모델 및 `CloudKitStoreProtocol` 구현 완료 상태를 전제한다.
- `CloudKitStoreProtocol` 메서드 중 이 Plan에서 사용하는 것:
  - `appendLog(agentId:runId:stream:level:payload:summary:)`
  - `insertTokenUsage(agentId:runId:provider:inputTokens:outputTokens:cachedInputTokens:partial:)`
  - `insertApprovalRequest(agentId:runId:kind:payload:triggerKind:toolName:)` → `ApprovalRequest` 반환
  - `waitForApprovalDecision(id:timeout:)` → `ApprovalStatus` 반환 (CKSubscription 대기)

---

## Task 1: GeminiEvent 모델 정의

**Files:**
- Create: `Voyage/Models/GeminiEvent.swift`
- Test: `VoyageTests/EngineTests/ProcessClientTests.swift` (Task 3에서 통합 사용)

- [ ] **Step 1: GeminiEvent.swift 작성**

  ```swift
  // Voyage/Models/GeminiEvent.swift
  import Foundation

  /// Gemini CLI --output-format stream-json JSONL 이벤트
  struct GeminiEvent: Decodable {
      let type: String   // "init", "message", "tool_use", "tool_result", "result", "error"
      let content: AnyCodableValue?
      let stats: GeminiStats?   // "result" 이벤트에만 존재
      let message: String?      // "error" 이벤트 메시지
  }

  struct GeminiStats: Decodable {
      let total_tokens: Int
      let input_tokens: Int?    // optional — 구버전 CLI에서 없을 수 있음
      let output_tokens: Int
      let duration_ms: Int?
      let tool_calls: Int?
  }

  /// JSON Any 타입을 Decodable로 감싸는 타입 (content 필드 파싱용)
  enum AnyCodableValue: Decodable {
      case string(String)
      case int(Int)
      case double(Double)
      case bool(Bool)
      case array([AnyCodableValue])
      case dictionary([String: AnyCodableValue])
      case null

      init(from decoder: Decoder) throws {
          let container = try decoder.singleValueContainer()
          if container.decodeNil() {
              self = .null
          } else if let value = try? container.decode(Bool.self) {
              self = .bool(value)
          } else if let value = try? container.decode(Int.self) {
              self = .int(value)
          } else if let value = try? container.decode(Double.self) {
              self = .double(value)
          } else if let value = try? container.decode(String.self) {
              self = .string(value)
          } else if let value = try? container.decode([AnyCodableValue].self) {
              self = .array(value)
          } else if let value = try? container.decode([String: AnyCodableValue].self) {
              self = .dictionary(value)
          } else {
              self = .null
          }
      }

      /// content를 JSON 문자열로 직렬화 (CloudKit 저장용)
      var jsonString: String {
          switch self {
          case .string(let s): return s
          case .int(let i): return String(i)
          case .double(let d): return String(d)
          case .bool(let b): return String(b)
          case .null: return "null"
          case .array, .dictionary:
              if let data = try? JSONEncoder().encode(self),
                 let str = String(data: data, encoding: .utf8) {
                  return str
              }
              return ""
          }
      }
  }

  extension AnyCodableValue: Encodable {
      func encode(to encoder: Encoder) throws {
          var container = encoder.singleValueContainer()
          switch self {
          case .string(let s):     try container.encode(s)
          case .int(let i):        try container.encode(i)
          case .double(let d):     try container.encode(d)
          case .bool(let b):       try container.encode(b)
          case .null:              try container.encodeNil()
          case .array(let arr):    try container.encode(arr)
          case .dictionary(let d): try container.encode(d)
          }
      }
  }
  ```

- [ ] **Step 2: 빌드 확인**

  Xcode → Product → Build (⌘B)
  Expected: Build Succeeded

- [ ] **Step 3: 커밋**

  ```bash
  git add Voyage/Models/GeminiEvent.swift
  git commit -m "feat: GeminiEvent JSONL 이벤트 모델 정의"
  ```

---

## Task 2: RedactionFilter 구현

**Files:**
- Create: `Voyage/Engine/RedactionFilter.swift`
- Create: `VoyageTests/EngineTests/RedactionFilterTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/RedactionFilterTests.swift
  import XCTest
  @testable import Voyage

  final class RedactionFilterTests: XCTestCase {

      // MARK: - API 키 패턴

      func test_redact_openAIKey_masked() {
          let input = "Authorization: Bearer sk-proj-abcdefghijklmnopqrstuvwxyz1234567890ABCD"
          let result = RedactionFilter.redact(input)
          XCTAssertFalse(result.contains("sk-proj-abcdefghijklmnopqrstuvwxyz1234567890ABCD"))
          XCTAssertTrue(result.contains("[REDACTED]"))
      }

      func test_redact_googleAPIKey_masked() {
          let input = "key=AIzaSyBxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
          let result = RedactionFilter.redact(input)
          XCTAssertFalse(result.contains("AIzaSyBxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"))
          XCTAssertTrue(result.contains("[REDACTED]"))
      }

      func test_redact_githubToken_masked() {
          let input = "token ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ123456"
          let result = RedactionFilter.redact(input)
          XCTAssertFalse(result.contains("ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ123456"))
          XCTAssertTrue(result.contains("[REDACTED]"))
      }

      // MARK: - Bearer 토큰

      func test_redact_bearerToken_masked() {
          let input = "Authorization: Bearer eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.payload.signature"
          let result = RedactionFilter.redact(input)
          XCTAssertFalse(result.contains("eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9"))
          XCTAssertTrue(result.contains("[REDACTED]"))
      }

      // MARK: - 홈 경로 치환

      func test_redact_homePath_replaced() {
          let username = NSUserName()
          let input = "파일 경로: /Users/\(username)/Documents/secret.txt"
          let result = RedactionFilter.redact(input)
          XCTAssertFalse(result.contains("/Users/\(username)"))
          XCTAssertTrue(result.contains("~/Documents/secret.txt"))
      }

      func test_redact_multipleHomePaths_allReplaced() {
          let username = NSUserName()
          let input = "/Users/\(username)/a.txt 그리고 /Users/\(username)/b.txt"
          let result = RedactionFilter.redact(input)
          XCTAssertEqual(result, "~/a.txt 그리고 ~/b.txt")
      }

      // MARK: - 이메일

      func test_redact_email_masked() {
          let input = "contact user@example.com for support"
          let result = RedactionFilter.redact(input)
          XCTAssertFalse(result.contains("user@example.com"))
          XCTAssertTrue(result.contains("[REDACTED]"))
      }

      // MARK: - 안전한 텍스트 통과

      func test_redact_safeText_unchanged() {
          let input = "에이전트가 파일을 작성했습니다: README.md"
          let result = RedactionFilter.redact(input)
          XCTAssertEqual(result, input)
      }

      func test_redact_emptyString_unchanged() {
          XCTAssertEqual(RedactionFilter.redact(""), "")
      }

      // MARK: - 복합 패턴

      func test_redact_multiplePatterns_allMasked() {
          let username = NSUserName()
          let input = "sk-testkey123 at /Users/\(username)/work user@test.com"
          let result = RedactionFilter.redact(input)
          XCTAssertFalse(result.contains("sk-testkey123"))
          XCTAssertFalse(result.contains("/Users/\(username)"))
          XCTAssertFalse(result.contains("user@test.com"))
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "RedactionFilter" type not found

- [ ] **Step 3: RedactionFilter.swift 구현**

  ```swift
  // Voyage/Engine/RedactionFilter.swift
  import Foundation

  struct RedactionFilter {

      // MARK: - 공개 인터페이스

      /// 텍스트에서 민감 정보를 마스킹한다. CloudKit 저장 전 반드시 통과해야 한다.
      static func redact(_ text: String) -> String {
          var result = text

          // 1. 홈 경로 치환 (/Users/{username} → ~)
          result = replaceHomePath(result)

          // 2. API 키 패턴 마스킹
          result = applyPatterns(result)

          return result
      }

      // MARK: - Private

      private static func replaceHomePath(_ text: String) -> String {
          let username = NSUserName()
          return text.replacingOccurrences(of: "/Users/\(username)", with: "~")
      }

      private static func applyPatterns(_ text: String) -> String {
          var result = text
          for pattern in redactionPatterns {
              guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
              let range = NSRange(result.startIndex..., in: result)
              result = regex.stringByReplacingMatches(
                  in: result,
                  options: [],
                  range: range,
                  withTemplate: "[REDACTED]"
              )
          }
          return result
      }

      /// 마스킹 대상 정규식 패턴 목록
      private static let redactionPatterns: [String] = [
          // OpenAI API 키: sk- 로 시작하는 20자 이상 토큰
          #"sk-[A-Za-z0-9\-_]{20,}"#,
          // Google API 키: AIza 로 시작하는 35자 토큰
          #"AIza[A-Za-z0-9\-_]{35}"#,
          // GitHub 토큰: ghp_, gho_, ghs_, ghr_ 접두사
          #"gh[pors]_[A-Za-z0-9]{36}"#,
          // Bearer 토큰 (Authorization 헤더 값)
          #"(?i)bearer\s+[A-Za-z0-9\-_\.~+/]+=*"#,
          // JWT 토큰 (eyJ 로 시작하는 세 파트)
          #"eyJ[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+"#,
          // 이메일 주소
          #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
          // AWS 액세스 키
          #"(?:AKIA|ASIA|AROA|AIDA)[A-Z0-9]{16}"#,
      ]
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 모든 테스트 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/RedactionFilter.swift VoyageTests/EngineTests/RedactionFilterTests.swift
  git commit -m "feat: RedactionFilter — API 키·Bearer 토큰·이메일·홈 경로 마스킹"
  ```

---

## Task 3: ProcessClient 구현

**Files:**
- Create: `Voyage/Engine/ProcessClient.swift`
- Create: `VoyageTests/EngineTests/ProcessClientTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/ProcessClientTests.swift
  import XCTest
  @testable import Voyage

  // MARK: - MockCloudKitStore (Plan 1 CloudKitStoreProtocol 준수)

  final class MockCloudKitStore: CloudKitStoreProtocol {
      var appendedLogs: [(level: LogLevel, payload: String)] = []
      var insertedTokenUsages: [TokenUsage] = []
      var insertedApprovalRequests: [ApprovalRequest] = []

      func appendLog(agentId: UUID, runId: String, stream: LogStream,
                     level: LogLevel, payload: String, summary: String?) async throws {
          appendedLogs.append((level: level, payload: payload))
      }

      func insertTokenUsage(agentId: UUID, runId: String, provider: TokenProvider,
                            inputTokens: Int, outputTokens: Int,
                            cachedInputTokens: Int, partial: Bool) async throws -> TokenUsage {
          let usage = TokenUsage(id: UUID(), agentId: agentId, runId: runId,
                                 provider: provider, inputTokens: inputTokens,
                                 outputTokens: outputTokens, cachedInputTokens: cachedInputTokens,
                                 partial: partial, recordedAt: Date())
          insertedTokenUsages.append(usage)
          return usage
      }

      func insertApprovalRequest(agentId: UUID, runId: String, kind: ApprovalKind,
                                 payload: String, triggerKind: ApprovalTriggerKind,
                                 toolName: String?) async throws -> ApprovalRequest {
          let req = ApprovalRequest(id: UUID(), agentId: agentId, kind: kind,
                                    payload: payload, status: .pending,
                                    triggerKind: triggerKind, toolName: toolName,
                                    createdAt: Date())
          insertedApprovalRequests.append(req)
          return req
      }

      func waitForApprovalDecision(id: UUID, timeout: TimeInterval) async throws -> ApprovalStatus {
          return .approved
      }
  }

  // MARK: - GeminiEvent 파싱 단위 테스트

  final class GeminiEventParsingTests: XCTestCase {

      func test_parseMessageEvent() throws {
          let json = """
          {"type":"message","content":"에이전트가 작업을 시작합니다."}
          """
          let event = try JSONDecoder().decode(GeminiEvent.self, from: Data(json.utf8))
          XCTAssertEqual(event.type, "message")
          XCTAssertNotNil(event.content)
      }

      func test_parseResultEvent_withStats() throws {
          let json = """
          {
            "type": "result",
            "status": "success",
            "stats": {
              "total_tokens": 1234,
              "input_tokens": 800,
              "output_tokens": 434,
              "duration_ms": 2100,
              "tool_calls": 3
            }
          }
          """
          let event = try JSONDecoder().decode(GeminiEvent.self, from: Data(json.utf8))
          XCTAssertEqual(event.type, "result")
          XCTAssertEqual(event.stats?.total_tokens, 1234)
          XCTAssertEqual(event.stats?.input_tokens, 800)
          XCTAssertEqual(event.stats?.output_tokens, 434)
      }

      func test_parseResultEvent_missingInputTokens() throws {
          // 구버전 CLI: input_tokens 없음
          let json = """
          {"type":"result","stats":{"total_tokens":500,"output_tokens":200}}
          """
          let event = try JSONDecoder().decode(GeminiEvent.self, from: Data(json.utf8))
          XCTAssertNil(event.stats?.input_tokens)
          XCTAssertEqual(event.stats?.total_tokens, 500)
      }

      func test_parseErrorEvent() throws {
          let json = """
          {"type":"error","message":"Tool execution failed"}
          """
          let event = try JSONDecoder().decode(GeminiEvent.self, from: Data(json.utf8))
          XCTAssertEqual(event.type, "error")
          XCTAssertEqual(event.message, "Tool execution failed")
      }

      func test_cachedInputTokens_calculation() {
          // cachedInputTokens = total_tokens - input_tokens - output_tokens
          let stats = GeminiStats(total_tokens: 1000, input_tokens: 600,
                                  output_tokens: 300, duration_ms: nil, tool_calls: nil)
          let cached = ProcessClient.calculateCachedInputTokens(stats: stats)
          XCTAssertEqual(cached, 100)  // 1000 - 600 - 300
      }

      func test_cachedInputTokens_nilInputTokens_returnsZero() {
          let stats = GeminiStats(total_tokens: 500, input_tokens: nil,
                                  output_tokens: 200, duration_ms: nil, tool_calls: nil)
          let cached = ProcessClient.calculateCachedInputTokens(stats: stats)
          XCTAssertEqual(cached, 0)
      }

      func test_cachedInputTokens_negativeClampedToZero() {
          // 역산 결과가 음수인 경우 (데이터 오류) → 0으로 clamp
          let stats = GeminiStats(total_tokens: 100, input_tokens: 80,
                                  output_tokens: 80, duration_ms: nil, tool_calls: nil)
          let cached = ProcessClient.calculateCachedInputTokens(stats: stats)
          XCTAssertEqual(cached, 0)
      }
  }

  // MARK: - ProcessClient 통합 테스트 (실제 프로세스 spawn 없이 JSONL 파이프 테스트)

  final class ProcessClientJSONLTests: XCTestCase {

      func test_processJSONLLines_appendsLogsForMessageEvent() async throws {
          let store = MockCloudKitStore()
          let agentId = UUID()
          let runId = "test-run-001"

          let lines = [
              #"{"type":"init","content":"세션 시작"}"#,
              #"{"type":"message","content":"작업을 분석합니다."}"#,
              #"{"type":"tool_use","content":{"name":"read_file"}}"#,
              #"{"type":"tool_result","content":"파일 내용"}"#,
          ]

          let client = ProcessClient(agentId: agentId, runId: runId, store: store,
                                     maxTokensPerRun: nil)
          for line in lines {
              await client.processJSONLLine(line)
          }

          // init, message, tool_use, tool_result 4개 모두 appendLog 호출됨
          XCTAssertEqual(store.appendedLogs.count, 4)
          XCTAssertTrue(store.appendedLogs.allSatisfy { $0.level == .info })
      }

      func test_processJSONLLines_errorEvent_appendsWarnLog() async throws {
          let store = MockCloudKitStore()
          let client = ProcessClient(agentId: UUID(), runId: "run-002", store: store,
                                     maxTokensPerRun: nil)

          let errorLine = #"{"type":"error","message":"connection timeout"}"#
          await client.processJSONLLine(errorLine)

          XCTAssertEqual(store.appendedLogs.count, 1)
          XCTAssertEqual(store.appendedLogs[0].level, .warn)
      }

      func test_processJSONLLines_resultEvent_insertsTokenUsage() async throws {
          let store = MockCloudKitStore()
          let agentId = UUID()
          let client = ProcessClient(agentId: agentId, runId: "run-003", store: store,
                                     maxTokensPerRun: nil)

          let resultLine = """
          {"type":"result","stats":{"total_tokens":1234,"input_tokens":800,"output_tokens":434}}
          """
          await client.processJSONLLine(resultLine)

          XCTAssertEqual(store.insertedTokenUsages.count, 1)
          let usage = store.insertedTokenUsages[0]
          XCTAssertEqual(usage.inputTokens, 800)
          XCTAssertEqual(usage.outputTokens, 434)
          XCTAssertEqual(usage.cachedInputTokens, 0)   // 1234 - 800 - 434 = 0
          XCTAssertFalse(usage.partial)
      }

      func test_processJSONLLines_resultEvent_noStats_insertsPartialTokenUsage() async throws {
          let store = MockCloudKitStore()
          let client = ProcessClient(agentId: UUID(), runId: "run-004", store: store,
                                     maxTokensPerRun: nil)

          let resultLine = #"{"type":"result","status":"error"}"#
          await client.processJSONLLine(resultLine)

          XCTAssertEqual(store.insertedTokenUsages.count, 1)
          XCTAssertTrue(store.insertedTokenUsages[0].partial)
      }

      func test_processJSONLLines_redactionApplied() async throws {
          let store = MockCloudKitStore()
          let client = ProcessClient(agentId: UUID(), runId: "run-005", store: store,
                                     maxTokensPerRun: nil)

          let sensitiveContent = "API key: sk-proj-supersecretkey1234567890ABCDE"
          let line = """
          {"type":"message","content":"\(sensitiveContent)"}
          """
          await client.processJSONLLine(line)

          XCTAssertEqual(store.appendedLogs.count, 1)
          XCTAssertFalse(store.appendedLogs[0].payload.contains("sk-proj-supersecretkey1234567890ABCDE"))
          XCTAssertTrue(store.appendedLogs[0].payload.contains("[REDACTED]"))
      }

      func test_maxTokensPerRun_exceeded_terminates() async throws {
          let store = MockCloudKitStore()
          var terminateCalled = false
          let client = ProcessClient(agentId: UUID(), runId: "run-006", store: store,
                                     maxTokensPerRun: 100,
                                     onTerminate: { terminateCalled = true })

          // total_tokens: 150 → maxTokensPerRun(100) 초과
          let resultLine = """
          {"type":"result","stats":{"total_tokens":150,"input_tokens":100,"output_tokens":50}}
          """
          await client.processJSONLLine(resultLine)

          // 토큰 초과로 terminate 콜백이 호출되어야 함
          // (result 이벤트 처리 시 total_tokens 체크)
          XCTAssertTrue(terminateCalled)
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "ProcessClient" type not found

- [ ] **Step 3: ProcessClient.swift 구현**

  ```swift
  // Voyage/Engine/ProcessClient.swift
  import Foundation

  /// Gemini CLI 단기 실행 클라이언트.
  /// Heartbeat마다 새 프로세스를 spawn하고 JSONL 이벤트를 파싱한다.
  actor ProcessClient {

      // MARK: - 의존성

      private let agentId: UUID
      private let runId: String
      private let store: CloudKitStoreProtocol
      private let maxTokensPerRun: Int?
      private let onTerminate: (() -> Void)?

      // MARK: - 내부 상태

      private var process: Process?
      private var accumulatedTokens: Int = 0

      // MARK: - 초기화

      init(
          agentId: UUID,
          runId: String,
          store: CloudKitStoreProtocol,
          maxTokensPerRun: Int?,
          onTerminate: (() -> Void)? = nil
      ) {
          self.agentId = agentId
          self.runId = runId
          self.store = store
          self.maxTokensPerRun = maxTokensPerRun
          self.onTerminate = onTerminate
      }

      // MARK: - Spawn

      /// Gemini CLI 프로세스를 spawn하고 JSONL 스트림을 수신한다.
      /// - Parameters:
      ///   - prompt: Heartbeat 프롬프트 (가변 컨텍스트)
      ///   - hookPort: HookServer 포트 (VOYAGE_HOOK_PORT 환경변수)
      ///   - model: Gemini 모델명 (기본값: gemini-2.5-pro)
      ///   - workingDirectory: gemini spawn cwd (~/.Voyage/agents/{agentId}/workspace)
      func spawn(
          prompt: String,
          hookPort: UInt16,
          model: String = "gemini-2.5-pro",
          workingDirectory: URL
      ) async throws {
          let process = Process()
          self.process = process

          process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
          process.arguments = [
              "gemini",
              "-p", prompt,
              "--output-format", "stream-json",
              "--approval-mode=yolo",
              "--model", model
          ]
          process.currentDirectoryURL = workingDirectory

          // 환경변수 주입
          var env = ProcessInfo.processInfo.environment
          env["VOYAGE_HOOK_PORT"] = String(hookPort)
          env["VOYAGE_AGENT_ID"]  = agentId.uuidString
          env["VOYAGE_RUN_ID"]    = runId
          process.environment = env

          let outputPipe = Pipe()
          process.standardOutput = outputPipe
          process.standardError  = Pipe()  // stderr 버림 (오류는 JSONL error 이벤트로 수신)

          try process.run()

          // JSONL 스트림 비동기 읽기
          let fileHandle = outputPipe.fileHandleForReading
          for try await line in fileHandle.bytes.lines {
              await processJSONLLine(line)
          }

          process.waitUntilExit()
          self.process = nil
      }

      // MARK: - JSONL 이벤트 처리

      /// 단일 JSONL 라인을 파싱해 처리한다.
      /// 테스트에서 직접 호출 가능하도록 internal 접근 수준.
      func processJSONLLine(_ line: String) async {
          let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !trimmed.isEmpty else { return }

          guard let data = trimmed.data(using: .utf8),
                let event = try? JSONDecoder().decode(GeminiEvent.self, from: data) else {
              // 파싱 실패는 무시 (불완전한 줄일 수 있음)
              return
          }

          switch event.type {
          case "init", "message", "tool_use", "tool_result":
              await appendEventLog(event: event, level: .info)

          case "error":
              let msg = event.message ?? trimmed
              let redacted = RedactionFilter.redact(msg)
              try? await store.appendLog(
                  agentId: agentId, runId: runId,
                  stream: .system, level: .warn,
                  payload: redacted, summary: nil
              )

          case "result":
              await handleResultEvent(event: event, rawLine: trimmed)

          default:
              break  // 미지원 이벤트 타입 무시
          }
      }

      // MARK: - Private

      private func appendEventLog(event: GeminiEvent, level: LogLevel) async {
          let payloadString: String
          if let content = event.content {
              payloadString = content.jsonString
          } else {
              payloadString = event.type
          }
          let redacted = RedactionFilter.redact(payloadString)
          try? await store.appendLog(
              agentId: agentId, runId: runId,
              stream: .output, level: level,
              payload: redacted, summary: nil
          )
      }

      private func handleResultEvent(event: GeminiEvent, rawLine: String) async {
          if let stats = event.stats {
              let inputTokens       = stats.input_tokens ?? 0
              let outputTokens      = stats.output_tokens
              let cachedInputTokens = Self.calculateCachedInputTokens(stats: stats)
              let totalTokens       = stats.total_tokens

              try? await store.insertTokenUsage(
                  agentId: agentId, runId: runId,
                  provider: .gemini,
                  inputTokens: inputTokens,
                  outputTokens: outputTokens,
                  cachedInputTokens: cachedInputTokens,
                  partial: false
              )

              // maxTokensPerRun 실시간 모니터링
              accumulatedTokens += totalTokens
              if let limit = maxTokensPerRun, accumulatedTokens > limit {
                  try? await store.appendLog(
                      agentId: agentId, runId: runId,
                      stream: .system, level: .warn,
                      payload: "토큰 상한 초과로 조기 종료 (누적: \(accumulatedTokens), 상한: \(limit))",
                      summary: nil
                  )
                  terminate()
                  onTerminate?()
              }

          } else {
              // result 이벤트에 stats 없음 — 오류 종료 등
              try? await store.insertTokenUsage(
                  agentId: agentId, runId: runId,
                  provider: .gemini,
                  inputTokens: 0, outputTokens: 0, cachedInputTokens: 0,
                  partial: true
              )
              try? await store.appendLog(
                  agentId: agentId, runId: runId,
                  stream: .system, level: .warn,
                  payload: "TokenUsage stats 없음, partial 기록", summary: nil
              )
          }
      }

      // MARK: - 프로세스 제어

      /// 프로세스에 SIGTERM을 보낸다.
      func terminate() {
          process?.terminate()
      }

      // MARK: - 유틸리티 (테스트 접근용 internal)

      /// cachedInputTokens = total_tokens - input_tokens - output_tokens (역산)
      /// input_tokens가 없으면 0. 결과가 음수면 0으로 clamp.
      static func calculateCachedInputTokens(stats: GeminiStats) -> Int {
          guard let inputTokens = stats.input_tokens else { return 0 }
          let cached = stats.total_tokens - inputTokens - stats.output_tokens
          return max(0, cached)
      }
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 모든 테스트 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/ProcessClient.swift VoyageTests/EngineTests/ProcessClientTests.swift
  git commit -m "feat: ProcessClient — Gemini CLI spawn + JSONL 이벤트 파싱 + 토큰 모니터링"
  ```

---

## Task 4: HookServer 구현

**Files:**
- Create: `Voyage/Engine/HookServer.swift`
- Create: `VoyageTests/EngineTests/HookServerTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/HookServerTests.swift
  import XCTest
  import Foundation
  @testable import Voyage

  final class HookServerTests: XCTestCase {

      var server: HookServer!
      var store: MockCloudKitStore!

      override func setUp() async throws {
          store = MockCloudKitStore()
          server = HookServer(store: store)
          try await server.start()
      }

      override func tearDown() async throws {
          await server.stop()
      }

      // MARK: - 서버 시작 / 포트 바인딩

      func test_start_bindsRandomPort() async throws {
          let port = await server.port
          XCTAssertGreaterThan(port, 0)
          XCTAssertLessThanOrEqual(port, 65535)
      }

      func test_start_calledTwice_doesNotThrow() async throws {
          // 이미 시작된 서버에 start()를 다시 호출해도 안전해야 함
          try await server.start()
          let port = await server.port
          XCTAssertGreaterThan(port, 0)
      }

      // MARK: - POST /hook — allow 응답

      func test_postHook_withApprovedDecision_returnsAllow() async throws {
          // MockCloudKitStore.waitForApprovalDecision → .approved 반환
          let port = await server.port
          let url = URL(string: "http://127.0.0.1:\(port)/hook")!

          let requestBody: [String: Any] = [
              "hook_event_name": "BeforeTool",
              "tool_name": "run_shell_command",
              "tool_input": ["command": "ls -la"],
              "session_id": "sess-001",
              "agentId": UUID().uuidString,
              "runId": "run-001",
              "transcript_path": "/tmp/transcript.json"
          ]

          var request = URLRequest(url: url)
          request.httpMethod = "POST"
          request.setValue("application/json", forHTTPHeaderField: "Content-Type")
          request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

          let (data, response) = try await URLSession.shared.data(for: request)
          let httpResponse = response as! HTTPURLResponse

          XCTAssertEqual(httpResponse.statusCode, 200)

          let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
          XCTAssertEqual(json["decision"] as? String, "allow")
      }

      func test_postHook_insertsApprovalRequest() async throws {
          let port = await server.port
          let url = URL(string: "http://127.0.0.1:\(port)/hook")!
          let agentId = UUID()

          let requestBody: [String: Any] = [
              "hook_event_name": "BeforeTool",
              "tool_name": "write_file",
              "tool_input": ["path": "/tmp/test.txt", "content": "hello"],
              "session_id": "sess-002",
              "agentId": agentId.uuidString,
              "runId": "run-002",
              "transcript_path": "/tmp/transcript.json"
          ]

          var request = URLRequest(url: url)
          request.httpMethod = "POST"
          request.setValue("application/json", forHTTPHeaderField: "Content-Type")
          request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

          _ = try await URLSession.shared.data(for: request)

          XCTAssertEqual(store.insertedApprovalRequests.count, 1)
          let req = store.insertedApprovalRequests[0]
          XCTAssertEqual(req.triggerKind, .hook)
          XCTAssertEqual(req.toolName, "write_file")
      }

      // MARK: - 잘못된 요청

      func test_postHook_invalidJSON_returns400() async throws {
          let port = await server.port
          let url = URL(string: "http://127.0.0.1:\(port)/hook")!

          var request = URLRequest(url: url)
          request.httpMethod = "POST"
          request.setValue("application/json", forHTTPHeaderField: "Content-Type")
          request.httpBody = Data("not json".utf8)

          let (_, response) = try await URLSession.shared.data(for: request)
          let httpResponse = response as! HTTPURLResponse
          XCTAssertEqual(httpResponse.statusCode, 400)
      }

      func test_getHook_methodNotAllowed_returns405() async throws {
          let port = await server.port
          let url = URL(string: "http://127.0.0.1:\(port)/hook")!

          var request = URLRequest(url: url)
          request.httpMethod = "GET"

          let (_, response) = try await URLSession.shared.data(for: request)
          let httpResponse = response as! HTTPURLResponse
          XCTAssertEqual(httpResponse.statusCode, 405)
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "HookServer" type not found

- [ ] **Step 3: HookServer.swift 구현**

  ```swift
  // Voyage/Engine/HookServer.swift
  import Foundation
  import Network

  /// Gemini BeforeTool Hook 전용 경량 HTTP 서버.
  /// Mac 앱 시작 시 랜덤 포트에 바인딩한다.
  /// approval.sh 가 유일한 호출자.
  actor HookServer {

      // MARK: - 공개 상태

      private(set) var port: UInt16 = 0

      // MARK: - 의존성

      private let store: CloudKitStoreProtocol

      // MARK: - 내부 상태

      private var listener: NWListener?
      private var isRunning = false

      // MARK: - 초기화

      init(store: CloudKitStoreProtocol) {
          self.store = store
      }

      // MARK: - 시작 / 정지

      func start() async throws {
          guard !isRunning else { return }

          let parameters = NWParameters.tcp
          parameters.allowLocalEndpointReuse = true

          // 포트 0 → OS가 랜덤 포트 할당
          let listener = try NWListener(using: parameters, on: 0)
          self.listener = listener

          // 실제 바인딩된 포트 확인을 위한 continuation
          try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
              listener.stateUpdateHandler = { [weak self] state in
                  Task { [weak self] in
                      guard let self else { return }
                      switch state {
                      case .ready:
                          if let port = listener.port {
                              await self.setPort(port.rawValue)
                          }
                          continuation.resume()
                      case .failed(let error):
                          continuation.resume(throwing: error)
                      default:
                          break
                      }
                  }
              }

              listener.newConnectionHandler = { [weak self] connection in
                  Task { [weak self] in
                      await self?.handleConnection(connection)
                  }
              }

              listener.start(queue: .global(qos: .userInitiated))
          }

          isRunning = true
      }

      func stop() {
          listener?.cancel()
          listener = nil
          isRunning = false
          port = 0
      }

      // MARK: - Private

      private func setPort(_ p: UInt16) {
          self.port = p
      }

      private func handleConnection(_ connection: NWConnection) async {
          connection.start(queue: .global(qos: .userInitiated))

          // HTTP/1.1 요청 수신 (단순 버퍼 읽기)
          let requestData = await receiveData(connection: connection)
          guard let requestData else {
              connection.cancel()
              return
          }

          let response = await processHTTPRequest(data: requestData)
          await sendResponse(connection: connection, response: response)
          connection.cancel()
      }

      private func receiveData(connection: NWConnection) async -> Data? {
          await withCheckedContinuation { continuation in
              connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                  if let error {
                      print("[HookServer] receive error: \(error)")
                      continuation.resume(returning: nil)
                      return
                  }
                  continuation.resume(returning: data)
              }
          }
      }

      private func processHTTPRequest(data: Data) async -> HTTPResponse {
          guard let rawRequest = String(data: data, encoding: .utf8) else {
              return HTTPResponse(status: 400, body: #"{"error":"invalid encoding"}"#)
          }

          // HTTP 메서드 확인
          let lines = rawRequest.components(separatedBy: "\r\n")
          guard let requestLine = lines.first else {
              return HTTPResponse(status: 400, body: #"{"error":"empty request"}"#)
          }

          let parts = requestLine.components(separatedBy: " ")
          guard parts.count >= 2 else {
              return HTTPResponse(status: 400, body: #"{"error":"malformed request"}"#)
          }

          let method = parts[0]
          let path   = parts[1]

          guard path == "/hook" else {
              return HTTPResponse(status: 404, body: #"{"error":"not found"}"#)
          }

          guard method == "POST" else {
              return HTTPResponse(status: 405, body: #"{"error":"method not allowed"}"#)
          }

          // Body 추출 (빈 줄 이후)
          guard let bodyRange = rawRequest.range(of: "\r\n\r\n") else {
              return HTTPResponse(status: 400, body: #"{"error":"no body"}"#)
          }
          let bodyString = String(rawRequest[bodyRange.upperBound...])
          guard let bodyData = bodyString.data(using: .utf8),
                let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
              return HTTPResponse(status: 400, body: #"{"error":"invalid json"}"#)
          }

          return await processHookRequest(json: json)
      }

      private func processHookRequest(json: [String: Any]) async -> HTTPResponse {
          guard
              let agentIdString = json["agentId"] as? String,
              let agentId = UUID(uuidString: agentIdString),
              let runId = json["runId"] as? String,
              let toolName = json["tool_name"] as? String
          else {
              return HTTPResponse(status: 400, body: #"{"error":"missing required fields"}"#)
          }

          // tool_input JSON 직렬화
          let toolInputPayload: String
          if let toolInput = json["tool_input"],
             let payloadData = try? JSONSerialization.data(withJSONObject: toolInput),
             let payloadStr = String(data: payloadData, encoding: .utf8) {
              toolInputPayload = payloadStr
          } else {
              toolInputPayload = "{}"
          }

          // ApprovalRequest INSERT
          let approvalRequest: ApprovalRequest
          do {
              approvalRequest = try await store.insertApprovalRequest(
                  agentId: agentId,
                  runId: runId,
                  kind: toolNameToApprovalKind(toolName),
                  payload: toolInputPayload,
                  triggerKind: .hook,
                  toolName: toolName
              )
          } catch {
              return HTTPResponse(status: 500, body: #"{"error":"store error"}"#)
          }

          // CKSubscription 대기 (최대 24h)
          let decision: ApprovalStatus
          do {
              decision = try await store.waitForApprovalDecision(
                  id: approvalRequest.id,
                  timeout: 86400  // 24시간
              )
          } catch {
              // 타임아웃
              let body = #"{"decision":"deny","reason":"승인 대기 시간(24h)이 초과되었습니다. 동일한 작업을 다시 시도하지 마세요."}"#
              return HTTPResponse(status: 200, body: body)
          }

          switch decision {
          case .approved:
              return HTTPResponse(status: 200, body: #"{"decision":"allow"}"#)
          case .rejected:
              let body = #"{"decision":"deny","reason":"사용자가 이 작업을 승인하지 않았습니다. 동일한 작업을 다시 시도하지 마세요."}"#
              return HTTPResponse(status: 200, body: body)
          case .pending:
              let body = #"{"decision":"deny","reason":"승인 대기 시간(24h)이 초과되었습니다. 동일한 작업을 다시 시도하지 마세요."}"#
              return HTTPResponse(status: 200, body: body)
          }
      }

      private func toolNameToApprovalKind(_ toolName: String) -> ApprovalKind {
          switch toolName {
          case "write_file", "replace": return .fileWrite
          case "run_shell_command":     return .shell
          default:                      return .other
          }
      }

      private func sendResponse(connection: NWConnection, response: HTTPResponse) async {
          let httpResponse = """
          HTTP/1.1 \(response.status) \(response.status == 200 ? "OK" : "Error")\r\n\
          Content-Type: application/json\r\n\
          Content-Length: \(response.body.utf8.count)\r\n\
          Connection: close\r\n\
          \r\n\
          \(response.body)
          """
          guard let data = httpResponse.data(using: .utf8) else { return }

          await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
              connection.send(content: data, completion: .contentProcessed { _ in
                  continuation.resume()
              })
          }
      }
  }

  // MARK: - 내부 타입

  private struct HTTPResponse {
      let status: Int
      let body: String
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 모든 테스트 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/HookServer.swift VoyageTests/EngineTests/HookServerTests.swift
  git commit -m "feat: HookServer — NWListener 기반 POST /hook 엔드포인트 + CKSubscription 대기"
  ```

---

## Task 5: approval.sh 설치 (HookInstaller)

**Files:**
- Create: `Voyage/Engine/HookInstaller.swift`
- Create: `VoyageTests/EngineTests/HookInstallerTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/HookInstallerTests.swift
  import XCTest
  @testable import Voyage

  final class HookInstallerTests: XCTestCase {

      var tempDir: URL!

      override func setUp() throws {
          tempDir = FileManager.default.temporaryDirectory
              .appendingPathComponent("VoyageHookInstallerTest-\(UUID().uuidString)")
          try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
      }

      override func tearDown() throws {
          try? FileManager.default.removeItem(at: tempDir)
      }

      func test_install_createsApprovalSh() throws {
          let installer = HookInstaller(hooksDirectory: tempDir)
          try installer.install()

          let approvalShURL = tempDir.appendingPathComponent("approval.sh")
          XCTAssertTrue(FileManager.default.fileExists(atPath: approvalShURL.path))
      }

      func test_install_approvalSh_isExecutable() throws {
          let installer = HookInstaller(hooksDirectory: tempDir)
          try installer.install()

          let approvalShURL = tempDir.appendingPathComponent("approval.sh")
          let attributes = try FileManager.default.attributesOfItem(atPath: approvalShURL.path)
          let permissions = attributes[.posixPermissions] as? Int
          // 0o755 — 소유자 실행 비트 확인
          XCTAssertNotNil(permissions)
          XCTAssertEqual(permissions! & 0o100, 0o100, "소유자 실행 비트가 설정되어야 함")
      }

      func test_install_approvalSh_containsRequiredContent() throws {
          let installer = HookInstaller(hooksDirectory: tempDir)
          try installer.install()

          let approvalShURL = tempDir.appendingPathComponent("approval.sh")
          let content = try String(contentsOf: approvalShURL, encoding: .utf8)

          XCTAssertTrue(content.contains("#!/bin/bash"))
          XCTAssertTrue(content.contains("VOYAGE_HOOK_PORT"))
          XCTAssertTrue(content.contains("VOYAGE_AGENT_ID"))
          XCTAssertTrue(content.contains("VOYAGE_RUN_ID"))
          XCTAssertTrue(content.contains("/hook"))
          XCTAssertTrue(content.contains("curl"))
          XCTAssertTrue(content.contains("decision"))
      }

      func test_install_createsMockSh() throws {
          let installer = HookInstaller(hooksDirectory: tempDir)
          try installer.install()

          let mockShURL = tempDir.appendingPathComponent("approval_mock.sh")
          XCTAssertTrue(FileManager.default.fileExists(atPath: mockShURL.path))
      }

      func test_install_mockSh_containsAlwaysAllow() throws {
          let installer = HookInstaller(hooksDirectory: tempDir)
          try installer.install()

          let mockShURL = tempDir.appendingPathComponent("approval_mock.sh")
          let content = try String(contentsOf: mockShURL, encoding: .utf8)
          XCTAssertTrue(content.contains(#""decision":"allow""#))
      }

      func test_install_calledTwice_overwritesFiles() throws {
          let installer = HookInstaller(hooksDirectory: tempDir)
          try installer.install()
          // 두 번 호출해도 오류 없이 덮어쓰기
          XCTAssertNoThrow(try installer.install())
      }

      func test_install_createsHooksDirectory_ifAbsent() throws {
          let nonExistentDir = tempDir.appendingPathComponent("hooks")
          let installer = HookInstaller(hooksDirectory: nonExistentDir)
          try installer.install()

          XCTAssertTrue(FileManager.default.fileExists(atPath: nonExistentDir.path))
          XCTAssertTrue(
              FileManager.default.fileExists(
                  atPath: nonExistentDir.appendingPathComponent("approval.sh").path
              )
          )
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "HookInstaller" type not found

- [ ] **Step 3: HookInstaller.swift 구현**

  ```swift
  // Voyage/Engine/HookInstaller.swift
  import Foundation

  /// Mac 앱 시작 시 ~/.Voyage/hooks/ 에 approval.sh / approval_mock.sh 를 설치/갱신한다.
  struct HookInstaller {

      let hooksDirectory: URL

      // MARK: - 기본 경로

      static var defaultHooksDirectory: URL {
          FileManager.default.homeDirectoryForCurrentUser
              .appendingPathComponent(".Voyage/hooks")
      }

      init(hooksDirectory: URL = HookInstaller.defaultHooksDirectory) {
          self.hooksDirectory = hooksDirectory
      }

      // MARK: - 설치

      /// approval.sh 및 approval_mock.sh 를 설치(또는 갱신)한다.
      /// Mac 앱 시작 시 호출한다.
      func install() throws {
          // 디렉터리 생성 (없으면)
          try FileManager.default.createDirectory(
              at: hooksDirectory,
              withIntermediateDirectories: true,
              attributes: nil
          )

          // approval.sh 설치
          let approvalShURL = hooksDirectory.appendingPathComponent("approval.sh")
          try writeScript(content: approvalShContent, to: approvalShURL)

          // approval_mock.sh 설치 (테스트용 — 항상 allow)
          let mockShURL = hooksDirectory.appendingPathComponent("approval_mock.sh")
          try writeScript(content: approvalMockShContent, to: mockShURL)
      }

      // MARK: - Private

      private func writeScript(content: String, to url: URL) throws {
          guard let data = content.data(using: .utf8) else {
              throw HookInstallerError.encodingFailed
          }
          try data.write(to: url, options: .atomic)
          // chmod 755
          try FileManager.default.setAttributes(
              [.posixPermissions: 0o755],
              ofItemAtPath: url.path
          )
      }

      // MARK: - 스크립트 내용

      private var approvalShContent: String {
          """
          #!/bin/bash
          INPUT=$(cat)
          RESPONSE=$(curl -s -f -X POST "http://127.0.0.1:${VOYAGE_HOOK_PORT}/hook" \\
            -H "Content-Type: application/json" \\
            -d "$(echo "$INPUT" | jq \\
              --arg agentId "$VOYAGE_AGENT_ID" \\
              --arg runId "$VOYAGE_RUN_ID" \\
              '. + {agentId: $agentId, runId: $runId}')")

          if [ $? -ne 0 ] || [ -z "$RESPONSE" ]; then
            echo '{"decision":"deny","reason":"승인 서버에 연결할 수 없습니다. 동일한 작업을 다시 시도하지 마세요."}'
            exit 0
          fi

          echo "$RESPONSE"
          """
      }

      private var approvalMockShContent: String {
          """
          #!/bin/bash
          # approval_mock.sh — 테스트용. 모든 요청을 즉시 allow 처리한다.
          # 실제 HookServer 연결 없이 로컬 테스트 시 사용.
          echo '{"decision":"allow"}'
          """
      }
  }

  enum HookInstallerError: Error {
      case encodingFailed
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 모든 테스트 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/HookInstaller.swift VoyageTests/EngineTests/HookInstallerTests.swift
  git commit -m "feat: HookInstaller — approval.sh / approval_mock.sh 자동 설치 (chmod 755)"
  ```

---

## Task 6: Mac 앱 시작 시 HookServer + HookInstaller 연동

**Files:**
- Modify: `Voyage/VoyageApp.swift`

> 이 태스크는 테스트 대상이 아닌 앱 진입점 연결 작업이다. 빌드 성공과 콘솔 출력으로 확인한다.

- [ ] **Step 1: VoyageApp.swift 수정**

  ```swift
  // Voyage/VoyageApp.swift
  import SwiftUI

  @main
  struct VoyageApp: App {

      @StateObject private var appState = AppState()

      var body: some Scene {
          WindowGroup {
              ContentView()
                  .environmentObject(appState)
          }
      }
  }

  // MARK: - AppState

  @MainActor
  final class AppState: ObservableObject {

      let hookServer: HookServer
      let hookInstaller: HookInstaller

      init() {
          // CloudKitStore는 Plan 1에서 생성된 실제 구현체로 교체
          let store = CloudKitStore.shared   // Plan 1 싱글턴
          hookServer = HookServer(store: store)
          hookInstaller = HookInstaller()

          Task {
              await self.startupSequence()
          }
      }

      private func startupSequence() async {
          // 1. approval.sh 설치/갱신
          do {
              try hookInstaller.install()
              print("[Voyage] approval.sh 설치 완료: \(hookInstaller.hooksDirectory.path)")
          } catch {
              print("[Voyage] approval.sh 설치 실패: \(error)")
          }

          // 2. HookServer 시작
          do {
              try await hookServer.start()
              let port = await hookServer.port
              print("[Voyage] HookServer 시작 완료 — 포트: \(port)")
          } catch {
              print("[Voyage] HookServer 시작 실패: \(error)")
          }
      }
  }
  ```

- [ ] **Step 2: 빌드 확인**

  Xcode → Product → Build (⌘B)
  Expected: Build Succeeded

- [ ] **Step 3: 앱 실행 후 콘솔 확인**

  Xcode → Product → Run (⌘R)
  Expected 콘솔 출력:
  ```
  [Voyage] approval.sh 설치 완료: /Users/{username}/.Voyage/hooks
  [Voyage] HookServer 시작 완료 — 포트: {random_port}
  ```

- [ ] **Step 4: 커밋**

  ```bash
  git add Voyage/VoyageApp.swift
  git commit -m "feat: 앱 시작 시 HookServer 바인딩 + approval.sh 자동 설치"
  ```

---

## Task 7: 통합 검증

> 전체 Plan 4 컴포넌트가 올바르게 연동되는지 엔드-투-엔드 흐름을 검증한다.

- [ ] **Step 1: 단위 테스트 전체 실행**

  Xcode → Product → Test (⌘U)
  Expected:
  - `RedactionFilterTests` — 모든 테스트 PASS
  - `GeminiEventParsingTests` — 모든 테스트 PASS
  - `ProcessClientJSONLTests` — 모든 테스트 PASS
  - `HookServerTests` — 모든 테스트 PASS
  - `HookInstallerTests` — 모든 테스트 PASS

- [ ] **Step 2: approval.sh 수동 검증**

  HookServer 포트를 콘솔에서 확인한 뒤 터미널에서 직접 호출:

  ```bash
  # HookServer가 실행 중인 상태에서
  VOYAGE_HOOK_PORT={port} VOYAGE_AGENT_ID={uuid} VOYAGE_RUN_ID="test-run" \
    echo '{"hook_event_name":"BeforeTool","tool_name":"run_shell_command","tool_input":{"command":"ls"},"session_id":"s1","transcript_path":"/tmp/t.json"}' \
    | ~/.Voyage/hooks/approval.sh

  # Expected: {"decision":"allow"} 또는 {"decision":"deny",...}
  ```

- [ ] **Step 3: approval_mock.sh 수동 검증**

  ```bash
  echo '{}' | ~/.Voyage/hooks/approval_mock.sh
  # Expected: {"decision":"allow"}
  ```

- [ ] **Step 4: 최종 커밋**

  ```bash
  git add -A
  git commit -m "feat: Plan 4 통합 완료 — ProcessClient + HookServer + HookInstaller + RedactionFilter"
  ```

---

## 구현 시 주의사항

### NWListener 포트 확인 타이밍

`NWListener`가 `.ready` 상태로 전환된 후에만 `listener.port`가 유효하다. `stateUpdateHandler`에서 `.ready` 수신 시 포트를 저장해야 한다.

### Process.terminate() vs SIGKILL

`Process.terminate()`는 SIGTERM을 보낸다. 5초 대기 후 미종료 시 SIGKILL을 수동으로 보내야 한다:

```swift
process.terminate()
try await Task.sleep(for: .seconds(5))
if process.isRunning {
    kill(process.processIdentifier, SIGKILL)
}
```

### HTTP/1.1 수동 파싱 제한

`HookServer`는 단일 엔드포인트(`POST /hook`)만 처리하는 단순 서버다. `Transfer-Encoding: chunked`나 멀티파트 등 복잡한 HTTP 기능은 지원하지 않는다. `approval.sh`는 항상 단순 JSON body를 보내므로 충분하다.

### RedactionFilter 순서

홈 경로 치환을 API 키 마스킹보다 **먼저** 실행해야 한다. 경로 내에 키가 포함된 경우 경로를 먼저 정규화하면 이후 패턴 매칭이 더 안정적이다.

### cachedInputTokens 역산 안전성

`total_tokens - input_tokens - output_tokens` 결과가 음수일 수 있다 (구버전 CLI 데이터 불일치). `max(0, calculated)` 로 clamp 처리가 필수다.

---

## 다음 단계

Plan 4 완료 후:
- **Plan 5**: `AgentActor` 구현 — `ProcessClient`와 `HookServer`를 소유하는 핵심 오케스트레이터
- **Plan 5에서 추가될 것**: `ContextBuilder` (AGENTS.md + settings.json 생성), `HeartbeatScheduler`, `SleepWatcher` 연동
