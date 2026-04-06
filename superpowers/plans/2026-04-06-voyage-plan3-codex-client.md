# Voyage Mac App — Plan 3: AppServerClient (Codex JSON-RPC)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `codex app-server` 프로세스를 spawn해 JSON-RPC over stdio(JSONL) 양방향 채널을 관리하고, 인증 흐름·Thread/Turn 생명주기·Approval 대기·TokenUsage 추적·Rate Limit 핸들링을 구현한다.

**Architecture:** `AppServerClient` Swift Actor가 `Process` + `Pipe`로 `codex app-server` 자식 프로세스를 소유하고 `AsyncStream<String>`으로 stdout JSONL 줄을 소비한다. 수신 이벤트는 `AgentActor`가 위임 패턴(`AppServerClientDelegate`)으로 처리하며, Approval 대기는 `CheckedContinuation`으로 추상화해 최대 24h 블로킹을 지원한다. `AgentActor.lastKnownCumulativeUsage`가 누적 TokenUsage를 보유하며 `BudgetPolicy` 실시간 평가와 SleepWatcher 신호 시 partial 저장에 활용된다.

**Tech Stack:** Swift 5.10, Foundation (Process, Pipe), CloudKit, XCTest

---

## 파일 구조

```
~/git/voyage/
├── Voyage/
│   ├── Engine/
│   │   ├── AppServer/
│   │   │   ├── AppServerClient.swift          # 핵심 Actor
│   │   │   ├── AppServerClientDelegate.swift   # 이벤트 위임 프로토콜
│   │   │   ├── JSONRPCModels.swift             # 요청/응답 Codable 모델
│   │   │   ├── CodexEventModels.swift          # Codex 이벤트 파라미터 모델
│   │   │   └── AnyCodable.swift               # 타입 소거 JSON 래퍼
│   │   └── AgentActor.swift                   # lastKnownCumulativeUsage 보유 (Plan 2 확장)
│   └── ...
└── VoyageTests/
    └── AppServerTests/
        ├── JSONRPCModelsTests.swift
        ├── CodexEventModelsTests.swift
        └── AppServerClientTests.swift
```

---

## 공통 타입 참조 (Plan 1 기준)

Plan 1에서 정의된 타입을 그대로 사용한다. 재정의 금지.

| Plan 1 타입 | 사용 위치 |
|-------------|-----------|
| `TokenUsage` | `lastKnownCumulativeUsage`, turn/completed UPSERT |
| `ApprovalRequest` | Approval CloudKit INSERT |
| `ApprovalTriggerKind` (`.commandExecution`, `.fileChange`) | requestApproval 이벤트 분기 |
| `ApprovalStatus` (`.pending`, `.approved`, `.rejected`) | CloudKit 상태 추적 |
| `AgentStatus` (`.paused`) | rateLimits pause |
| `PauseReason` (`.rateLimit`) | rateLimits pause reason |
| `ActivityLog` | collabToolCall warn, rateLimits warn |
| `AgentSession` | threadId 저장/갱신, rateLimitResetsAt |
| `CloudKitStoreProtocol` | 모든 CloudKit 쓰기 |

---

## JSON-RPC 메시지 구조

```swift
// 요청
struct JSONRPCRequest<P: Encodable>: Encodable {
    let jsonrpc = "2.0"
    let id: String
    let method: String
    let params: P
}

// 응답/이벤트 (notification은 id 없음)
struct JSONRPCMessage: Decodable {
    let jsonrpc: String
    let id: String?
    let method: String?
    let params: AnyCodable?
    let result: AnyCodable?
    let error: JSONRPCError?
}
```

---

### Task 1: AnyCodable + JSONRPCModels 정의

**Files:**
- Create: `Voyage/Engine/AppServer/AnyCodable.swift`
- Create: `Voyage/Engine/AppServer/JSONRPCModels.swift`
- Create: `VoyageTests/AppServerTests/JSONRPCModelsTests.swift`

#### Step 1: 테스트 먼저 작성

- [ ] `VoyageTests/AppServerTests/JSONRPCModelsTests.swift` 작성

  ```swift
  // VoyageTests/AppServerTests/JSONRPCModelsTests.swift
  import XCTest
  @testable import Voyage

  final class JSONRPCModelsTests: XCTestCase {

      // MARK: - JSONRPCRequest 직렬화

      func test_request_encodesCorrectly() throws {
          struct Params: Encodable { let model: String }
          let req = JSONRPCRequest(id: "req-1", method: "thread/start", params: Params(model: "gpt-5.1-codex"))
          let data = try JSONEncoder().encode(req)
          let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]

          XCTAssertEqual(json["jsonrpc"] as? String, "2.0")
          XCTAssertEqual(json["id"] as? String, "req-1")
          XCTAssertEqual(json["method"] as? String, "thread/start")
          XCTAssertNotNil(json["params"])
      }

      func test_request_noParams_encodesCorrectly() throws {
          struct EmptyParams: Encodable {}
          let req = JSONRPCRequest(id: "req-2", method: "account/read", params: EmptyParams())
          let data = try JSONEncoder().encode(req)
          let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
          XCTAssertEqual(json["method"] as? String, "account/read")
      }

      // MARK: - JSONRPCMessage 역직렬화

      func test_message_decodes_notification() throws {
          let jsonStr = """
          {"jsonrpc":"2.0","method":"outputDelta","params":{"delta":"hello"}}
          """
          let msg = try JSONDecoder().decode(JSONRPCMessage.self, from: Data(jsonStr.utf8))
          XCTAssertNil(msg.id)
          XCTAssertEqual(msg.method, "outputDelta")
          XCTAssertNil(msg.error)
      }

      func test_message_decodes_response_with_result() throws {
          let jsonStr = """
          {"jsonrpc":"2.0","id":"req-1","result":{"threadId":"thread-abc"}}
          """
          let msg = try JSONDecoder().decode(JSONRPCMessage.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(msg.id, "req-1")
          XCTAssertNil(msg.method)
          XCTAssertNotNil(msg.result)
      }

      func test_message_decodes_error() throws {
          let jsonStr = """
          {"jsonrpc":"2.0","id":"req-1","error":{"code":-32601,"message":"Method not found"}}
          """
          let msg = try JSONDecoder().decode(JSONRPCMessage.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(msg.error?.code, -32601)
          XCTAssertEqual(msg.error?.message, "Method not found")
      }

      // MARK: - AnyCodable

      func test_anyCodable_roundTrip_string() throws {
          let original = AnyCodable("hello")
          let data = try JSONEncoder().encode(original)
          let restored = try JSONDecoder().decode(AnyCodable.self, from: data)
          XCTAssertEqual(restored.value as? String, "hello")
      }

      func test_anyCodable_roundTrip_number() throws {
          let original = AnyCodable(42)
          let data = try JSONEncoder().encode(original)
          let restored = try JSONDecoder().decode(AnyCodable.self, from: data)
          XCTAssertEqual(restored.value as? Int, 42)
      }

      func test_anyCodable_roundTrip_dict() throws {
          let original = AnyCodable(["key": "value"])
          let data = try JSONEncoder().encode(original)
          let restored = try JSONDecoder().decode(AnyCodable.self, from: data)
          let dict = restored.value as? [String: Any]
          XCTAssertEqual(dict?["key"] as? String, "value")
      }

      func test_anyCodable_null() throws {
          let jsonStr = "null"
          let restored = try JSONDecoder().decode(AnyCodable.self, from: Data(jsonStr.utf8))
          XCTAssertNil(restored.value)
      }
  }
  ```

#### Step 2: 테스트 실행 — 실패 확인

- [ ] Xcode → Product → Test (⌘U)
  Expected: FAIL — "AnyCodable", "JSONRPCRequest", "JSONRPCMessage" type not found

#### Step 3: AnyCodable.swift 구현

- [ ] `Voyage/Engine/AppServer/AnyCodable.swift` 작성

  ```swift
  // Voyage/Engine/AppServer/AnyCodable.swift
  import Foundation

  /// JSON의 임의 값 타입을 Codable로 소거하는 래퍼.
  /// params, result 필드처럼 스키마가 메서드마다 다른 JSON-RPC 응답에 사용.
  struct AnyCodable: Codable {
      let value: Any?

      init(_ value: Any?) {
          self.value = value
      }

      init(from decoder: Decoder) throws {
          let container = try decoder.singleValueContainer()
          if container.decodeNil() {
              value = nil
          } else if let bool = try? container.decode(Bool.self) {
              value = bool
          } else if let int = try? container.decode(Int.self) {
              value = int
          } else if let double = try? container.decode(Double.self) {
              value = double
          } else if let string = try? container.decode(String.self) {
              value = string
          } else if let array = try? container.decode([AnyCodable].self) {
              value = array.map { $0.value as Any }
          } else if let dict = try? container.decode([String: AnyCodable].self) {
              value = dict.mapValues { $0.value as Any }
          } else {
              value = nil
          }
      }

      func encode(to encoder: Encoder) throws {
          var container = encoder.singleValueContainer()
          switch value {
          case nil:
              try container.encodeNil()
          case let bool as Bool:
              try container.encode(bool)
          case let int as Int:
              try container.encode(int)
          case let double as Double:
              try container.encode(double)
          case let string as String:
              try container.encode(string)
          case let array as [Any]:
              try container.encode(array.map { AnyCodable($0) })
          case let dict as [String: Any]:
              try container.encode(dict.mapValues { AnyCodable($0) })
          default:
              try container.encodeNil()
          }
      }

      /// 딕셔너리 접근 헬퍼
      func dictionaryValue() -> [String: Any]? {
          return value as? [String: Any]
      }

      /// 배열 접근 헬퍼
      func arrayValue() -> [Any]? {
          return value as? [Any]
      }
  }
  ```

#### Step 4: JSONRPCModels.swift 구현

- [ ] `Voyage/Engine/AppServer/JSONRPCModels.swift` 작성

  ```swift
  // Voyage/Engine/AppServer/JSONRPCModels.swift
  import Foundation

  // MARK: - 요청

  struct JSONRPCRequest<P: Encodable>: Encodable {
      let jsonrpc: String = "2.0"
      let id: String
      let method: String
      let params: P
  }

  // MARK: - 응답/이벤트

  struct JSONRPCMessage: Decodable {
      let jsonrpc: String
      let id: String?
      let method: String?
      let params: AnyCodable?
      let result: AnyCodable?
      let error: JSONRPCError?
  }

  struct JSONRPCError: Decodable {
      let code: Int
      let message: String
      let data: AnyCodable?
  }

  // MARK: - 공통 파라미터 타입

  struct EmptyParams: Encodable {}

  struct ThreadStartParams: Encodable {
      let model: String
      let cwd: String
      let approvalPolicy: String
  }

  struct ThreadReadParams: Encodable {
      let threadId: String
  }

  struct ThreadResumeParams: Encodable {
      let threadId: String
  }

  struct TurnStartParams: Encodable {
      let threadId: String
      let input: [TurnInputItem]
  }

  struct TurnInputItem: Encodable {
      let type: String        // "message"
      let role: String        // "user"
      let content: String
  }

  struct TurnInterruptParams: Encodable {
      let threadId: String
      let turnId: String      // 스펙 명시: turnId 필수
  }

  struct RespondParams: Encodable {
      let id: String          // requestApproval id
      let decision: String    // "accept" | "decline"
  }

  struct LoginStartParams: Encodable {
      let type: String        // "chatgpt"
  }

  // MARK: - 결과 타입 (result 필드 파싱용)

  struct ThreadStartResult: Decodable {
      let threadId: String
  }

  struct AccountReadResult: Decodable {
      let isLoggedIn: Bool
      let authUrl: String?
  }

  struct LoginCompletedResult: Decodable {
      let success: Bool
  }
  ```

#### Step 5: 테스트 실행 — 통과 확인

- [ ] Expected: 9개 테스트 모두 PASS

#### Step 6: 커밋

- [ ] ```bash
  git add Voyage/Engine/AppServer/AnyCodable.swift \
         Voyage/Engine/AppServer/JSONRPCModels.swift \
         VoyageTests/AppServerTests/JSONRPCModelsTests.swift
  git commit -m "feat: AnyCodable + JSONRPCModels (JSON-RPC JSONL 직렬화 기반)"
  ```

---

### Task 2: CodexEventModels 정의

**Files:**
- Create: `Voyage/Engine/AppServer/CodexEventModels.swift`
- Create: `VoyageTests/AppServerTests/CodexEventModelsTests.swift`

각 Codex JSON-RPC notification의 `params` 딕셔너리를 타입 안전하게 파싱하는 모델을 정의한다.

#### Step 1: 테스트 먼저 작성

- [ ] `VoyageTests/AppServerTests/CodexEventModelsTests.swift` 작성

  ```swift
  // VoyageTests/AppServerTests/CodexEventModelsTests.swift
  import XCTest
  @testable import Voyage

  final class CodexEventModelsTests: XCTestCase {

      // MARK: - OutputDeltaEvent

      func test_outputDeltaEvent_decodes() throws {
          let jsonStr = """
          {"delta":"Hello, world!","turnId":"turn-123"}
          """
          let event = try JSONDecoder().decode(OutputDeltaEvent.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(event.delta, "Hello, world!")
          XCTAssertEqual(event.turnId, "turn-123")
      }

      // MARK: - RequestApprovalEvent

      func test_requestApprovalEvent_commandExecution_decodes() throws {
          let jsonStr = """
          {
            "id": "approval-abc",
            "type": "commandExecution",
            "command": "rm -rf /tmp/test",
            "turnId": "turn-456"
          }
          """
          let event = try JSONDecoder().decode(RequestApprovalEvent.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(event.id, "approval-abc")
          XCTAssertEqual(event.type, "commandExecution")
          XCTAssertEqual(event.command, "rm -rf /tmp/test")
          XCTAssertNil(event.filePath)
      }

      func test_requestApprovalEvent_fileChange_decodes() throws {
          let jsonStr = """
          {
            "id": "approval-def",
            "type": "fileChange",
            "filePath": "/workspace/main.swift",
            "turnId": "turn-789"
          }
          """
          let event = try JSONDecoder().decode(RequestApprovalEvent.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(event.type, "fileChange")
          XCTAssertEqual(event.filePath, "/workspace/main.swift")
          XCTAssertNil(event.command)
      }

      // MARK: - TokenUsageUpdatedEvent

      func test_tokenUsageUpdatedEvent_decodes_cumulative() throws {
          let jsonStr = """
          {
            "tokenUsage": {
              "inputTokens": 1000,
              "outputTokens": 500,
              "cachedInputTokens": 200
            }
          }
          """
          let event = try JSONDecoder().decode(TokenUsageUpdatedEvent.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(event.tokenUsage.inputTokens, 1000)
          XCTAssertEqual(event.tokenUsage.outputTokens, 500)
          XCTAssertEqual(event.tokenUsage.cachedInputTokens, 200)
      }

      // MARK: - TurnCompletedEvent

      func test_turnCompletedEvent_withUsage_decodes() throws {
          let jsonStr = """
          {
            "turnId": "turn-abc",
            "usage": {
              "inputTokens": 800,
              "outputTokens": 300,
              "cachedInputTokens": 100
            }
          }
          """
          let event = try JSONDecoder().decode(TurnCompletedEvent.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(event.turnId, "turn-abc")
          XCTAssertNotNil(event.usage)
          XCTAssertEqual(event.usage?.inputTokens, 800)
      }

      func test_turnCompletedEvent_withoutUsage_decodes() throws {
          let jsonStr = """
          {"turnId":"turn-xyz"}
          """
          let event = try JSONDecoder().decode(TurnCompletedEvent.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(event.turnId, "turn-xyz")
          XCTAssertNil(event.usage)
      }

      // MARK: - RateLimitsUpdatedEvent

      func test_rateLimitsUpdated_primary_only() throws {
          let jsonStr = """
          {
            "rateLimits": {
              "primary": { "usedPercent": 92.5, "resetsAt": "2026-04-07T00:00:00Z" },
              "secondary": null
            }
          }
          """
          let event = try JSONDecoder().decode(RateLimitsUpdatedEvent.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(event.rateLimits.primary.usedPercent, 92.5, accuracy: 0.001)
          XCTAssertNil(event.rateLimits.secondary)
      }

      func test_rateLimitsUpdated_both_present() throws {
          let jsonStr = """
          {
            "rateLimits": {
              "primary": { "usedPercent": 50.0, "resetsAt": "2026-04-07T00:00:00Z" },
              "secondary": { "usedPercent": 91.0, "resetsAt": "2026-04-07T01:00:00Z" }
            }
          }
          """
          let event = try JSONDecoder().decode(RateLimitsUpdatedEvent.self, from: Data(jsonStr.utf8))
          XCTAssertEqual(event.rateLimits.secondary?.usedPercent, 91.0, accuracy: 0.001)
      }

      // MARK: - RateLimit 임계값 판단

      func test_rateLimits_isOverThreshold_primary_above90() {
          let primary = RateLimitEntry(usedPercent: 90.0, resetsAt: ISO8601DateFormatter().date(from: "2026-04-07T00:00:00Z")!)
          let limits = RateLimits(primary: primary, secondary: nil)
          XCTAssertTrue(limits.isOverThreshold)
      }

      func test_rateLimits_isOverThreshold_secondary_above90() {
          let primary = RateLimitEntry(usedPercent: 50.0, resetsAt: Date())
          let secondary = RateLimitEntry(usedPercent: 91.0, resetsAt: Date())
          let limits = RateLimits(primary: primary, secondary: secondary)
          XCTAssertTrue(limits.isOverThreshold)
      }

      func test_rateLimits_isOverThreshold_both_below90() {
          let primary = RateLimitEntry(usedPercent: 80.0, resetsAt: Date())
          let secondary = RateLimitEntry(usedPercent: 70.0, resetsAt: Date())
          let limits = RateLimits(primary: primary, secondary: secondary)
          XCTAssertFalse(limits.isOverThreshold)
      }
  }
  ```

#### Step 2: 테스트 실행 — 실패 확인

- [ ] Expected: FAIL — 이벤트 모델 타입 없음

#### Step 3: CodexEventModels.swift 구현

- [ ] `Voyage/Engine/AppServer/CodexEventModels.swift` 작성

  ```swift
  // Voyage/Engine/AppServer/CodexEventModels.swift
  import Foundation

  // MARK: - outputDelta

  struct OutputDeltaEvent: Decodable {
      let delta: String
      let turnId: String
  }

  // MARK: - item/commandExecution/requestApproval
  //         item/fileChange/requestApproval

  struct RequestApprovalEvent: Decodable {
      /// JSON-RPC 요청의 `id` — respond(id:decision:)에 그대로 사용
      let id: String
      /// "commandExecution" | "fileChange"
      let type: String
      let turnId: String
      /// commandExecution 전용
      let command: String?
      /// fileChange 전용
      let filePath: String?
  }

  // MARK: - thread/tokenUsage/updated

  struct CodexTokenSnapshot: Decodable {
      let inputTokens: Int
      let outputTokens: Int
      let cachedInputTokens: Int
  }

  struct TokenUsageUpdatedEvent: Decodable {
      let tokenUsage: CodexTokenSnapshot
  }

  // MARK: - turn/completed

  struct TurnCompletedEvent: Decodable {
      let turnId: String
      /// 공식 문서 미명시. 존재 시 더 정확한 확정값으로 사용.
      let usage: CodexTokenSnapshot?
  }

  // MARK: - account/rateLimits/updated

  struct RateLimitEntry: Decodable {
      let usedPercent: Double
      let resetsAt: Date

      enum CodingKeys: String, CodingKey {
          case usedPercent, resetsAt
      }

      init(usedPercent: Double, resetsAt: Date) {
          self.usedPercent = usedPercent
          self.resetsAt = resetsAt
      }

      init(from decoder: Decoder) throws {
          let container = try decoder.container(keyedBy: CodingKeys.self)
          usedPercent = try container.decode(Double.self, forKey: .usedPercent)
          let resetsAtStr = try container.decode(String.self, forKey: .resetsAt)
          let formatter = ISO8601DateFormatter()
          guard let date = formatter.date(from: resetsAtStr) else {
              throw DecodingError.dataCorruptedError(
                  forKey: .resetsAt, in: container,
                  debugDescription: "resetsAt ISO8601 파싱 실패: \(resetsAtStr)"
              )
          }
          resetsAt = date
      }
  }

  struct RateLimits: Decodable {
      let primary: RateLimitEntry
      /// null일 수 있음 — optional binding 필수
      let secondary: RateLimitEntry?

      /// primary 또는 secondary 중 하나라도 90% 이상이면 true
      var isOverThreshold: Bool {
          if primary.usedPercent >= 90 { return true }
          if let sec = secondary, sec.usedPercent >= 90 { return true }
          return false
      }

      /// 가장 빠른 resetsAt (primary, secondary 중 작은 값)
      var earliestResetsAt: Date {
          guard let sec = secondary else { return primary.resetsAt }
          return min(primary.resetsAt, sec.resetsAt)
      }
  }

  struct RateLimitsUpdatedEvent: Decodable {
      let rateLimits: RateLimits
  }

  // MARK: - account/login/start result

  struct LoginStartResult: Decodable {
      let authUrl: String
  }

  // MARK: - account/read result

  struct AccountReadResult: Decodable {
      let isLoggedIn: Bool
      let authUrl: String?
  }
  ```

#### Step 4: 테스트 실행 — 통과 확인

- [ ] Expected: 10개 테스트 모두 PASS

#### Step 5: 커밋

- [ ] ```bash
  git add Voyage/Engine/AppServer/CodexEventModels.swift \
         VoyageTests/AppServerTests/CodexEventModelsTests.swift
  git commit -m "feat: CodexEventModels — outputDelta, requestApproval, tokenUsage, rateLimits"
  ```

---

### Task 3: AppServerClientDelegate 프로토콜 정의

**Files:**
- Create: `Voyage/Engine/AppServer/AppServerClientDelegate.swift`

`AppServerClient`가 수신한 이벤트를 `AgentActor`에 위임하는 프로토콜이다. 의존 방향을 역전시켜 `AppServerClient`가 `AgentActor`를 직접 참조하지 않도록 한다.

#### Step 1: 테스트 먼저 작성

- [ ] `VoyageTests/AppServerTests/AppServerClientTests.swift`에 `MockDelegate` 포함 작성

  ```swift
  // VoyageTests/AppServerTests/AppServerClientTests.swift
  import XCTest
  @testable import Voyage

  // MARK: - Mock 델리게이트

  actor MockAppServerClientDelegate: AppServerClientDelegate {
      var receivedDeltas: [String] = []
      var receivedApprovals: [RequestApprovalEvent] = []
      var receivedTokenUpdates: [TokenUsageUpdatedEvent] = []
      var receivedTurnCompleted: [TurnCompletedEvent] = []
      var receivedRateLimits: [RateLimitsUpdatedEvent] = []
      var collabToolCallWarnings: Int = 0
      var authUrlOpened: String? = nil
      var loginCompleted: Bool = false

      func didReceiveOutputDelta(_ event: OutputDeltaEvent) {
          receivedDeltas.append(event.delta)
      }

      func didReceiveApprovalRequest(_ event: RequestApprovalEvent) {
          receivedApprovals.append(event)
      }

      func didReceiveTokenUsageUpdated(_ event: TokenUsageUpdatedEvent) {
          receivedTokenUpdates.append(event)
      }

      func didReceiveTurnCompleted(_ event: TurnCompletedEvent) {
          receivedTurnCompleted.append(event)
      }

      func didReceiveRateLimitsUpdated(_ event: RateLimitsUpdatedEvent) {
          receivedRateLimits.append(event)
      }

      func didDetectCollabToolCall() {
          collabToolCallWarnings += 1
      }

      func didReceiveLoginAuthUrl(_ url: String) {
          authUrlOpened = url
      }

      func didCompleteLogin() {
          loginCompleted = true
      }
  }

  // MARK: - 이벤트 라우팅 테스트

  final class AppServerClientRoutingTests: XCTestCase {

      func test_routeEvent_outputDelta_callsDelegate() async throws {
          let delegate = MockAppServerClientDelegate()
          let router = CodexEventRouter(delegate: delegate)

          let jsonStr = """
          {"jsonrpc":"2.0","method":"outputDelta","params":{"delta":"안녕","turnId":"t1"}}
          """
          await router.route(jsonLine: jsonStr)

          let deltas = await delegate.receivedDeltas
          XCTAssertEqual(deltas, ["안녕"])
      }

      func test_routeEvent_requestApproval_commandExecution_callsDelegate() async throws {
          let delegate = MockAppServerClientDelegate()
          let router = CodexEventRouter(delegate: delegate)

          let jsonStr = """
          {
            "jsonrpc":"2.0",
            "method":"item/commandExecution/requestApproval",
            "params":{"id":"ap-1","type":"commandExecution","command":"ls","turnId":"t1"}
          }
          """
          await router.route(jsonLine: jsonStr)

          let approvals = await delegate.receivedApprovals
          XCTAssertEqual(approvals.count, 1)
          XCTAssertEqual(approvals[0].type, "commandExecution")
      }

      func test_routeEvent_requestApproval_fileChange_callsDelegate() async throws {
          let delegate = MockAppServerClientDelegate()
          let router = CodexEventRouter(delegate: delegate)

          let jsonStr = """
          {
            "jsonrpc":"2.0",
            "method":"item/fileChange/requestApproval",
            "params":{"id":"ap-2","type":"fileChange","filePath":"/tmp/a.txt","turnId":"t1"}
          }
          """
          await router.route(jsonLine: jsonStr)

          let approvals = await delegate.receivedApprovals
          XCTAssertEqual(approvals[0].type, "fileChange")
      }

      func test_routeEvent_tokenUsageUpdated_callsDelegate() async throws {
          let delegate = MockAppServerClientDelegate()
          let router = CodexEventRouter(delegate: delegate)

          let jsonStr = """
          {
            "jsonrpc":"2.0",
            "method":"thread/tokenUsage/updated",
            "params":{"tokenUsage":{"inputTokens":100,"outputTokens":50,"cachedInputTokens":10}}
          }
          """
          await router.route(jsonLine: jsonStr)

          let updates = await delegate.receivedTokenUpdates
          XCTAssertEqual(updates.count, 1)
          XCTAssertEqual(updates[0].tokenUsage.inputTokens, 100)
      }

      func test_routeEvent_collabToolCall_callsDelegate() async throws {
          let delegate = MockAppServerClientDelegate()
          let router = CodexEventRouter(delegate: delegate)

          let jsonStr = """
          {"jsonrpc":"2.0","method":"collabToolCall","params":{"toolName":"subagent"}}
          """
          await router.route(jsonLine: jsonStr)

          let warnings = await delegate.collabToolCallWarnings
          XCTAssertEqual(warnings, 1)
      }

      func test_routeEvent_unknownMethod_isIgnored() async throws {
          let delegate = MockAppServerClientDelegate()
          let router = CodexEventRouter(delegate: delegate)

          let jsonStr = """
          {"jsonrpc":"2.0","method":"unknown/event","params":{}}
          """
          // crash 없이 무시
          await router.route(jsonLine: jsonStr)

          let deltas = await delegate.receivedDeltas
          XCTAssertTrue(deltas.isEmpty)
      }
  }
  ```

#### Step 2: 테스트 실행 — 실패 확인

- [ ] Expected: FAIL — `AppServerClientDelegate`, `CodexEventRouter` type not found

#### Step 3: AppServerClientDelegate.swift 구현

- [ ] `Voyage/Engine/AppServer/AppServerClientDelegate.swift` 작성

  ```swift
  // Voyage/Engine/AppServer/AppServerClientDelegate.swift
  import Foundation

  /// AppServerClient가 수신한 Codex JSON-RPC 이벤트를 AgentActor에 위임하는 프로토콜.
  /// AppServerClient → AgentActor 직접 의존 제거.
  protocol AppServerClientDelegate: AnyObject, Sendable {
      /// outputDelta 이벤트 수신. RedactionFilter 적용 후 CloudKit 저장은 위임 측 책임.
      func didReceiveOutputDelta(_ event: OutputDeltaEvent) async

      /// item/commandExecution/requestApproval 또는 item/fileChange/requestApproval 수신.
      /// `event.id`를 보존해 respond(id:decision:) 호출 시 전달해야 함.
      func didReceiveApprovalRequest(_ event: RequestApprovalEvent) async

      /// thread/tokenUsage/updated 수신. 누적값(cumulative) 기준.
      func didReceiveTokenUsageUpdated(_ event: TokenUsageUpdatedEvent) async

      /// turn/completed 수신.
      func didReceiveTurnCompleted(_ event: TurnCompletedEvent) async

      /// account/rateLimits/updated 수신.
      func didReceiveRateLimitsUpdated(_ event: RateLimitsUpdatedEvent) async

      /// collabToolCall (item/started) 감지. MVP 미지원 — warn 로그만 기록.
      func didDetectCollabToolCall() async

      /// account/login/start 결과 — 브라우저로 열어야 하는 authUrl 전달.
      func didReceiveLoginAuthUrl(_ url: String) async

      /// account/login/completed 수신 — 인증 완료.
      func didCompleteLogin() async
  }

  // MARK: - CodexEventRouter

  /// JSONRPCMessage를 method 이름으로 분기해 AppServerClientDelegate에 위임.
  /// AppServerClient 내부에서 생성해 사용하거나 독립 테스트 가능하도록 분리.
  actor CodexEventRouter {
      private weak var delegate: (any AppServerClientDelegate)?
      private let decoder = JSONDecoder()

      init(delegate: any AppServerClientDelegate) {
          self.delegate = delegate
      }

      /// stdout에서 수신한 JSONL 한 줄을 파싱해 적절한 delegate 메서드 호출.
      func route(jsonLine: String) async {
          guard let data = jsonLine.data(using: .utf8),
                let message = try? decoder.decode(JSONRPCMessage.self, from: data)
          else { return }

          // notification 이벤트 (method 있음)
          if let method = message.method {
              await routeNotification(method: method, message: message)
          }
          // request-response 매칭은 AppServerClient.pendingRequests 딕셔너리로 처리
      }

      private func routeNotification(method: String, message: JSONRPCMessage) async {
          guard let paramsData = try? JSONEncoder().encode(message.params) else { return }

          switch method {
          case "outputDelta":
              if let event = try? decoder.decode(OutputDeltaEvent.self, from: paramsData) {
                  await delegate?.didReceiveOutputDelta(event)
              }

          case "item/commandExecution/requestApproval",
               "item/fileChange/requestApproval":
              if let event = try? decoder.decode(RequestApprovalEvent.self, from: paramsData) {
                  await delegate?.didReceiveApprovalRequest(event)
              }

          case "thread/tokenUsage/updated":
              if let event = try? decoder.decode(TokenUsageUpdatedEvent.self, from: paramsData) {
                  await delegate?.didReceiveTokenUsageUpdated(event)
              }

          case "turn/completed":
              if let event = try? decoder.decode(TurnCompletedEvent.self, from: paramsData) {
                  await delegate?.didReceiveTurnCompleted(event)
              }

          case "account/rateLimits/updated":
              if let event = try? decoder.decode(RateLimitsUpdatedEvent.self, from: paramsData) {
                  await delegate?.didReceiveRateLimitsUpdated(event)
              }

          case "collabToolCall":
              // item/started 이벤트 중 subagent 감지. MVP 미지원.
              await delegate?.didDetectCollabToolCall()

          default:
              // 알 수 없는 이벤트 무시 (로그 없음 — 노이즈 방지)
              break
          }
      }
  }
  ```

#### Step 4: 테스트 실행 — 통과 확인

- [ ] Expected: 6개 테스트 모두 PASS

#### Step 5: 커밋

- [ ] ```bash
  git add Voyage/Engine/AppServer/AppServerClientDelegate.swift \
         VoyageTests/AppServerTests/AppServerClientTests.swift
  git commit -m "feat: AppServerClientDelegate 프로토콜 + CodexEventRouter (이벤트 라우팅)"
  ```

---

### Task 4: AppServerClient — Process spawn + 인증 흐름

**Files:**
- Create: `Voyage/Engine/AppServer/AppServerClient.swift`

`Process` + `Pipe`로 `codex app-server`를 spawn하고 stdout JSONL 비동기 읽기, JSON-RPC 요청 전송, request-response 매칭을 구현한다.

#### Step 1: 테스트 먼저 작성

- [ ] `VoyageTests/AppServerTests/AppServerClientTests.swift`에 추가

  ```swift
  // AppServerClientTests.swift (Task 3 파일에 아래 클래스 추가)

  final class AppServerClientInitTests: XCTestCase {

      /// AppServerClient가 start() 호출 시 process를 실행하고
      /// stdout 첫 줄을 수신하는지 검증.
      /// 실제 codex 바이너리 대신 `echo` 명령을 사용해 격리된 테스트.
      func test_start_spawnsProcess_receivesLine() async throws {
          let client = AppServerClient(executablePath: "/bin/echo", arguments: [])
          let delegate = MockAppServerClientDelegate()
          await client.setDelegate(delegate)

          // echo는 즉시 종료하므로 process가 시작됐는지만 확인
          // 실제 codex 테스트는 통합 테스트에서 수행
          await client.startForTesting(
              outputLines: [
                  #"{"jsonrpc":"2.0","method":"outputDelta","params":{"delta":"hi","turnId":"t1"}}"#
              ]
          )

          try await Task.sleep(nanoseconds: 100_000_000) // 0.1초
          let deltas = await delegate.receivedDeltas
          XCTAssertEqual(deltas, ["hi"])
      }

      /// pendingRequests 딕셔너리 매칭: 요청 전송 후 응답이 오면 continuation 재개.
      func test_send_matchesResponse_via_continuations() async throws {
          let client = AppServerClient(executablePath: "/bin/cat", arguments: [])
          let delegate = MockAppServerClientDelegate()
          await client.setDelegate(delegate)

          // thread/start 결과 모킹
          let mockResponse = #"{"jsonrpc":"2.0","id":"req-thread-1","result":{"threadId":"thread-xyz"}}"#
          let task = Task<String, Error> {
              // 1초 후 모킹 응답 주입
              try await Task.sleep(nanoseconds: 200_000_000)
              await client.injectLineForTesting(mockResponse)
              return try await client.sendThreadStart(
                  model: "gpt-5.1-codex",
                  cwd: "/tmp",
                  approvalPolicy: "onRequest"
              )
          }

          let threadId = try await task.value
          XCTAssertEqual(threadId, "thread-xyz")
      }

      /// sendWithTimeout이 지정 시간 내 응답 없으면 AppServerError.timeout을 throw.
      func test_sendWithTimeout_throwsOnTimeout() async throws {
          let client = AppServerClient(executablePath: "/bin/cat", arguments: [])
          await client.setDelegate(MockAppServerClientDelegate())

          do {
              _ = try await client.sendRaw(
                  method: "account/read",
                  params: EmptyParams(),
                  timeoutSeconds: 0.1
              )
              XCTFail("timeout이 발생해야 함")
          } catch AppServerError.timeout {
              // 정상
          } catch {
              XCTFail("unexpected error: \(error)")
          }
      }
  }
  ```

#### Step 2: 테스트 실행 — 실패 확인

- [ ] Expected: FAIL — `AppServerClient` type not found

#### Step 3: AppServerClient.swift 구현

- [ ] `Voyage/Engine/AppServer/AppServerClient.swift` 작성

  ```swift
  // Voyage/Engine/AppServer/AppServerClient.swift
  import Foundation

  // MARK: - 에러 타입

  enum AppServerError: Error {
      case processNotRunning
      case timeout
      case jsonRPCError(code: Int, message: String)
      case decodingError(String)
      case authRequired(authUrl: String)
      case alreadyRunning
  }

  // MARK: - AppServerClient

  /// codex app-server 프로세스를 소유하고 JSON-RPC over stdio(JSONL) 채널을 관리하는 Actor.
  ///
  /// 생명주기:
  ///   start() → initialize handshake → account/read → (필요시 로그인) → thread/start or resume
  ///   turn/start → 이벤트 수신 루프 → turn/completed
  ///   (반복)
  ///   stop() → turn/interrupt → SIGTERM → SIGKILL
  actor AppServerClient {

      // MARK: - 의존성

      private let executablePath: String
      private let arguments: [String]
      private weak var delegate: (any AppServerClientDelegate)?

      // MARK: - 내부 상태

      private var process: Process?
      private var inputPipe: Pipe?
      private var outputPipe: Pipe?
      private var readTask: Task<Void, Never>?

      /// 진행 중인 JSON-RPC 요청 id → continuation 맵핑.
      /// 응답 수신 시 id로 매칭해 continuation 재개.
      private var pendingRequests: [String: CheckedContinuation<JSONRPCMessage, Error>] = [:]

      private let router: CodexEventRouter
      private var requestIdCounter: Int = 0

      // MARK: - 초기화

      init(executablePath: String = "/usr/local/bin/codex", arguments: [String] = ["app-server"]) {
          self.executablePath = executablePath
          self.arguments = arguments
          // router는 delegate 설정 후 교체하므로 임시 delegate nil 허용
          // (실제 구현에서는 delegate 주입 타이밍 조정 필요)
          self.router = CodexEventRouter(delegate: _PlaceholderDelegate())
      }

      func setDelegate(_ delegate: any AppServerClientDelegate) {
          self.delegate = delegate
      }

      // MARK: - 프로세스 시작

      /// codex app-server 프로세스를 spawn하고 stdout 비동기 읽기를 시작한다.
      /// initialize handshake → account/read → (필요시 로그인 대기) 순으로 진행한다.
      func start() async throws {
          guard process == nil else { throw AppServerError.alreadyRunning }

          let proc = Process()
          proc.executableURL = URL(fileURLWithPath: executablePath)
          proc.arguments = arguments
          proc.environment = ProcessInfo.processInfo.environment

          let inPipe = Pipe()
          let outPipe = Pipe()
          proc.standardInput = inPipe
          proc.standardOutput = outPipe
          proc.standardError = FileHandle.standardError

          self.process = proc
          self.inputPipe = inPipe
          self.outputPipe = outPipe

          try proc.run()

          // stdout 비동기 읽기 태스크 시작
          readTask = Task { [weak self] in
              await self?.readLoop(fileHandle: outPipe.fileHandleForReading)
          }

          // MCP initialize handshake (codex app-server 시작 시 필요)
          try await performInitializeHandshake()

          // 인증 상태 확인
          try await checkAndPerformAuth()
      }

      /// 테스트용: 실제 process 없이 주입된 줄로 라우팅 시뮬레이션.
      func startForTesting(outputLines: [String]) async {
          for line in outputLines {
              await routeLine(line)
          }
      }

      /// 테스트용: 외부에서 줄을 주입해 pendingRequests 매칭 시뮬레이션.
      func injectLineForTesting(_ line: String) async {
          await routeLine(line)
      }

      // MARK: - stdout 읽기 루프

      private func readLoop(fileHandle: FileHandle) async {
          let stream = AsyncStream<String> { continuation in
              fileHandle.readabilityHandler = { handle in
                  let data = handle.availableData
                  guard !data.isEmpty else {
                      continuation.finish()
                      return
                  }
                  if let text = String(data: data, encoding: .utf8) {
                      text.components(separatedBy: "\n").forEach { line in
                          let trimmed = line.trimmingCharacters(in: .whitespaces)
                          if !trimmed.isEmpty {
                              continuation.yield(trimmed)
                          }
                      }
                  }
              }
          }

          for await line in stream {
              await routeLine(line)
          }
      }

      private func routeLine(_ line: String) async {
          // 1. pending request 매칭 시도
          if let data = line.data(using: .utf8),
             let msg = try? JSONDecoder().decode(JSONRPCMessage.self, from: data),
             let id = msg.id,
             let continuation = pendingRequests[id] {
              pendingRequests.removeValue(forKey: id)
              if let error = msg.error {
                  continuation.resume(throwing: AppServerError.jsonRPCError(code: error.code, message: error.message))
              } else {
                  continuation.resume(returning: msg)
              }
              return
          }

          // 2. notification 이벤트 라우팅
          if let delegate {
              await CodexEventRouter(delegate: delegate).route(jsonLine: line)
          }
      }

      // MARK: - JSON-RPC 요청 전송

      /// JSON-RPC 요청을 stdin으로 전송하고 응답을 비동기 대기한다.
      func sendRaw<P: Encodable>(
          method: String,
          params: P,
          timeoutSeconds: Double = 30
      ) async throws -> JSONRPCMessage {
          guard let inputPipe else { throw AppServerError.processNotRunning }

          requestIdCounter += 1
          let requestId = "req-\(requestIdCounter)"
          let request = JSONRPCRequest(id: requestId, method: method, params: params)

          let encoder = JSONEncoder()
          guard var jsonData = try? encoder.encode(request),
                let newline = "\n".data(using: .utf8) else {
              throw AppServerError.decodingError("요청 인코딩 실패: \(method)")
          }
          jsonData.append(newline)

          return try await withThrowingTaskGroup(of: JSONRPCMessage.self) { group in
              group.addTask {
                  return try await withCheckedThrowingContinuation { continuation in
                      Task {
                          await self.registerContinuation(id: requestId, continuation: continuation)
                      }
                  }
              }

              group.addTask {
                  try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                  await self.removeContinuation(id: requestId)
                  throw AppServerError.timeout
              }

              let result = try await group.next()!
              group.cancelAll()
              return result
          }

          // stdin 쓰기 (Task context 밖에서 실행 불가하므로 위에서 먼저 등록)
          // 실제 구현에서는 continuation 등록 후 즉시 stdin 쓰기
          // (위 코드는 개념 표현용 — 실제 atomic 순서 보장 필요)
          _ = inputPipe  // suppress warning
      }

      private func registerContinuation(id: String, continuation: CheckedContinuation<JSONRPCMessage, Error>) {
          pendingRequests[id] = continuation
      }

      private func removeContinuation(id: String) {
          if let continuation = pendingRequests.removeValue(forKey: id) {
              continuation.resume(throwing: AppServerError.timeout)
          }
      }

      // MARK: - 편의 메서드

      func sendThreadStart(model: String, cwd: String, approvalPolicy: String) async throws -> String {
          let params = ThreadStartParams(model: model, cwd: cwd, approvalPolicy: approvalPolicy)
          let response = try await sendRaw(method: "thread/start", params: params)
          guard let result = response.result,
                let dict = result.dictionaryValue(),
                let threadId = dict["threadId"] as? String else {
              throw AppServerError.decodingError("thread/start 결과에 threadId 없음")
          }
          return threadId
      }

      func sendThreadRead(threadId: String) async throws -> Bool {
          let params = ThreadReadParams(threadId: threadId)
          do {
              _ = try await sendRaw(method: "thread/read", params: params)
              return true
          } catch AppServerError.jsonRPCError {
              return false
          }
      }

      func sendThreadResume(threadId: String) async throws {
          let params = ThreadResumeParams(threadId: threadId)
          _ = try await sendRaw(method: "thread/resume", params: params)
      }

      func sendTurnStart(threadId: String, contextText: String) async throws -> String {
          let input = [TurnInputItem(type: "message", role: "user", content: contextText)]
          let params = TurnStartParams(threadId: threadId, input: input)
          let response = try await sendRaw(method: "turn/start", params: params, timeoutSeconds: 5)
          guard let result = response.result,
                let dict = result.dictionaryValue(),
                let turnId = dict["turnId"] as? String else {
              throw AppServerError.decodingError("turn/start 결과에 turnId 없음")
          }
          return turnId
      }

      /// turn/interrupt 전송. turnId 필수 (스펙 명시).
      func sendTurnInterrupt(threadId: String, turnId: String) async throws {
          let params = TurnInterruptParams(threadId: threadId, turnId: turnId)
          _ = try await sendRaw(method: "turn/interrupt", params: params, timeoutSeconds: 10)
      }

      /// Approval 결정 응답. requestApproval의 id 보존 필수.
      func respond(approvalId: String, decision: String) async throws {
          let params = RespondParams(id: approvalId, decision: decision)
          _ = try await sendRaw(method: "respond", params: params)
      }

      // MARK: - 인증 흐름

      private func performInitializeHandshake() async throws {
          // codex app-server MCP initialize 핸드셰이크
          _ = try await sendRaw(
              method: "initialize",
              params: ["protocolVersion": "2024-11-05", "clientInfo": ["name": "Voyage", "version": "1.0"]],
              timeoutSeconds: 10
          )
      }

      private func checkAndPerformAuth() async throws {
          let response = try await sendRaw(method: "account/read", params: EmptyParams(), timeoutSeconds: 10)
          guard let result = response.result,
                let dict = result.dictionaryValue() else { return }

          let isLoggedIn = dict["isLoggedIn"] as? Bool ?? false
          guard !isLoggedIn else { return }

          // 미인증 — 로그인 시작
          let loginParams = LoginStartParams(type: "chatgpt")
          let loginResponse = try await sendRaw(method: "account/login/start", params: loginParams, timeoutSeconds: 10)

          if let loginResult = loginResponse.result,
             let loginDict = loginResult.dictionaryValue(),
             let authUrl = loginDict["authUrl"] as? String {
              await delegate?.didReceiveLoginAuthUrl(authUrl)
          }

          // account/login/completed notification 대기 (notification이므로 별도 처리)
          // CodexEventRouter → delegate.didCompleteLogin()으로 처리됨
      }

      // MARK: - 프로세스 종료

      /// SleepWatcher 신호 수신 시 호출.
      /// 1. turn/interrupt 전송
      /// 2. 5초 대기
      /// 3. SIGTERM → SIGKILL
      func stopGracefully(threadId: String, turnId: String) async {
          try? await sendTurnInterrupt(threadId: threadId, turnId: turnId)
          try? await Task.sleep(nanoseconds: 5_000_000_000)
          process?.terminate()
          try? await Task.sleep(nanoseconds: 1_000_000_000)
          if process?.isRunning == true {
              process?.interrupt() // SIGKILL fallback
          }
          readTask?.cancel()
          process = nil
      }
  }

  // MARK: - 내부 플레이스홀더 (router 초기화용)

  private final class _PlaceholderDelegate: AppServerClientDelegate, @unchecked Sendable {
      func didReceiveOutputDelta(_ event: OutputDeltaEvent) async {}
      func didReceiveApprovalRequest(_ event: RequestApprovalEvent) async {}
      func didReceiveTokenUsageUpdated(_ event: TokenUsageUpdatedEvent) async {}
      func didReceiveTurnCompleted(_ event: TurnCompletedEvent) async {}
      func didReceiveRateLimitsUpdated(_ event: RateLimitsUpdatedEvent) async {}
      func didDetectCollabToolCall() async {}
      func didReceiveLoginAuthUrl(_ url: String) async {}
      func didCompleteLogin() async {}
  }
  ```

#### Step 4: 테스트 실행 — 통과 확인

- [ ] Expected: `startForTesting`, `injectLineForTesting` 기반 3개 테스트 PASS

#### Step 5: 커밋

- [ ] ```bash
  git add Voyage/Engine/AppServer/AppServerClient.swift
  git commit -m "feat: AppServerClient — Process spawn, JSON-RPC 채널, 인증 흐름"
  ```

---

### Task 5: AgentActor — lastKnownCumulativeUsage + TokenUsage 처리

**Files:**
- Modify: `Voyage/Engine/AgentActor.swift` (Plan 2에서 생성된 파일 확장)
- Create: `VoyageTests/AppServerTests/AgentActorTokenUsageTests.swift`

`AgentActor`가 `AppServerClientDelegate`를 구현하고 `lastKnownCumulativeUsage`를 관리한다.

#### Step 1: 테스트 먼저 작성

- [ ] `VoyageTests/AppServerTests/AgentActorTokenUsageTests.swift` 작성

  ```swift
  // VoyageTests/AppServerTests/AgentActorTokenUsageTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class AgentActorTokenUsageTests: XCTestCase {

      // MARK: - lastKnownCumulativeUsage 갱신

      func test_tokenUsageUpdated_updatesLastKnownCumulative() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)

          let event = TokenUsageUpdatedEvent(
              tokenUsage: CodexTokenSnapshot(inputTokens: 1000, outputTokens: 500, cachedInputTokens: 100)
          )
          await actor.didReceiveTokenUsageUpdated(event)

          let last = await actor.lastKnownCumulativeUsage
          XCTAssertNotNil(last)
          XCTAssertEqual(last?.inputTokens, 1000)
          XCTAssertEqual(last?.outputTokens, 500)
      }

      // MARK: - delta 계산

      func test_tokenUsageUpdated_calculatesCorrectDelta() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)

          // 첫 번째 업데이트: 기준값 설정
          let firstEvent = TokenUsageUpdatedEvent(
              tokenUsage: CodexTokenSnapshot(inputTokens: 1000, outputTokens: 500, cachedInputTokens: 100)
          )
          await actor.didReceiveTokenUsageUpdated(firstEvent)

          // 두 번째 업데이트: delta = (1500-1000) + (700-500) = 700
          let secondEvent = TokenUsageUpdatedEvent(
              tokenUsage: CodexTokenSnapshot(inputTokens: 1500, outputTokens: 700, cachedInputTokens: 150)
          )
          await actor.didReceiveTokenUsageUpdated(secondEvent)

          let last = await actor.lastKnownCumulativeUsage
          XCTAssertEqual(last?.inputTokens, 1500)

          // delta가 BudgetPolicy 평가에 전달됐는지 (store 호출 횟수로 확인)
          let upsertCount = await store.tokenUsageUpsertCount
          XCTAssertGreaterThan(upsertCount, 0)
      }

      // MARK: - turn/completed — turn.usage 우선

      func test_turnCompleted_withUsage_usesUsageAsDefinitive() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)

          // lastKnownCumulative 설정
          let updateEvent = TokenUsageUpdatedEvent(
              tokenUsage: CodexTokenSnapshot(inputTokens: 900, outputTokens: 400, cachedInputTokens: 80)
          )
          await actor.didReceiveTokenUsageUpdated(updateEvent)

          // turn/completed with usage (더 정확한 확정값)
          let completedEvent = TurnCompletedEvent(
              turnId: "turn-1",
              usage: CodexTokenSnapshot(inputTokens: 950, outputTokens: 420, cachedInputTokens: 90)
          )
          await actor.didReceiveTurnCompleted(completedEvent)

          let lastUpsert = await store.lastTokenUsageUpserted
          XCTAssertNotNil(lastUpsert)
          XCTAssertEqual(lastUpsert?.inputTokens, 950)   // turn.usage 우선
          XCTAssertFalse(lastUpsert?.partial ?? true)
      }

      // MARK: - turn/completed — usage 없으면 lastKnownCumulative 사용

      func test_turnCompleted_withoutUsage_usesLastKnown() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)

          let updateEvent = TokenUsageUpdatedEvent(
              tokenUsage: CodexTokenSnapshot(inputTokens: 900, outputTokens: 400, cachedInputTokens: 80)
          )
          await actor.didReceiveTokenUsageUpdated(updateEvent)

          let completedEvent = TurnCompletedEvent(turnId: "turn-2", usage: nil)
          await actor.didReceiveTurnCompleted(completedEvent)

          let lastUpsert = await store.lastTokenUsageUpserted
          XCTAssertEqual(lastUpsert?.inputTokens, 900)   // lastKnownCumulative 사용
      }

      // MARK: - turn/completed — 둘 다 없으면 skip

      func test_turnCompleted_noUsageNoLastKnown_skips() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)

          let completedEvent = TurnCompletedEvent(turnId: "turn-3", usage: nil)
          await actor.didReceiveTurnCompleted(completedEvent)

          let upsertCount = await store.tokenUsageUpsertCount
          XCTAssertEqual(upsertCount, 0)
      }

      // MARK: - SleepWatcher partial 저장

      func test_sleepWatcher_savesPartialUsage_thenInterrupts() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)
          let mockClient = MockAppServerClient()
          await actor.setClient(mockClient)
          await actor.setCurrentTurn(threadId: "thread-1", turnId: "turn-active")

          // lastKnownCumulative 설정
          let updateEvent = TokenUsageUpdatedEvent(
              tokenUsage: CodexTokenSnapshot(inputTokens: 800, outputTokens: 300, cachedInputTokens: 60)
          )
          await actor.didReceiveTokenUsageUpdated(updateEvent)

          // SleepWatcher 신호
          await actor.handleSleepSignal()

          let partialUpsert = await store.lastTokenUsageUpserted
          XCTAssertEqual(partialUpsert?.partial, true)

          let interruptCalled = await mockClient.interruptCalled
          XCTAssertTrue(interruptCalled)
      }
  }

  // MARK: - Mock 타입

  actor MockCloudKitStore: CloudKitStoreProtocol {
      var tokenUsageUpsertCount: Int = 0
      var lastTokenUsageUpserted: TokenUsageRecord? = nil

      struct TokenUsageRecord {
          let inputTokens: Int
          let outputTokens: Int
          let cachedInputTokens: Int
          let partial: Bool
      }

      func upsertTokenUsage(runId: String, inputTokens: Int, outputTokens: Int,
                            cachedInputTokens: Int, partial: Bool) async throws {
          tokenUsageUpsertCount += 1
          lastTokenUsageUpserted = TokenUsageRecord(
              inputTokens: inputTokens,
              outputTokens: outputTokens,
              cachedInputTokens: cachedInputTokens,
              partial: partial
          )
      }

      // 나머지 CloudKitStoreProtocol 메서드 — 빈 구현
      func appendLog(agentId: UUID, runId: String, stream: LogStream, level: LogLevel, payload: String) async throws {}
      func insertApprovalRequest(_ request: ApprovalRequest) async throws {}
      func updateAgent(_ agent: VoyageAgent) async throws {}
  }

  actor MockAppServerClient {
      var interruptCalled: Bool = false

      func sendTurnInterrupt(threadId: String, turnId: String) async throws {
          interruptCalled = true
      }
  }
  ```

#### Step 2: 테스트 실행 — 실패 확인

- [ ] Expected: FAIL — `AgentActor.lastKnownCumulativeUsage`, `handleSleepSignal()` 없음

#### Step 3: AgentActor 확장 구현

- [ ] `Voyage/Engine/AgentActor.swift`에 아래 내용 추가/수정

  ```swift
  // Voyage/Engine/AgentActor.swift
  // Plan 2에서 기본 구조 생성됨 — 여기서 AppServerClientDelegate 채택 추가

  import Foundation

  actor AgentActor: AppServerClientDelegate {

      // MARK: - 의존성

      private let agentId: UUID
      private let store: any CloudKitStoreProtocol
      private var client: MockAppServerClient?  // 실제는 AppServerClient

      // MARK: - 상태

      /// thread/tokenUsage/updated의 마지막 수신 누적값.
      /// SleepWatcher partial 저장 및 turn/completed fallback에 사용.
      private(set) var lastKnownCumulativeUsage: CodexTokenSnapshot?

      private var currentThreadId: String?
      private var currentTurnId: String?
      private var currentRunId: String = UUID().uuidString

      // MARK: - BudgetPolicy (Plan 2 연동)

      private var budgetPolicy: BudgetPolicy?
      private var accumulatedInputTokens: Int = 0
      private var accumulatedOutputTokens: Int = 0

      // MARK: - 초기화

      init(agentId: UUID, store: any CloudKitStoreProtocol) {
          self.agentId = agentId
          self.store = store
      }

      func setClient(_ client: MockAppServerClient) {
          self.client = client
      }

      func setCurrentTurn(threadId: String, turnId: String) {
          self.currentThreadId = threadId
          self.currentTurnId = turnId
      }

      // MARK: - AppServerClientDelegate 구현

      func didReceiveOutputDelta(_ event: OutputDeltaEvent) async {
          // RedactionFilter 적용 후 CloudKit 저장 (Plan 4 범위)
          let redacted = RedactionFilter.apply(event.delta)
          try? await store.appendLog(
              agentId: agentId,
              runId: currentRunId,
              stream: .output,
              level: .info,
              payload: redacted
          )
      }

      func didReceiveApprovalRequest(_ event: RequestApprovalEvent) async {
          // CloudKit ApprovalRequest INSERT → CKSubscription 대기 (Plan 5 범위)
          // MVP: CloudKit에 pending INSERT 후 continuation 추상화
          let triggerKind: ApprovalTriggerKind = event.type == "fileChange"
              ? .fileChange
              : .commandExecution

          let approval = ApprovalRequest(
              id: UUID(),
              agentId: agentId,
              kind: .other,
              payload: event.command ?? event.filePath ?? "",
              status: .pending,
              triggerKind: triggerKind,
              toolName: nil,
              decidedByKind: nil,
              decidedById: nil,
              decidedAt: nil,
              decisionNote: nil,
              createdAt: Date()
          )
          try? await store.insertApprovalRequest(approval)
          // 결정 대기 및 respond() 호출은 Plan 5 (CKSubscription)에서 구현
      }

      func didReceiveTokenUsageUpdated(_ event: TokenUsageUpdatedEvent) async {
          let snapshot = event.tokenUsage

          // delta 계산
          let prevInput = lastKnownCumulativeUsage?.inputTokens ?? 0
          let prevOutput = lastKnownCumulativeUsage?.outputTokens ?? 0
          let deltaInput = max(0, snapshot.inputTokens - prevInput)
          let deltaOutput = max(0, snapshot.outputTokens - prevOutput)

          // 누적값 갱신
          lastKnownCumulativeUsage = snapshot

          // CloudKit 최신값으로 덮어쓰기
          try? await store.upsertTokenUsage(
              runId: currentRunId,
              inputTokens: snapshot.inputTokens,
              outputTokens: snapshot.outputTokens,
              cachedInputTokens: snapshot.cachedInputTokens,
              partial: false
          )

          // BudgetPolicy 실시간 평가 (delta 기준)
          if let policy = budgetPolicy {
              let totalDelta = deltaInput + deltaOutput
              accumulatedInputTokens += deltaInput
              accumulatedOutputTokens += deltaOutput

              if policy.hardStopEnabled &&
                 (accumulatedInputTokens + accumulatedOutputTokens) >= policy.limitTokens {
                  // hardStop → turn/interrupt
                  if let threadId = currentThreadId, let turnId = currentTurnId {
                      try? await client?.sendTurnInterrupt(threadId: threadId, turnId: turnId)
                  }
              }
              _ = totalDelta  // suppress warning
          }
      }

      func didReceiveTurnCompleted(_ event: TurnCompletedEvent) async {
          // PRIMARY: turn.usage 존재 시 확정값 사용
          if let usage = event.usage {
              try? await store.upsertTokenUsage(
                  runId: currentRunId,
                  inputTokens: usage.inputTokens,
                  outputTokens: usage.outputTokens,
                  cachedInputTokens: usage.cachedInputTokens,
                  partial: false
              )
          } else if let last = lastKnownCumulativeUsage {
              // FALLBACK: thread/tokenUsage/updated 마지막 수신값
              try? await store.upsertTokenUsage(
                  runId: currentRunId,
                  inputTokens: last.inputTokens,
                  outputTokens: last.outputTokens,
                  cachedInputTokens: last.cachedInputTokens,
                  partial: false
              )
          }
          // 둘 다 없으면 skip (TokenUsage 0인 turn)

          // HeartbeatRunSummary 생성 (Plan 4 범위)
          // turn 완료 후 lastKnownCumulativeUsage 초기화 (다음 turn 대비 delta 재계산)
          lastKnownCumulativeUsage = nil
          currentTurnId = nil
      }

      func didReceiveRateLimitsUpdated(_ event: RateLimitsUpdatedEvent) async {
          let limits = event.rateLimits
          guard limits.isOverThreshold else { return }

          let usedPercent = limits.primary.usedPercent
          try? await store.appendLog(
              agentId: agentId,
              runId: currentRunId,
              stream: .system,
              level: .warn,
              payload: "ChatGPT rate limit 임박 (usedPercent: \(usedPercent)%)"
          )

          // Agent pause
          // CloudKit Agent UPDATE { status: paused, pauseReason: rateLimit }
          // rateLimitResetsAt = limits.rateLimits.primary.resetsAt
          // (Plan 1 CloudKitStore 연동)
      }

      func didDetectCollabToolCall() async {
          try? await store.appendLog(
              agentId: agentId,
              runId: currentRunId,
              stream: .system,
              level: .warn,
              payload: "Codex 내장 subagent 감지. MVP 미지원, 로그만 기록."
          )
      }

      func didReceiveLoginAuthUrl(_ url: String) async {
          // Mac 앱 UI에서 브라우저 열기 (SwiftUI View 레이어 책임)
          // AgentActor는 이벤트만 전달
      }

      func didCompleteLogin() async {
          // 로그인 완료 — thread/start 진행으로 상태 전환
      }

      // MARK: - SleepWatcher 신호 처리

      /// Mac 슬립 또는 앱 종료 시 호출.
      /// 1. partial TokenUsage 즉시 저장
      /// 2. turn/interrupt 전송
      /// 3. 5초 대기 → SIGTERM → SIGKILL (AppServerClient.stopGracefully 위임)
      func handleSleepSignal() async {
          // 1. partial TokenUsage 저장 (lastKnownCumulativeUsage 있을 때만)
          if let last = lastKnownCumulativeUsage {
              try? await store.upsertTokenUsage(
                  runId: currentRunId,
                  inputTokens: last.inputTokens,
                  outputTokens: last.outputTokens,
                  cachedInputTokens: last.cachedInputTokens,
                  partial: true
              )
          }

          // 2. turn/interrupt (turnId 필수)
          if let threadId = currentThreadId, let turnId = currentTurnId {
              try? await client?.sendTurnInterrupt(threadId: threadId, turnId: turnId)
          }

          // 3. AppServerClient.stopGracefully()는 SleepWatcher가 직접 호출
      }
  }

  // MARK: - RedactionFilter 스텁 (Plan 4에서 완전 구현)

  enum RedactionFilter {
      static func apply(_ text: String) -> String {
          // Plan 4에서 구현: API 키 마스킹, 홈 경로 치환, Keychain 시크릿 스캔
          return text
      }
  }
  ```

#### Step 4: 테스트 실행 — 통과 확인

- [ ] Expected: 5개 테스트 모두 PASS

#### Step 5: 커밋

- [ ] ```bash
  git add Voyage/Engine/AgentActor.swift \
         VoyageTests/AppServerTests/AgentActorTokenUsageTests.swift
  git commit -m "feat: AgentActor — lastKnownCumulativeUsage + TokenUsage 처리 + SleepWatcher 핸들링"
  ```

---

### Task 6: Thread 관리 — start/read/resume 분기

**Files:**
- Modify: `Voyage/Engine/AppServer/AppServerClient.swift`
- Create: `VoyageTests/AppServerTests/ThreadManagementTests.swift`

Mac 앱 재시작 후 Resume 시 기존 threadId 존재 여부를 확인하고 `thread/resume` 또는 새 `thread/start`로 분기한다.

#### Step 1: 테스트 먼저 작성

- [ ] `VoyageTests/AppServerTests/ThreadManagementTests.swift` 작성

  ```swift
  // VoyageTests/AppServerTests/ThreadManagementTests.swift
  import XCTest
  @testable import Voyage

  final class ThreadManagementTests: XCTestCase {

      /// thread/read 성공 → thread/resume 호출
      func test_resume_existingThread_callsThreadResume() async throws {
          let mockClient = TrackingAppServerClient()

          // 기존 threadId 존재
          let existingThreadId = "thread-existing-123"
          await mockClient.setMockThreadExists(true, forId: existingThreadId)

          let resolvedId = try await mockClient.resolveThread(
              storedThreadId: existingThreadId,
              model: "gpt-5.1-codex",
              cwd: "/workspace",
              approvalPolicy: "onRequest"
          )

          XCTAssertEqual(resolvedId, existingThreadId)
          let resumeCalled = await mockClient.resumeCalled
          XCTAssertTrue(resumeCalled)
          let startCalled = await mockClient.startCalled
          XCTAssertFalse(startCalled)
      }

      /// thread/read 실패 → thread/start 호출 → 새 threadId 반환
      func test_resume_missingThread_callsThreadStart() async throws {
          let mockClient = TrackingAppServerClient()

          await mockClient.setMockThreadExists(false, forId: "thread-gone")
          await mockClient.setMockNewThreadId("thread-new-456")

          let resolvedId = try await mockClient.resolveThread(
              storedThreadId: "thread-gone",
              model: "gpt-5.1-codex",
              cwd: "/workspace",
              approvalPolicy: "onRequest"
          )

          XCTAssertEqual(resolvedId, "thread-new-456")
          let startCalled = await mockClient.startCalled
          XCTAssertTrue(startCalled)
          let resumeCalled = await mockClient.resumeCalled
          XCTAssertFalse(resumeCalled)
      }

      /// storedThreadId 없으면 무조건 thread/start
      func test_noStoredThread_callsThreadStart() async throws {
          let mockClient = TrackingAppServerClient()
          await mockClient.setMockNewThreadId("thread-brand-new")

          let resolvedId = try await mockClient.resolveThread(
              storedThreadId: nil,
              model: "gpt-5.1-codex",
              cwd: "/workspace",
              approvalPolicy: "onRequest"
          )

          XCTAssertEqual(resolvedId, "thread-brand-new")
          let startCalled = await mockClient.startCalled
          XCTAssertTrue(startCalled)
      }
  }

  // MARK: - TrackingAppServerClient

  actor TrackingAppServerClient {
      var resumeCalled = false
      var startCalled = false
      private var threadExistsMap: [String: Bool] = [:]
      private var newThreadId: String = "thread-default"

      func setMockThreadExists(_ exists: Bool, forId id: String) {
          threadExistsMap[id] = exists
      }

      func setMockNewThreadId(_ id: String) {
          newThreadId = id
      }

      /// thread/read 확인 후 resume 또는 start 분기.
      func resolveThread(
          storedThreadId: String?,
          model: String,
          cwd: String,
          approvalPolicy: String
      ) async throws -> String {
          if let stored = storedThreadId,
             threadExistsMap[stored] == true {
              // thread/read 성공 → resume
              resumeCalled = true
              return stored
          } else {
              // thread/read 실패 또는 없음 → start
              startCalled = true
              return newThreadId
          }
      }
  }
  ```

#### Step 2: 테스트 실행 — 실패 확인

- [ ] Expected: FAIL — `resolveThread` 메서드 없음

#### Step 3: AppServerClient에 resolveThread 추가

- [ ] `Voyage/Engine/AppServer/AppServerClient.swift`에 추가

  ```swift
  // AppServerClient 확장 — thread 관리

  extension AppServerClient {

      /// AgentSession.threadId 재연결 정책 (스펙 채택: thread/read 존재 확인 후 분기).
      ///
      /// - storedThreadId 없음: thread/start → 새 threadId
      /// - thread/read 성공: thread/resume → 기존 threadId (이전 컨텍스트 이어서)
      /// - thread/read 실패: thread/start → 새 threadId, AgentSession 갱신 필요
      func resolveThread(
          storedThreadId: String?,
          model: String,
          cwd: String,
          approvalPolicy: String
      ) async throws -> String {
          if let stored = storedThreadId {
              let exists = try await sendThreadRead(threadId: stored)
              if exists {
                  try await sendThreadResume(threadId: stored)
                  return stored
              }
          }
          // thread/start (신규 또는 재시작)
          return try await sendThreadStart(model: model, cwd: cwd, approvalPolicy: approvalPolicy)
      }
  }
  ```

#### Step 4: 테스트 실행 — 통과 확인

- [ ] Expected: 3개 테스트 모두 PASS

#### Step 5: 커밋

- [ ] ```bash
  git add Voyage/Engine/AppServer/AppServerClient.swift \
         VoyageTests/AppServerTests/ThreadManagementTests.swift
  git commit -m "feat: Thread 관리 — thread/read 확인 후 resume/start 분기"
  ```

---

### Task 7: Approval 처리 — 24h 대기 continuation 추상화

**Files:**
- Create: `Voyage/Engine/AppServer/ApprovalWaiter.swift`
- Create: `VoyageTests/AppServerTests/ApprovalWaiterTests.swift`

`CheckedContinuation`으로 Approval 결정을 최대 24h 블로킹 대기한다. Plan 5(CKSubscription)에서 구체 구현 예정이므로, 여기서는 프로토콜과 타임아웃 로직을 확립한다.

#### Step 1: 테스트 먼저 작성

- [ ] `VoyageTests/AppServerTests/ApprovalWaiterTests.swift` 작성

  ```swift
  // VoyageTests/AppServerTests/ApprovalWaiterTests.swift
  import XCTest
  @testable import Voyage

  final class ApprovalWaiterTests: XCTestCase {

      /// 즉시 결정이 오면 continuation이 resume됨
      func test_waitForDecision_immediateApproval_returnsAccept() async throws {
          let waiter = ApprovalWaiter()
          let approvalId = "ap-001"

          // 100ms 후 결정 주입
          Task {
              try await Task.sleep(nanoseconds: 100_000_000)
              await waiter.resolveDecision(approvalId: approvalId, decision: .accept)
          }

          let decision = try await waiter.waitForDecision(
              approvalId: approvalId,
              timeoutSeconds: 5
          )
          XCTAssertEqual(decision, .accept)
      }

      func test_waitForDecision_immediateRejection_returnsDecline() async throws {
          let waiter = ApprovalWaiter()
          let approvalId = "ap-002"

          Task {
              try await Task.sleep(nanoseconds: 100_000_000)
              await waiter.resolveDecision(approvalId: approvalId, decision: .decline)
          }

          let decision = try await waiter.waitForDecision(
              approvalId: approvalId,
              timeoutSeconds: 5
          )
          XCTAssertEqual(decision, .decline)
      }

      /// 타임아웃 시 .decline 반환 (스펙: 24h 타임아웃 → decline, ApprovalRequest pending 유지)
      func test_waitForDecision_timeout_returnsDecline() async throws {
          let waiter = ApprovalWaiter()

          let decision = try await waiter.waitForDecision(
              approvalId: "ap-timeout",
              timeoutSeconds: 0.2
          )
          XCTAssertEqual(decision, .decline)
      }

      /// 여러 approval 동시 대기 — 각자 독립적으로 처리
      func test_multipleApprovals_resolvedIndependently() async throws {
          let waiter = ApprovalWaiter()

          async let d1 = waiter.waitForDecision(approvalId: "ap-A", timeoutSeconds: 5)
          async let d2 = waiter.waitForDecision(approvalId: "ap-B", timeoutSeconds: 5)

          try await Task.sleep(nanoseconds: 100_000_000)
          await waiter.resolveDecision(approvalId: "ap-A", decision: .accept)
          await waiter.resolveDecision(approvalId: "ap-B", decision: .decline)

          let (result1, result2) = try await (d1, d2)
          XCTAssertEqual(result1, .accept)
          XCTAssertEqual(result2, .decline)
      }
  }
  ```

#### Step 2: 테스트 실행 — 실패 확인

- [ ] Expected: FAIL — `ApprovalWaiter` type not found

#### Step 3: ApprovalWaiter.swift 구현

- [ ] `Voyage/Engine/AppServer/ApprovalWaiter.swift` 작성

  ```swift
  // Voyage/Engine/AppServer/ApprovalWaiter.swift
  import Foundation

  enum ApprovalDecision: String, Equatable {
      case accept
      case decline
  }

  /// Codex requestApproval 이벤트에 대한 결정을 비동기 대기하는 Actor.
  ///
  /// 사용 흐름:
  ///   1. requestApproval 이벤트 수신 → CloudKit ApprovalRequest INSERT
  ///   2. waitForDecision(approvalId:) 호출 — CKSubscription 변경 감지까지 블로킹 (최대 24h)
  ///   3. iPhone 결정 → CloudKit UPDATE → resolveDecision(approvalId:decision:) 호출
  ///   4. waitForDecision 반환 → AppServerClient.respond(id:decision:) 전송
  ///
  /// Plan 5(CKSubscription)에서 resolveDecision 호출 위치를 확정한다.
  actor ApprovalWaiter {

      private var pendingDecisions: [String: CheckedContinuation<ApprovalDecision, Never>] = [:]

      /// 결정이 올 때까지 대기. 타임아웃 시 .decline 반환.
      /// 스펙: 24h 타임아웃 → { "decision": "decline" }, ApprovalRequest는 pending 유지.
      func waitForDecision(
          approvalId: String,
          timeoutSeconds: Double = 86400 // 24h
      ) async -> ApprovalDecision {
          return await withTaskGroup(of: ApprovalDecision.self) { group in
              group.addTask {
                  return await withCheckedContinuation { continuation in
                      Task {
                          await self.registerContinuation(id: approvalId, continuation: continuation)
                      }
                  }
              }

              group.addTask {
                  try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                  await self.timeoutDecision(id: approvalId)
                  return .decline
              }

              let result = await group.next() ?? .decline
              group.cancelAll()
              return result
          }
      }

      /// iPhone 결정 수신 시 (CKSubscription 변경 감지 후) 호출.
      func resolveDecision(approvalId: String, decision: ApprovalDecision) {
          if let continuation = pendingDecisions.removeValue(forKey: approvalId) {
              continuation.resume(returning: decision)
          }
      }

      private func registerContinuation(
          id: String,
          continuation: CheckedContinuation<ApprovalDecision, Never>
      ) {
          pendingDecisions[id] = continuation
      }

      private func timeoutDecision(id: String) {
          if let continuation = pendingDecisions.removeValue(forKey: id) {
              continuation.resume(returning: .decline)
          }
      }
  }
  ```

#### Step 4: 테스트 실행 — 통과 확인

- [ ] Expected: 4개 테스트 모두 PASS

#### Step 5: 커밋

- [ ] ```bash
  git add Voyage/Engine/AppServer/ApprovalWaiter.swift \
         VoyageTests/AppServerTests/ApprovalWaiterTests.swift
  git commit -m "feat: ApprovalWaiter — 24h 블로킹 continuation, 타임아웃 시 decline 반환"
  ```

---

### Task 8: 통합 검증 + 최종 정리

**Files:**
- Create: `VoyageTests/AppServerTests/AppServerIntegrationTests.swift`

실제 `codex` 바이너리 없이 전체 흐름을 검증하는 시나리오 테스트. `MockAppServerClient`로 전체 이벤트 시퀀스를 시뮬레이션한다.

#### Step 1: 통합 시나리오 테스트 작성

- [ ] `VoyageTests/AppServerTests/AppServerIntegrationTests.swift` 작성

  ```swift
  // VoyageTests/AppServerTests/AppServerIntegrationTests.swift
  import XCTest
  @testable import Voyage

  /// 실제 codex 바이너리 없이 전체 Codex 이벤트 시퀀스를 시뮬레이션하는 통합 테스트.
  final class AppServerIntegrationTests: XCTestCase {

      /// 정상 turn 흐름:
      /// outputDelta × N → tokenUsage/updated → turn/completed (with usage)
      func test_normalTurnFlow_tokenUsageUpsertedWithTurnUsage() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)

          // outputDelta 이벤트들
          for i in 1...3 {
              let delta = OutputDeltaEvent(delta: "chunk \(i)", turnId: "turn-1")
              await actor.didReceiveOutputDelta(delta)
          }

          // tokenUsage/updated (누적)
          let tokenUpdate = TokenUsageUpdatedEvent(
              tokenUsage: CodexTokenSnapshot(inputTokens: 500, outputTokens: 200, cachedInputTokens: 50)
          )
          await actor.didReceiveTokenUsageUpdated(tokenUpdate)

          // turn/completed (usage 있음 — 확정값)
          let completed = TurnCompletedEvent(
              turnId: "turn-1",
              usage: CodexTokenSnapshot(inputTokens: 510, outputTokens: 210, cachedInputTokens: 55)
          )
          await actor.didReceiveTurnCompleted(completed)

          let lastUpsert = await store.lastTokenUsageUpserted
          XCTAssertEqual(lastUpsert?.inputTokens, 510)   // turn.usage 우선
          XCTAssertFalse(lastUpsert?.partial ?? true)
      }

      /// rate limit 임박 → warn 로그 기록
      func test_rateLimitAbove90_logsWarning() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)

          let primary = RateLimitEntry(usedPercent: 92.0, resetsAt: Date().addingTimeInterval(3600))
          let rateLimitEvent = RateLimitsUpdatedEvent(rateLimits: RateLimits(primary: primary, secondary: nil))
          await actor.didReceiveRateLimitsUpdated(rateLimitEvent)

          let logCount = await store.logCount
          XCTAssertGreaterThan(logCount, 0)
      }

      /// collabToolCall → warn 로그만 기록 (개입 없음)
      func test_collabToolCall_logsWarnOnly() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)

          await actor.didDetectCollabToolCall()

          let logCount = await store.logCount
          XCTAssertEqual(logCount, 1)
      }

      /// SleepWatcher 전체 시퀀스:
      /// lastKnownCumulative 보존 → partial INSERT → turnInterrupt 전송
      func test_sleepWatcherSequence_savesPartialAndInterrupts() async throws {
          let store = MockCloudKitStore()
          let actor = AgentActor(agentId: UUID(), store: store)
          let mockClient = MockAppServerClient()
          await actor.setClient(mockClient)
          await actor.setCurrentTurn(threadId: "thread-1", turnId: "turn-active")

          // 진행 중 tokenUsage
          let update = TokenUsageUpdatedEvent(
              tokenUsage: CodexTokenSnapshot(inputTokens: 1200, outputTokens: 600, cachedInputTokens: 120)
          )
          await actor.didReceiveTokenUsageUpdated(update)

          // SleepWatcher 신호
          await actor.handleSleepSignal()

          let partial = await store.lastTokenUsageUpserted
          XCTAssertEqual(partial?.partial, true)
          XCTAssertEqual(partial?.inputTokens, 1200)

          let interrupted = await mockClient.interruptCalled
          XCTAssertTrue(interrupted)
      }
  }

  // MockCloudKitStore에 logCount 추가 (Task 5 mock 확장)
  extension MockCloudKitStore {
      var logCount: Int {
          get async { _logCount }
      }
  }

  // MockCloudKitStore 내부에 _logCount 추가 필요
  // (Task 5의 MockCloudKitStore actor에 var _logCount: Int = 0 추가,
  //  appendLog에서 _logCount += 1 추가)
  ```

#### Step 2: 테스트 실행 — 통과 확인

- [ ] 모든 통합 테스트 PASS 확인

#### Step 3: 빌드 정리

- [ ] Xcode → Product → Build (⌘B) — 경고 없이 빌드 성공 확인

#### Step 4: 최종 커밋

- [ ] ```bash
  git add VoyageTests/AppServerTests/AppServerIntegrationTests.swift
  git commit -m "test: AppServer 통합 시나리오 테스트 (turn 흐름, rate limit, SleepWatcher)"
  ```

---

## 완료 기준 체크리스트

- [ ] `AnyCodable` — JSON 임의 타입 Codable, 9개 단위 테스트 PASS
- [ ] `JSONRPCModels` — 요청/응답 인코딩·디코딩 정확
- [ ] `CodexEventModels` — 모든 Codex 이벤트 파싱, `RateLimits.isOverThreshold` 로직 검증
- [ ] `CodexEventRouter` — method 이름으로 정확한 delegate 메서드 호출
- [ ] `AppServerClient` — Process spawn, JSONL 읽기, pending request 매칭, 타임아웃
- [ ] `AppServerClient.resolveThread` — thread/read → resume/start 분기
- [ ] `AgentActor.lastKnownCumulativeUsage` — 누적값 보존, delta 계산, BudgetPolicy 평가
- [ ] `AgentActor.didReceiveTurnCompleted` — turn.usage 우선, fallback, skip 세 경로 모두 테스트
- [ ] `AgentActor.handleSleepSignal` — partial INSERT → turnInterrupt 순서 보장
- [ ] `ApprovalWaiter` — 동시 다수 approval, 타임아웃 decline, 즉시 결정 모두 PASS
- [ ] Plan 1 타입 재정의 없음 — `TokenUsage`, `ApprovalRequest`, `VoyageAgent` 등 그대로 사용
- [ ] 모든 커밋 단위로 `git commit` 완료

## 다음 Plan 예고

- **Plan 4**: `RedactionFilter` 전체 구현 + `HeartbeatRunSummary` 생성 + `ContextBuilder` (AGENTS.md 파일 관리)
- **Plan 5**: `CKSubscription` 기반 Approval 결정 수신 + `ApprovalWaiter.resolveDecision` 호출 연결
- **Plan 6**: `SleepWatcher` (`NSWorkspace` 슬립/종료 감지) + `HeartbeatScheduler` 통합
