# Voyage Mac App — Plan 1: Xcode 프로젝트 셋업 + CloudKit 스키마

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** macOS SwiftUI 앱 프로젝트를 생성하고 CloudKit Private DB에 Voyage의 10개 엔티티 스키마(데이터 모델 + CKRecord 변환)와 `CloudKitStore` 영속성 계층을 구현한다.

**Architecture:** 도메인 엔티티는 순수 Swift `struct`로 정의하고, `CKRecord` 변환은 각 모델의 extension에서 처리한다. `CloudKitStoreProtocol`로 영속성 계층을 캡슐화해 상위 레이어와 분리한다. `WriteQueue` actor가 CloudKit 쓰기 실패 시 최대 100건을 인-메모리에 보관하고 재시도한다.

**Tech Stack:** Swift 5.10, SwiftUI, CloudKit (iCloud Private DB), XCTest

---

## 파일 구조

```
~/git/voyage/                          ← 새 Xcode 프로젝트 루트
├── Voyage.xcodeproj/
├── Voyage/
│   ├── VoyageApp.swift
│   ├── ContentView.swift              # 임시 placeholder
│   ├── Voyage.entitlements
│   ├── Models/
│   │   ├── Enums.swift                # 공유 열거형 전체
│   │   ├── VoyageProject.swift
│   │   ├── VoyageAgent.swift
│   │   ├── BudgetPolicy.swift
│   │   ├── BudgetIncident.swift
│   │   ├── VoyageTask.swift           # 'Task'는 Swift 내장 타입과 충돌 → VoyageTask
│   │   ├── ApprovalRequest.swift
│   │   ├── ActivityLog.swift
│   │   ├── TokenUsage.swift
│   │   ├── AgentSession.swift
│   │   └── AgentInstructionsBundle.swift
│   └── Persistence/
│       ├── CloudKitStoreProtocol.swift
│       ├── CloudKitStore.swift
│       └── WriteQueue.swift
└── VoyageTests/
    ├── ModelTests/
    │   ├── VoyageProjectTests.swift
    │   ├── VoyageAgentTests.swift
    │   ├── BudgetPolicyTests.swift
    │   ├── BudgetIncidentTests.swift
    │   ├── VoyageTaskTests.swift
    │   ├── ApprovalRequestTests.swift
    │   ├── ActivityLogTests.swift
    │   ├── TokenUsageTests.swift
    │   ├── AgentSessionTests.swift
    │   └── AgentInstructionsBundleTests.swift
    └── PersistenceTests/
        └── WriteQueueTests.swift
```

---

### Task 1: Xcode 프로젝트 생성 + CloudKit Entitlement 설정

> 이 태스크는 Xcode GUI에서 수동으로 진행한다. 커맨드라인으로 대체 불가.

**Files:**
- Create: `~/git/voyage/Voyage.xcodeproj/`
- Create: `~/git/voyage/Voyage/Voyage.entitlements`

- [ ] **Step 1: Xcode에서 새 프로젝트 생성**

  Xcode → File → New → Project → macOS → App
  - Product Name: `Voyage`
  - Team: 개인 Apple Developer 계정
  - Organization Identifier: `ai.voyage` (또는 본인 식별자)
  - Bundle Identifier: `ai.voyage.Voyage`
  - Interface: SwiftUI
  - Language: Swift
  - Storage: None (CloudKit은 수동 설정)
  - Include Tests: ✅ 체크
  - Save to: `~/git/voyage/`

- [ ] **Step 2: iCloud + CloudKit capability 추가**

  Xcode → 프로젝트 타겟 → Signing & Capabilities → + Capability → iCloud
  - Services: ✅ CloudKit 체크
  - Containers: + 버튼 → `iCloud.ai.voyage` 추가 (Bundle ID 기반 자동 생성됨)

  Entitlements 파일(`Voyage.entitlements`)이 자동 생성된다. 내용 확인:

  ```xml
  <?xml version="1.0" encoding="UTF-8"?>
  <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
  <plist version="1.0">
  <dict>
      <key>com.apple.developer.icloud-container-identifiers</key>
      <array>
          <string>iCloud.ai.voyage</string>
      </array>
      <key>com.apple.developer.icloud-services</key>
      <array>
          <string>CloudKit</string>
      </array>
  </dict>
  </plist>
  ```

- [ ] **Step 3: 폴더 구조 생성**

  Xcode → 프로젝트 내비게이터에서 `Voyage` 그룹 하위에:
  - `Models` 그룹 추가
  - `Persistence` 그룹 추가
  - `VoyageTests` 타겟 하위에 `ModelTests`, `PersistenceTests` 그룹 추가

- [ ] **Step 4: git 초기화 및 초기 커밋**

  ```bash
  cd ~/git/voyage
  git init
  echo ".DS_Store\n*.xcuserstate\nxcuserdata/\n.build/" > .gitignore
  git add .
  git commit -m "feat: Xcode 프로젝트 생성 + CloudKit entitlement 설정"
  ```

---

### Task 2: 공유 열거형 정의 (Enums.swift)

**Files:**
- Create: `Voyage/Models/Enums.swift`
- Test: `VoyageTests/ModelTests/` (이 태스크에서는 열거형 자체 테스트 없음 — rawValue 사용 검증은 각 모델 테스트에서)

- [ ] **Step 1: Enums.swift 작성**

  ```swift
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
  ```

- [ ] **Step 2: 빌드 확인**

  Xcode → Product → Build (⌘B)
  Expected: Build Succeeded (에러 없음)

- [ ] **Step 3: 커밋**

  ```bash
  git add Voyage/Models/Enums.swift
  git commit -m "feat: 공유 열거형 정의 (LLMKind, AgentStatus, TaskStatus 등)"
  ```

---

### Task 3: VoyageProject 모델 + CKRecord 변환

**Files:**
- Create: `Voyage/Models/VoyageProject.swift`
- Create: `VoyageTests/ModelTests/VoyageProjectTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/ModelTests/VoyageProjectTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class VoyageProjectTests: XCTestCase {

      func test_toCKRecord_containsAllFields() {
          let id = UUID()
          let now = Date()
          let project = VoyageProject(
              id: id,
              name: "테스트 프로젝트",
              goal: "AI 에이전트 오케스트레이션",
              stack: "Swift, CloudKit",
              context: "1인 개발자 툴",
              createdAt: now
          )
          let record = project.toCKRecord()

          XCTAssertEqual(record.recordType, "Project")
          XCTAssertEqual(record["id"] as? String, id.uuidString)
          XCTAssertEqual(record["name"] as? String, "테스트 프로젝트")
          XCTAssertEqual(record["goal"] as? String, "AI 에이전트 오케스트레이션")
          XCTAssertEqual(record["stack"] as? String, "Swift, CloudKit")
          XCTAssertEqual(record["context"] as? String, "1인 개발자 툴")
          XCTAssertEqual(record["createdAt"] as? Date, now)
      }

      func test_initFromCKRecord_roundTrip() {
          let id = UUID()
          let now = Date()
          let original = VoyageProject(
              id: id, name: "왕복 테스트", goal: "목표", stack: "스택", context: "맥락", createdAt: now
          )
          let record = original.toCKRecord()
          let restored = VoyageProject(record: record)

          XCTAssertNotNil(restored)
          XCTAssertEqual(restored?.id, id)
          XCTAssertEqual(restored?.name, "왕복 테스트")
          XCTAssertEqual(restored?.goal, "목표")
          XCTAssertEqual(restored?.stack, "스택")
          XCTAssertEqual(restored?.context, "맥락")
          XCTAssertEqual(restored?.createdAt, now)
      }

      func test_initFromCKRecord_missingField_returnsNil() {
          let record = CKRecord(recordType: "Project",
                                recordID: CKRecord.ID(recordName: UUID().uuidString))
          // name 필드 없음
          record["id"] = UUID().uuidString
          XCTAssertNil(VoyageProject(record: record))
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Xcode → Product → Test (⌘U) 또는 해당 테스트 파일만 실행
  Expected: FAIL — "VoyageProject" type not found

- [ ] **Step 3: VoyageProject.swift 구현**

  ```swift
  // Voyage/Models/VoyageProject.swift
  import CloudKit

  struct VoyageProject {
      let id: UUID
      var name: String
      var goal: String
      var stack: String
      var context: String
      let createdAt: Date
  }

  extension VoyageProject {
      static let recordType = "Project"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let name = record["name"] as? String,
              let goal = record["goal"] as? String,
              let stack = record["stack"] as? String,
              let context = record["context"] as? String,
              let createdAt = record["createdAt"] as? Date
          else { return nil }

          self.id = id
          self.name = name
          self.goal = goal
          self.stack = stack
          self.context = context
          self.createdAt = createdAt
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: VoyageProject.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["name"] = name
          record["goal"] = goal
          record["stack"] = stack
          record["context"] = context
          record["createdAt"] = createdAt
          return record
      }
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 3개 테스트 모두 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Models/VoyageProject.swift VoyageTests/ModelTests/VoyageProjectTests.swift
  git commit -m "feat: VoyageProject 모델 + CKRecord 변환"
  ```

---

### Task 4: VoyageAgent 모델 + CKRecord 변환

**Files:**
- Create: `Voyage/Models/VoyageAgent.swift`
- Create: `VoyageTests/ModelTests/VoyageAgentTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/ModelTests/VoyageAgentTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class VoyageAgentTests: XCTestCase {

      func test_toCKRecord_codexAgent_containsAllFields() {
          let id = UUID()
          let projectId = UUID()
          let agent = VoyageAgent(
              id: id,
              projectId: projectId,
              name: "코덱스 에이전트",
              llmKind: .codex,
              heartbeatInterval: 3600,
              status: .active,
              pauseReason: nil,
              reportsTo: nil,
              authKind: nil,
              lastHeartbeatAt: nil
          )
          let record = agent.toCKRecord()

          XCTAssertEqual(record.recordType, "Agent")
          XCTAssertEqual(record["id"] as? String, id.uuidString)
          XCTAssertEqual(record["projectId"] as? String, projectId.uuidString)
          XCTAssertEqual(record["name"] as? String, "코덱스 에이전트")
          XCTAssertEqual(record["llmKind"] as? String, "codex")
          XCTAssertEqual(record["heartbeatInterval"] as? Int, 3600)
          XCTAssertEqual(record["status"] as? String, "active")
          XCTAssertNil(record["pauseReason"])
          XCTAssertNil(record["reportsTo"])
          XCTAssertNil(record["authKind"])
          XCTAssertNil(record["lastHeartbeatAt"])
      }

      func test_toCKRecord_geminiAgent_authKindPresent() {
          let agent = VoyageAgent(
              id: UUID(), projectId: UUID(), name: "제미나이",
              llmKind: .gemini, heartbeatInterval: 1800,
              status: .paused, pauseReason: .rateLimit,
              reportsTo: nil, authKind: .oauth, lastHeartbeatAt: Date()
          )
          let record = agent.toCKRecord()

          XCTAssertEqual(record["llmKind"] as? String, "gemini")
          XCTAssertEqual(record["status"] as? String, "paused")
          XCTAssertEqual(record["pauseReason"] as? String, "rateLimit")
          XCTAssertEqual(record["authKind"] as? String, "oauth")
          XCTAssertNotNil(record["lastHeartbeatAt"])
      }

      func test_initFromCKRecord_roundTrip_withOptionals() {
          let id = UUID()
          let reportsToId = UUID()
          let now = Date()
          let original = VoyageAgent(
              id: id, projectId: UUID(), name: "에이전트",
              llmKind: .gemini, heartbeatInterval: 900,
              status: .stopped, pauseReason: .budget,
              reportsTo: reportsToId, authKind: .vertexAI, lastHeartbeatAt: now
          )
          let restored = VoyageAgent(record: original.toCKRecord())

          XCTAssertNotNil(restored)
          XCTAssertEqual(restored?.id, id)
          XCTAssertEqual(restored?.llmKind, .gemini)
          XCTAssertEqual(restored?.pauseReason, .budget)
          XCTAssertEqual(restored?.reportsTo, reportsToId)
          XCTAssertEqual(restored?.authKind, .vertexAI)
          XCTAssertEqual(restored?.lastHeartbeatAt, now)
      }

      func test_initFromCKRecord_invalidLLMKind_returnsNil() {
          let record = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString))
          record["id"] = UUID().uuidString
          record["projectId"] = UUID().uuidString
          record["name"] = "에이전트"
          record["llmKind"] = "unknown_llm"   // 잘못된 값
          record["heartbeatInterval"] = 3600
          record["status"] = "active"
          XCTAssertNil(VoyageAgent(record: record))
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "VoyageAgent" type not found

- [ ] **Step 3: VoyageAgent.swift 구현**

  ```swift
  // Voyage/Models/VoyageAgent.swift
  import CloudKit

  struct VoyageAgent {
      let id: UUID
      var projectId: UUID
      var name: String
      var llmKind: LLMKind
      var heartbeatInterval: Int      // 초 단위
      var status: AgentStatus
      var pauseReason: PauseReason?
      var reportsTo: UUID?
      var authKind: AuthKind?         // Gemini 전용. Codex는 nil
      var lastHeartbeatAt: Date?
  }

  extension VoyageAgent {
      static let recordType = "Agent"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let projectIdString = record["projectId"] as? String,
              let projectId = UUID(uuidString: projectIdString),
              let name = record["name"] as? String,
              let llmKindRaw = record["llmKind"] as? String,
              let llmKind = LLMKind(rawValue: llmKindRaw),
              let heartbeatInterval = record["heartbeatInterval"] as? Int,
              let statusRaw = record["status"] as? String,
              let status = AgentStatus(rawValue: statusRaw)
          else { return nil }

          self.id = id
          self.projectId = projectId
          self.name = name
          self.llmKind = llmKind
          self.heartbeatInterval = heartbeatInterval
          self.status = status
          self.pauseReason = (record["pauseReason"] as? String).flatMap(PauseReason.init(rawValue:))
          self.reportsTo = (record["reportsTo"] as? String).flatMap(UUID.init(uuidString:))
          self.authKind = (record["authKind"] as? String).flatMap(AuthKind.init(rawValue:))
          self.lastHeartbeatAt = record["lastHeartbeatAt"] as? Date
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: VoyageAgent.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["projectId"] = projectId.uuidString
          record["name"] = name
          record["llmKind"] = llmKind.rawValue
          record["heartbeatInterval"] = heartbeatInterval
          record["status"] = status.rawValue
          record["pauseReason"] = pauseReason?.rawValue
          record["reportsTo"] = reportsTo?.uuidString
          record["authKind"] = authKind?.rawValue
          record["lastHeartbeatAt"] = lastHeartbeatAt
          return record
      }
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 4개 테스트 모두 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Models/VoyageAgent.swift VoyageTests/ModelTests/VoyageAgentTests.swift
  git commit -m "feat: VoyageAgent 모델 + CKRecord 변환"
  ```

---

### Task 5: BudgetPolicy + BudgetIncident 모델

**Files:**
- Create: `Voyage/Models/BudgetPolicy.swift`
- Create: `Voyage/Models/BudgetIncident.swift`
- Create: `VoyageTests/ModelTests/BudgetPolicyTests.swift`
- Create: `VoyageTests/ModelTests/BudgetIncidentTests.swift`

- [ ] **Step 1: BudgetPolicyTests 작성**

  ```swift
  // VoyageTests/ModelTests/BudgetPolicyTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class BudgetPolicyTests: XCTestCase {

      func test_toCKRecord_allFields() {
          let id = UUID()
          let agentId = UUID()
          let policy = BudgetPolicy(
              id: id, agentId: agentId,
              windowKind: .monthly, limitTokens: 1_000_000,
              warnPercent: 75, hardStopEnabled: true,
              maxTokensPerRun: 50_000
          )
          let record = policy.toCKRecord()

          XCTAssertEqual(record.recordType, "BudgetPolicy")
          XCTAssertEqual(record["id"] as? String, id.uuidString)
          XCTAssertEqual(record["agentId"] as? String, agentId.uuidString)
          XCTAssertEqual(record["windowKind"] as? String, "monthly")
          XCTAssertEqual(record["limitTokens"] as? Int, 1_000_000)
          XCTAssertEqual(record["warnPercent"] as? Int, 75)
          XCTAssertEqual(record["hardStopEnabled"] as? Int, 1)   // CKRecord은 Bool을 Int로 저장
          XCTAssertEqual(record["maxTokensPerRun"] as? Int, 50_000)
      }

      func test_toCKRecord_nilMaxTokensPerRun() {
          let policy = BudgetPolicy(
              id: UUID(), agentId: UUID(),
              windowKind: .lifetime, limitTokens: 500_000,
              warnPercent: 80, hardStopEnabled: false,
              maxTokensPerRun: nil
          )
          let record = policy.toCKRecord()
          XCTAssertNil(record["maxTokensPerRun"])
      }

      func test_roundTrip() {
          let original = BudgetPolicy(
              id: UUID(), agentId: UUID(),
              windowKind: .monthly, limitTokens: 200_000,
              warnPercent: 75, hardStopEnabled: true,
              maxTokensPerRun: 10_000
          )
          let restored = BudgetPolicy(record: original.toCKRecord())
          XCTAssertNotNil(restored)
          XCTAssertEqual(restored?.windowKind, .monthly)
          XCTAssertEqual(restored?.limitTokens, 200_000)
          XCTAssertEqual(restored?.hardStopEnabled, true)
          XCTAssertEqual(restored?.maxTokensPerRun, 10_000)
      }
  }
  ```

- [ ] **Step 2: BudgetIncidentTests 작성**

  ```swift
  // VoyageTests/ModelTests/BudgetIncidentTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class BudgetIncidentTests: XCTestCase {

      func test_toCKRecord_allFields() {
          let id = UUID()
          let agentId = UUID()
          let policyId = UUID()
          let approvalId = UUID()
          let now = Date()
          let incident = BudgetIncident(
              id: id, agentId: agentId, policyId: policyId,
              thresholdKind: .hardStop, triggeredAt: now,
              resolvedAt: nil, linkedApprovalId: approvalId
          )
          let record = incident.toCKRecord()

          XCTAssertEqual(record.recordType, "BudgetIncident")
          XCTAssertEqual(record["thresholdKind"] as? String, "hard_stop")
          XCTAssertEqual(record["linkedApprovalId"] as? String, approvalId.uuidString)
          XCTAssertNil(record["resolvedAt"])
      }

      func test_roundTrip_withResolvedAt() {
          let now = Date()
          let original = BudgetIncident(
              id: UUID(), agentId: UUID(), policyId: UUID(),
              thresholdKind: .warn, triggeredAt: now,
              resolvedAt: now, linkedApprovalId: nil
          )
          let restored = BudgetIncident(record: original.toCKRecord())
          XCTAssertNotNil(restored)
          XCTAssertEqual(restored?.thresholdKind, .warn)
          XCTAssertEqual(restored?.resolvedAt, now)
          XCTAssertNil(restored?.linkedApprovalId)
      }
  }
  ```

- [ ] **Step 3: 테스트 실행 — 실패 확인**

  Expected: FAIL — type not found

- [ ] **Step 4: BudgetPolicy.swift 구현**

  ```swift
  // Voyage/Models/BudgetPolicy.swift
  import CloudKit

  struct BudgetPolicy {
      let id: UUID
      var agentId: UUID
      var windowKind: BudgetWindowKind
      var limitTokens: Int
      var warnPercent: Int              // 기본값 75
      var hardStopEnabled: Bool
      var maxTokensPerRun: Int?         // Gemini 전용. nil이면 미설정
  }

  extension BudgetPolicy {
      static let recordType = "BudgetPolicy"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let agentIdString = record["agentId"] as? String,
              let agentId = UUID(uuidString: agentIdString),
              let windowKindRaw = record["windowKind"] as? String,
              let windowKind = BudgetWindowKind(rawValue: windowKindRaw),
              let limitTokens = record["limitTokens"] as? Int,
              let warnPercent = record["warnPercent"] as? Int,
              let hardStopInt = record["hardStopEnabled"] as? Int
          else { return nil }

          self.id = id
          self.agentId = agentId
          self.windowKind = windowKind
          self.limitTokens = limitTokens
          self.warnPercent = warnPercent
          self.hardStopEnabled = hardStopInt != 0
          self.maxTokensPerRun = record["maxTokensPerRun"] as? Int
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: BudgetPolicy.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["agentId"] = agentId.uuidString
          record["windowKind"] = windowKind.rawValue
          record["limitTokens"] = limitTokens
          record["warnPercent"] = warnPercent
          record["hardStopEnabled"] = hardStopEnabled ? 1 : 0
          record["maxTokensPerRun"] = maxTokensPerRun
          return record
      }
  }
  ```

- [ ] **Step 5: BudgetIncident.swift 구현**

  ```swift
  // Voyage/Models/BudgetIncident.swift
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
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let agentIdString = record["agentId"] as? String,
              let agentId = UUID(uuidString: agentIdString),
              let policyIdString = record["policyId"] as? String,
              let policyId = UUID(uuidString: policyIdString),
              let thresholdRaw = record["thresholdKind"] as? String,
              let thresholdKind = BudgetThresholdKind(rawValue: thresholdRaw),
              let triggeredAt = record["triggeredAt"] as? Date
          else { return nil }

          self.id = id
          self.agentId = agentId
          self.policyId = policyId
          self.thresholdKind = thresholdKind
          self.triggeredAt = triggeredAt
          self.resolvedAt = record["resolvedAt"] as? Date
          self.linkedApprovalId = (record["linkedApprovalId"] as? String).flatMap(UUID.init(uuidString:))
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: BudgetIncident.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["agentId"] = agentId.uuidString
          record["policyId"] = policyId.uuidString
          record["thresholdKind"] = thresholdKind.rawValue
          record["triggeredAt"] = triggeredAt
          record["resolvedAt"] = resolvedAt
          record["linkedApprovalId"] = linkedApprovalId?.uuidString
          return record
      }
  }
  ```

- [ ] **Step 6: 테스트 실행 — 통과 확인**

  Expected: 5개 테스트 모두 PASS

- [ ] **Step 7: 커밋**

  ```bash
  git add Voyage/Models/BudgetPolicy.swift Voyage/Models/BudgetIncident.swift \
          VoyageTests/ModelTests/BudgetPolicyTests.swift VoyageTests/ModelTests/BudgetIncidentTests.swift
  git commit -m "feat: BudgetPolicy + BudgetIncident 모델"
  ```

---

### Task 6: VoyageTask + ApprovalRequest 모델

**Files:**
- Create: `Voyage/Models/VoyageTask.swift`
- Create: `Voyage/Models/ApprovalRequest.swift`
- Create: `VoyageTests/ModelTests/VoyageTaskTests.swift`
- Create: `VoyageTests/ModelTests/ApprovalRequestTests.swift`

- [ ] **Step 1: VoyageTaskTests 작성**

  ```swift
  // VoyageTests/ModelTests/VoyageTaskTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class VoyageTaskTests: XCTestCase {

      func test_toCKRecord_allFields() {
          let id = UUID()
          let projectId = UUID()
          let agentId = UUID()
          let parentId = UUID()
          let now = Date()
          let task = VoyageTask(
              id: id, projectId: projectId,
              assignedAgentId: agentId,
              title: "기능 구현",
              status: .inProgress, priority: .high,
              executionRunId: "run-001",
              executionLockedAt: now,
              requestDepth: 2,
              parentId: parentId,
              startedAt: now, completedAt: nil
          )
          let record = task.toCKRecord()

          XCTAssertEqual(record.recordType, "Task")
          XCTAssertEqual(record["status"] as? String, "in_progress")
          XCTAssertEqual(record["priority"] as? String, "high")
          XCTAssertEqual(record["requestDepth"] as? Int, 2)
          XCTAssertEqual(record["executionRunId"] as? String, "run-001")
          XCTAssertEqual(record["parentId"] as? String, parentId.uuidString)
          XCTAssertNil(record["completedAt"])
      }

      func test_roundTrip_minimalFields() {
          let original = VoyageTask(
              id: UUID(), projectId: UUID(),
              assignedAgentId: nil, title: "미할당 태스크",
              status: .backlog, priority: .normal,
              executionRunId: nil, executionLockedAt: nil,
              requestDepth: 0, parentId: nil,
              startedAt: nil, completedAt: nil
          )
          let restored = VoyageTask(record: original.toCKRecord())
          XCTAssertNotNil(restored)
          XCTAssertNil(restored?.assignedAgentId)
          XCTAssertEqual(restored?.status, .backlog)
          XCTAssertEqual(restored?.requestDepth, 0)
      }
  }
  ```

- [ ] **Step 2: ApprovalRequestTests 작성**

  ```swift
  // VoyageTests/ModelTests/ApprovalRequestTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class ApprovalRequestTests: XCTestCase {

      func test_toCKRecord_pendingCodexRequest() {
          let id = UUID()
          let agentId = UUID()
          let now = Date()
          let request = ApprovalRequest(
              id: id, agentId: agentId,
              kind: .shell,
              payload: #"{"command":"rm -rf /tmp/test"}"#,
              status: .pending,
              triggerKind: .commandExecution,
              toolName: nil,
              decidedByKind: nil, decidedById: nil,
              decidedAt: nil, decisionNote: nil,
              createdAt: now
          )
          let record = request.toCKRecord()

          XCTAssertEqual(record.recordType, "ApprovalRequest")
          XCTAssertEqual(record["kind"] as? String, "shell")
          XCTAssertEqual(record["status"] as? String, "pending")
          XCTAssertEqual(record["triggerKind"] as? String, "commandExecution")
          XCTAssertNil(record["toolName"])
          XCTAssertNil(record["decidedByKind"])
      }

      func test_toCKRecord_approvedGeminiRequest() {
          let now = Date()
          let request = ApprovalRequest(
              id: UUID(), agentId: UUID(),
              kind: .fileWrite,
              payload: #"{"path":"/tmp/output.txt"}"#,
              status: .approved,
              triggerKind: .hook,
              toolName: "write_file",
              decidedByKind: .user, decidedById: "user-123",
              decidedAt: now, decisionNote: "승인",
              createdAt: now
          )
          let record = request.toCKRecord()

          XCTAssertEqual(record["kind"] as? String, "file_write")
          XCTAssertEqual(record["status"] as? String, "approved")
          XCTAssertEqual(record["triggerKind"] as? String, "hook")
          XCTAssertEqual(record["toolName"] as? String, "write_file")
          XCTAssertEqual(record["decidedByKind"] as? String, "user")
      }

      func test_roundTrip() {
          let now = Date()
          let original = ApprovalRequest(
              id: UUID(), agentId: UUID(),
              kind: .hire, payload: "{}",
              status: .rejected, triggerKind: .fileChange,
              toolName: nil,
              decidedByKind: .agent, decidedById: "agent-456",
              decidedAt: now, decisionNote: "거절 사유",
              createdAt: now
          )
          let restored = ApprovalRequest(record: original.toCKRecord())
          XCTAssertNotNil(restored)
          XCTAssertEqual(restored?.kind, .hire)
          XCTAssertEqual(restored?.status, .rejected)
          XCTAssertEqual(restored?.decidedByKind, .agent)
          XCTAssertEqual(restored?.decisionNote, "거절 사유")
      }
  }
  ```

- [ ] **Step 3: 테스트 실행 — 실패 확인**

  Expected: FAIL — types not found

- [ ] **Step 4: VoyageTask.swift 구현**

  ```swift
  // Voyage/Models/VoyageTask.swift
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
      var requestDepth: Int           // 에이전트 중첩 깊이. 루트 태스크 = 0
      var parentId: UUID?
      var startedAt: Date?
      var completedAt: Date?
  }

  extension VoyageTask {
      static let recordType = "Task"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let projectIdString = record["projectId"] as? String,
              let projectId = UUID(uuidString: projectIdString),
              let title = record["title"] as? String,
              let statusRaw = record["status"] as? String,
              let status = TaskStatus(rawValue: statusRaw),
              let priorityRaw = record["priority"] as? String,
              let priority = TaskPriority(rawValue: priorityRaw),
              let requestDepth = record["requestDepth"] as? Int
          else { return nil }

          self.id = id
          self.projectId = projectId
          self.assignedAgentId = (record["assignedAgentId"] as? String).flatMap(UUID.init(uuidString:))
          self.title = title
          self.status = status
          self.priority = priority
          self.executionRunId = record["executionRunId"] as? String
          self.executionLockedAt = record["executionLockedAt"] as? Date
          self.requestDepth = requestDepth
          self.parentId = (record["parentId"] as? String).flatMap(UUID.init(uuidString:))
          self.startedAt = record["startedAt"] as? Date
          self.completedAt = record["completedAt"] as? Date
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: VoyageTask.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["projectId"] = projectId.uuidString
          record["assignedAgentId"] = assignedAgentId?.uuidString
          record["title"] = title
          record["status"] = status.rawValue
          record["priority"] = priority.rawValue
          record["executionRunId"] = executionRunId
          record["executionLockedAt"] = executionLockedAt
          record["requestDepth"] = requestDepth
          record["parentId"] = parentId?.uuidString
          record["startedAt"] = startedAt
          record["completedAt"] = completedAt
          return record
      }
  }
  ```

- [ ] **Step 5: ApprovalRequest.swift 구현**

  ```swift
  // Voyage/Models/ApprovalRequest.swift
  import CloudKit

  struct ApprovalRequest {
      let id: UUID
      var agentId: UUID
      var kind: ApprovalKind
      var payload: String             // JSON 직렬화된 원본 request
      var status: ApprovalStatus
      var triggerKind: ApprovalTriggerKind
      var toolName: String?           // Gemini hook 경유 시 원본 tool_name
      var decidedByKind: DecidedByKind?
      var decidedById: String?
      var decidedAt: Date?
      var decisionNote: String?
      let createdAt: Date
  }

  extension ApprovalRequest {
      static let recordType = "ApprovalRequest"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let agentIdString = record["agentId"] as? String,
              let agentId = UUID(uuidString: agentIdString),
              let kindRaw = record["kind"] as? String,
              let kind = ApprovalKind(rawValue: kindRaw),
              let payload = record["payload"] as? String,
              let statusRaw = record["status"] as? String,
              let status = ApprovalStatus(rawValue: statusRaw),
              let triggerRaw = record["triggerKind"] as? String,
              let triggerKind = ApprovalTriggerKind(rawValue: triggerRaw),
              let createdAt = record["createdAt"] as? Date
          else { return nil }

          self.id = id
          self.agentId = agentId
          self.kind = kind
          self.payload = payload
          self.status = status
          self.triggerKind = triggerKind
          self.toolName = record["toolName"] as? String
          self.decidedByKind = (record["decidedByKind"] as? String).flatMap(DecidedByKind.init(rawValue:))
          self.decidedById = record["decidedById"] as? String
          self.decidedAt = record["decidedAt"] as? Date
          self.decisionNote = record["decisionNote"] as? String
          self.createdAt = createdAt
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: ApprovalRequest.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["agentId"] = agentId.uuidString
          record["kind"] = kind.rawValue
          record["payload"] = payload
          record["status"] = status.rawValue
          record["triggerKind"] = triggerKind.rawValue
          record["toolName"] = toolName
          record["decidedByKind"] = decidedByKind?.rawValue
          record["decidedById"] = decidedById
          record["decidedAt"] = decidedAt
          record["decisionNote"] = decisionNote
          record["createdAt"] = createdAt
          return record
      }
  }
  ```

- [ ] **Step 6: 테스트 실행 — 통과 확인**

  Expected: 5개 테스트 모두 PASS

- [ ] **Step 7: 커밋**

  ```bash
  git add Voyage/Models/VoyageTask.swift Voyage/Models/ApprovalRequest.swift \
          VoyageTests/ModelTests/VoyageTaskTests.swift VoyageTests/ModelTests/ApprovalRequestTests.swift
  git commit -m "feat: VoyageTask + ApprovalRequest 모델"
  ```

---

### Task 7: ActivityLog + TokenUsage + AgentSession + AgentInstructionsBundle 모델

**Files:**
- Create: `Voyage/Models/ActivityLog.swift`
- Create: `Voyage/Models/TokenUsage.swift`
- Create: `Voyage/Models/AgentSession.swift`
- Create: `Voyage/Models/AgentInstructionsBundle.swift`
- Create: `VoyageTests/ModelTests/ActivityLogTests.swift`
- Create: `VoyageTests/ModelTests/TokenUsageTests.swift`
- Create: `VoyageTests/ModelTests/AgentSessionTests.swift`
- Create: `VoyageTests/ModelTests/AgentInstructionsBundleTests.swift`

- [ ] **Step 1: ActivityLogTests 작성**

  ```swift
  // VoyageTests/ModelTests/ActivityLogTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class ActivityLogTests: XCTestCase {

      func test_toCKRecord_allFields() {
          let id = UUID()
          let agentId = UUID()
          let now = Date()
          let log = ActivityLog(
              id: id, agentId: agentId, runId: "run-abc",
              stream: .output, level: .warn,
              redactedPayload: "API_KEY=***", summary: "마지막 500자",
              createdAt: now
          )
          let record = log.toCKRecord()

          XCTAssertEqual(record.recordType, "ActivityLog")
          XCTAssertEqual(record["stream"] as? String, "output")
          XCTAssertEqual(record["level"] as? String, "warn")
          XCTAssertEqual(record["redactedPayload"] as? String, "API_KEY=***")
          XCTAssertEqual(record["summary"] as? String, "마지막 500자")
      }

      func test_roundTrip_nilSummary() {
          let original = ActivityLog(
              id: UUID(), agentId: UUID(), runId: "run-xyz",
              stream: .system, level: .error,
              redactedPayload: "오류 메시지", summary: nil,
              createdAt: Date()
          )
          let restored = ActivityLog(record: original.toCKRecord())
          XCTAssertNotNil(restored)
          XCTAssertEqual(restored?.stream, .system)
          XCTAssertEqual(restored?.level, .error)
          XCTAssertNil(restored?.summary)
      }
  }
  ```

- [ ] **Step 2: TokenUsageTests 작성**

  ```swift
  // VoyageTests/ModelTests/TokenUsageTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class TokenUsageTests: XCTestCase {

      func test_toCKRecord_codexUsage() {
          let id = UUID()
          let now = Date()
          let usage = TokenUsage(
              id: id, agentId: UUID(), runId: "run-codex",
              provider: .codex,
              inputTokens: 800, outputTokens: 434, cachedInputTokens: 0,
              partial: false, recordedAt: now
          )
          let record = usage.toCKRecord()

          XCTAssertEqual(record.recordType, "TokenUsage")
          XCTAssertEqual(record["provider"] as? String, "codex")
          XCTAssertEqual(record["inputTokens"] as? Int, 800)
          XCTAssertEqual(record["outputTokens"] as? Int, 434)
          XCTAssertEqual(record["cachedInputTokens"] as? Int, 0)
          XCTAssertEqual(record["partial"] as? Int, 0)
      }

      func test_roundTrip_partialGemini() {
          let original = TokenUsage(
              id: UUID(), agentId: UUID(), runId: "run-gemini",
              provider: .gemini,
              inputTokens: 0, outputTokens: 0, cachedInputTokens: 0,
              partial: true, recordedAt: Date()
          )
          let restored = TokenUsage(record: original.toCKRecord())
          XCTAssertNotNil(restored)
          XCTAssertEqual(restored?.provider, .gemini)
          XCTAssertEqual(restored?.partial, true)
      }
  }
  ```

- [ ] **Step 3: AgentSessionTests 작성**

  ```swift
  // VoyageTests/ModelTests/AgentSessionTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class AgentSessionTests: XCTestCase {

      func test_toCKRecord_withRateLimitResetsAt() {
          let id = UUID()
          let agentId = UUID()
          let now = Date()
          let session = AgentSession(
              id: id, agentId: agentId,
              threadId: "thread-abc123",
              lastTurnAt: now, lastRunId: "run-001",
              rateLimitResetsAt: now
          )
          let record = session.toCKRecord()

          XCTAssertEqual(record.recordType, "AgentSession")
          XCTAssertEqual(record["threadId"] as? String, "thread-abc123")
          XCTAssertEqual(record["lastRunId"] as? String, "run-001")
          XCTAssertNotNil(record["rateLimitResetsAt"])
      }

      func test_roundTrip_nilRateLimitResetsAt() {
          let original = AgentSession(
              id: UUID(), agentId: UUID(),
              threadId: "thread-xyz",
              lastTurnAt: Date(), lastRunId: "run-002",
              rateLimitResetsAt: nil
          )
          let restored = AgentSession(record: original.toCKRecord())
          XCTAssertNotNil(restored)
          XCTAssertNil(restored?.rateLimitResetsAt)
      }
  }
  ```

- [ ] **Step 4: AgentInstructionsBundleTests 작성**

  ```swift
  // VoyageTests/ModelTests/AgentInstructionsBundleTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class AgentInstructionsBundleTests: XCTestCase {

      func test_toCKRecord_managedMode() {
          let bundle = AgentInstructionsBundle(
              id: UUID(), agentId: UUID(),
              mode: .managed, content: "에이전트 지시문 내용",
              filePath: "", updatedAt: Date()
          )
          let record = bundle.toCKRecord()

          XCTAssertEqual(record.recordType, "AgentInstructionsBundle")
          XCTAssertEqual(record["mode"] as? String, "managed")
          XCTAssertEqual(record["content"] as? String, "에이전트 지시문 내용")
      }

      func test_toCKRecord_externalMode() {
          let bundle = AgentInstructionsBundle(
              id: UUID(), agentId: UUID(),
              mode: .external, content: "",
              filePath: "/Users/user/project/AGENTS.md", updatedAt: Date()
          )
          let record = bundle.toCKRecord()
          XCTAssertEqual(record["mode"] as? String, "external")
          XCTAssertEqual(record["filePath"] as? String, "/Users/user/project/AGENTS.md")
      }

      func test_roundTrip() {
          let now = Date()
          let original = AgentInstructionsBundle(
              id: UUID(), agentId: UUID(),
              mode: .managed, content: "내용",
              filePath: "", updatedAt: now
          )
          let restored = AgentInstructionsBundle(record: original.toCKRecord())
          XCTAssertNotNil(restored)
          XCTAssertEqual(restored?.mode, .managed)
          XCTAssertEqual(restored?.updatedAt, now)
      }
  }
  ```

- [ ] **Step 5: 테스트 실행 — 실패 확인**

  Expected: FAIL — types not found

- [ ] **Step 6: ActivityLog.swift 구현**

  ```swift
  // Voyage/Models/ActivityLog.swift
  import CloudKit

  struct ActivityLog {
      let id: UUID
      var agentId: UUID
      var runId: String
      var stream: LogStream
      var level: LogLevel
      var redactedPayload: String      // Redaction 완료 후 저장
      var summary: String?             // HeartbeatRunSummary (turn 종료 시 마지막 500자)
      let createdAt: Date
  }

  extension ActivityLog {
      static let recordType = "ActivityLog"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let agentIdString = record["agentId"] as? String,
              let agentId = UUID(uuidString: agentIdString),
              let runId = record["runId"] as? String,
              let streamRaw = record["stream"] as? String,
              let stream = LogStream(rawValue: streamRaw),
              let levelRaw = record["level"] as? String,
              let level = LogLevel(rawValue: levelRaw),
              let redactedPayload = record["redactedPayload"] as? String,
              let createdAt = record["createdAt"] as? Date
          else { return nil }

          self.id = id
          self.agentId = agentId
          self.runId = runId
          self.stream = stream
          self.level = level
          self.redactedPayload = redactedPayload
          self.summary = record["summary"] as? String
          self.createdAt = createdAt
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: ActivityLog.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["agentId"] = agentId.uuidString
          record["runId"] = runId
          record["stream"] = stream.rawValue
          record["level"] = level.rawValue
          record["redactedPayload"] = redactedPayload
          record["summary"] = summary
          record["createdAt"] = createdAt
          return record
      }
  }
  ```

- [ ] **Step 7: TokenUsage.swift 구현**

  ```swift
  // Voyage/Models/TokenUsage.swift
  import CloudKit

  struct TokenUsage {
      let id: UUID
      var agentId: UUID
      var runId: String
      var provider: TokenProvider
      var inputTokens: Int
      var outputTokens: Int
      var cachedInputTokens: Int      // total_tokens - input_tokens - output_tokens (Gemini 역산)
      var partial: Bool               // true: 비정상 종료 부분 데이터
      var recordedAt: Date
  }

  extension TokenUsage {
      static let recordType = "TokenUsage"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let agentIdString = record["agentId"] as? String,
              let agentId = UUID(uuidString: agentIdString),
              let runId = record["runId"] as? String,
              let providerRaw = record["provider"] as? String,
              let provider = TokenProvider(rawValue: providerRaw),
              let inputTokens = record["inputTokens"] as? Int,
              let outputTokens = record["outputTokens"] as? Int,
              let cachedInputTokens = record["cachedInputTokens"] as? Int,
              let partialInt = record["partial"] as? Int,
              let recordedAt = record["recordedAt"] as? Date
          else { return nil }

          self.id = id
          self.agentId = agentId
          self.runId = runId
          self.provider = provider
          self.inputTokens = inputTokens
          self.outputTokens = outputTokens
          self.cachedInputTokens = cachedInputTokens
          self.partial = partialInt != 0
          self.recordedAt = recordedAt
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: TokenUsage.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["agentId"] = agentId.uuidString
          record["runId"] = runId
          record["provider"] = provider.rawValue
          record["inputTokens"] = inputTokens
          record["outputTokens"] = outputTokens
          record["cachedInputTokens"] = cachedInputTokens
          record["partial"] = partial ? 1 : 0
          record["recordedAt"] = recordedAt
          return record
      }
  }
  ```

- [ ] **Step 8: AgentSession.swift 구현**

  ```swift
  // Voyage/Models/AgentSession.swift
  import CloudKit

  struct AgentSession {
      let id: UUID
      var agentId: UUID
      var threadId: String            // Codex App Server thread ID
      var lastTurnAt: Date
      var lastRunId: String
      var rateLimitResetsAt: Date?    // account/rateLimits/updated 수신 시 저장
  }

  extension AgentSession {
      static let recordType = "AgentSession"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let agentIdString = record["agentId"] as? String,
              let agentId = UUID(uuidString: agentIdString),
              let threadId = record["threadId"] as? String,
              let lastTurnAt = record["lastTurnAt"] as? Date,
              let lastRunId = record["lastRunId"] as? String
          else { return nil }

          self.id = id
          self.agentId = agentId
          self.threadId = threadId
          self.lastTurnAt = lastTurnAt
          self.lastRunId = lastRunId
          self.rateLimitResetsAt = record["rateLimitResetsAt"] as? Date
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: AgentSession.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["agentId"] = agentId.uuidString
          record["threadId"] = threadId
          record["lastTurnAt"] = lastTurnAt
          record["lastRunId"] = lastRunId
          record["rateLimitResetsAt"] = rateLimitResetsAt
          return record
      }
  }
  ```

- [ ] **Step 9: AgentInstructionsBundle.swift 구현**

  ```swift
  // Voyage/Models/AgentInstructionsBundle.swift
  import CloudKit

  struct AgentInstructionsBundle {
      let id: UUID
      var agentId: UUID
      var mode: InstructionsBundleMode
      var content: String             // managed 모드: Mac 앱이 직접 관리하는 AGENTS.md 내용
      var filePath: String            // external 모드: 로컬 파일 경로 (FSEvents 감지)
      var updatedAt: Date
  }

  extension AgentInstructionsBundle {
      static let recordType = "AgentInstructionsBundle"

      init?(record: CKRecord) {
          guard
              let idString = record["id"] as? String,
              let id = UUID(uuidString: idString),
              let agentIdString = record["agentId"] as? String,
              let agentId = UUID(uuidString: agentIdString),
              let modeRaw = record["mode"] as? String,
              let mode = InstructionsBundleMode(rawValue: modeRaw),
              let content = record["content"] as? String,
              let filePath = record["filePath"] as? String,
              let updatedAt = record["updatedAt"] as? Date
          else { return nil }

          self.id = id
          self.agentId = agentId
          self.mode = mode
          self.content = content
          self.filePath = filePath
          self.updatedAt = updatedAt
      }

      func toCKRecord(existingRecord: CKRecord? = nil) -> CKRecord {
          let record = existingRecord ?? CKRecord(
              recordType: AgentInstructionsBundle.recordType,
              recordID: CKRecord.ID(recordName: id.uuidString)
          )
          record["id"] = id.uuidString
          record["agentId"] = agentId.uuidString
          record["mode"] = mode.rawValue
          record["content"] = content
          record["filePath"] = filePath
          record["updatedAt"] = updatedAt
          return record
      }
  }
  ```

- [ ] **Step 10: 테스트 실행 — 통과 확인**

  Expected: 8개 테스트 모두 PASS

- [ ] **Step 11: 커밋**

  ```bash
  git add Voyage/Models/ActivityLog.swift Voyage/Models/TokenUsage.swift \
          Voyage/Models/AgentSession.swift Voyage/Models/AgentInstructionsBundle.swift \
          VoyageTests/ModelTests/ActivityLogTests.swift \
          VoyageTests/ModelTests/TokenUsageTests.swift \
          VoyageTests/ModelTests/AgentSessionTests.swift \
          VoyageTests/ModelTests/AgentInstructionsBundleTests.swift
  git commit -m "feat: ActivityLog, TokenUsage, AgentSession, AgentInstructionsBundle 모델"
  ```

---

### Task 8: CloudKitStoreProtocol 정의

**Files:**
- Create: `Voyage/Persistence/CloudKitStoreProtocol.swift`

- [ ] **Step 1: CloudKitStoreProtocol.swift 작성**

  > 이 태스크는 프로토콜 정의다. 구현체는 Task 9에서 작성한다. 테스트는 구현체 완성 후 Task 9에서 한다.

  ```swift
  // Voyage/Persistence/CloudKitStoreProtocol.swift
  import Foundation

  protocol CloudKitStoreProtocol {
      // MARK: - Project
      func save(_ project: VoyageProject) async throws
      func fetchProject(id: UUID) async throws -> VoyageProject?
      func fetchAllProjects() async throws -> [VoyageProject]

      // MARK: - Agent
      func save(_ agent: VoyageAgent) async throws
      func fetchAgent(id: UUID) async throws -> VoyageAgent?
      func fetchAgents(projectId: UUID) async throws -> [VoyageAgent]
      func updateAgentStatus(id: UUID, status: AgentStatus, pauseReason: PauseReason?) async throws

      // MARK: - BudgetPolicy
      func save(_ policy: BudgetPolicy) async throws
      func fetchBudgetPolicy(agentId: UUID) async throws -> BudgetPolicy?

      // MARK: - BudgetIncident
      func insert(_ incident: BudgetIncident) async throws

      // MARK: - Task
      func save(_ task: VoyageTask) async throws
      func fetchTask(id: UUID) async throws -> VoyageTask?
      func fetchTasks(projectId: UUID) async throws -> [VoyageTask]

      // MARK: - ApprovalRequest
      func insertApprovalRequest(_ request: ApprovalRequest) async throws
      func updateApprovalRequest(
          id: UUID,
          status: ApprovalStatus,
          decidedByKind: DecidedByKind,
          decidedById: String?,
          decidedAt: Date,
          decisionNote: String?
      ) async throws
      func fetchPendingApprovalRequests(agentId: UUID) async throws -> [ApprovalRequest]

      // MARK: - ActivityLog
      func appendLog(_ log: ActivityLog) async throws
      func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog]

      // MARK: - TokenUsage
      func upsertTokenUsage(_ usage: TokenUsage) async throws

      // MARK: - AgentSession
      func save(_ session: AgentSession) async throws
      func fetchAgentSession(agentId: UUID) async throws -> AgentSession?

      // MARK: - AgentInstructionsBundle
      func save(_ bundle: AgentInstructionsBundle) async throws
      func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle?
  }
  ```

- [ ] **Step 2: 빌드 확인**

  Expected: Build Succeeded

- [ ] **Step 3: 커밋**

  ```bash
  git add Voyage/Persistence/CloudKitStoreProtocol.swift
  git commit -m "feat: CloudKitStoreProtocol 정의"
  ```

---

### Task 9: WriteQueue (쓰기 실패 인-메모리 큐)

**Files:**
- Create: `Voyage/Persistence/WriteQueue.swift`
- Create: `VoyageTests/PersistenceTests/WriteQueueTests.swift`

- [ ] **Step 1: WriteQueueTests 작성**

  ```swift
  // VoyageTests/PersistenceTests/WriteQueueTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class WriteQueueTests: XCTestCase {

      func test_enqueue_storesRecord() async {
          let queue = WriteQueue()
          let record = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString))

          await queue.enqueue(record)
          let count = await queue.count
          XCTAssertEqual(count, 1)
      }

      func test_drainAll_returnsAndClearsQueue() async {
          let queue = WriteQueue()
          let r1 = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString))
          let r2 = CKRecord(recordType: "Project", recordID: CKRecord.ID(recordName: UUID().uuidString))

          await queue.enqueue(r1)
          await queue.enqueue(r2)

          let drained = await queue.drainAll()
          XCTAssertEqual(drained.count, 2)

          let countAfter = await queue.count
          XCTAssertEqual(countAfter, 0)
      }

      func test_enqueue_overflow_dropsOldestRecord() async {
          let queue = WriteQueue()
          // maxSize=100 이므로 101개 삽입 시 첫 번째 레코드가 드롭됨
          let firstRecordName = UUID().uuidString
          let firstRecord = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: firstRecordName))
          await queue.enqueue(firstRecord)

          for _ in 0..<100 {
              let r = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString))
              await queue.enqueue(r)
          }

          let count = await queue.count
          XCTAssertEqual(count, 100)   // maxSize 유지

          let drained = await queue.drainAll()
          let recordNames = drained.map(\.recordID.recordName)
          XCTAssertFalse(recordNames.contains(firstRecordName), "첫 번째 레코드가 드롭되어야 함")
      }

      func test_enqueue_exactlyAtMaxSize_noOverflow() async {
          let queue = WriteQueue()
          for _ in 0..<100 {
              let r = CKRecord(recordType: "Agent", recordID: CKRecord.ID(recordName: UUID().uuidString))
              await queue.enqueue(r)
          }
          let count = await queue.count
          XCTAssertEqual(count, 100)
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — WriteQueue not found

- [ ] **Step 3: WriteQueue.swift 구현**

  ```swift
  // Voyage/Persistence/WriteQueue.swift
  import CloudKit

  actor WriteQueue {
      private var queue: [CKRecord] = []
      private let maxSize = 100

      func enqueue(_ record: CKRecord) {
          if queue.count >= maxSize {
              queue.removeFirst()   // 가장 오래된 레코드 드롭
          }
          queue.append(record)
      }

      func drainAll() -> [CKRecord] {
          let records = queue
          queue.removeAll()
          return records
      }

      var count: Int { queue.count }
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 4개 테스트 모두 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Persistence/WriteQueue.swift VoyageTests/PersistenceTests/WriteQueueTests.swift
  git commit -m "feat: WriteQueue — 쓰기 실패 시 인-메모리 재시도 큐 (최대 100건)"
  ```

---

### Task 10: CloudKitStore 구현

**Files:**
- Create: `Voyage/Persistence/CloudKitStore.swift`

> CloudKit 실제 네트워크 호출은 단위 테스트로 검증하지 않는다. 구조 검증은 컴파일 성공으로 확인하고, 실제 동작은 Plan 3 이후 통합 테스트(Debug 메뉴)에서 검증한다.

- [ ] **Step 1: CloudKitStore.swift 구현**

  ```swift
  // Voyage/Persistence/CloudKitStore.swift
  import CloudKit

  final class CloudKitStore: CloudKitStoreProtocol {
      private let container: CKContainer
      private var db: CKDatabase { container.privateCloudDatabase }
      private let writeQueue = WriteQueue()

      init(containerIdentifier: String = "iCloud.ai.voyage") {
          self.container = CKContainer(identifier: containerIdentifier)
      }

      // MARK: - Project

      func save(_ project: VoyageProject) async throws {
          try await saveRecord(project.toCKRecord())
      }

      func fetchProject(id: UUID) async throws -> VoyageProject? {
          let recordID = CKRecord.ID(recordName: id.uuidString)
          let record = try await db.record(for: recordID)
          return VoyageProject(record: record)
      }

      func fetchAllProjects() async throws -> [VoyageProject] {
          let query = CKQuery(recordType: VoyageProject.recordType, predicate: NSPredicate(value: true))
          return try await fetchAll(query: query, transform: VoyageProject.init(record:))
      }

      // MARK: - Agent

      func save(_ agent: VoyageAgent) async throws {
          try await saveRecord(agent.toCKRecord())
      }

      func fetchAgent(id: UUID) async throws -> VoyageAgent? {
          let record = try await db.record(for: CKRecord.ID(recordName: id.uuidString))
          return VoyageAgent(record: record)
      }

      func fetchAgents(projectId: UUID) async throws -> [VoyageAgent] {
          let predicate = NSPredicate(format: "projectId == %@", projectId.uuidString)
          let query = CKQuery(recordType: VoyageAgent.recordType, predicate: predicate)
          return try await fetchAll(query: query, transform: VoyageAgent.init(record:))
      }

      func updateAgentStatus(id: UUID, status: AgentStatus, pauseReason: PauseReason?) async throws {
          let recordID = CKRecord.ID(recordName: id.uuidString)
          let record = try await db.record(for: recordID)
          record["status"] = status.rawValue
          record["pauseReason"] = pauseReason?.rawValue
          try await saveRecord(record)
      }

      // MARK: - BudgetPolicy

      func save(_ policy: BudgetPolicy) async throws {
          try await saveRecord(policy.toCKRecord())
      }

      func fetchBudgetPolicy(agentId: UUID) async throws -> BudgetPolicy? {
          let predicate = NSPredicate(format: "agentId == %@", agentId.uuidString)
          let query = CKQuery(recordType: BudgetPolicy.recordType, predicate: predicate)
          let results = try await fetchAll(query: query, transform: BudgetPolicy.init(record:))
          return results.first
      }

      // MARK: - BudgetIncident

      func insert(_ incident: BudgetIncident) async throws {
          try await saveRecord(incident.toCKRecord())
      }

      // MARK: - Task

      func save(_ task: VoyageTask) async throws {
          try await saveRecord(task.toCKRecord())
      }

      func fetchTask(id: UUID) async throws -> VoyageTask? {
          let record = try await db.record(for: CKRecord.ID(recordName: id.uuidString))
          return VoyageTask(record: record)
      }

      func fetchTasks(projectId: UUID) async throws -> [VoyageTask] {
          let predicate = NSPredicate(format: "projectId == %@", projectId.uuidString)
          let query = CKQuery(recordType: VoyageTask.recordType, predicate: predicate)
          return try await fetchAll(query: query, transform: VoyageTask.init(record:))
      }

      // MARK: - ApprovalRequest

      func insertApprovalRequest(_ request: ApprovalRequest) async throws {
          try await saveRecord(request.toCKRecord())
      }

      func updateApprovalRequest(
          id: UUID,
          status: ApprovalStatus,
          decidedByKind: DecidedByKind,
          decidedById: String?,
          decidedAt: Date,
          decisionNote: String?
      ) async throws {
          let record = try await db.record(for: CKRecord.ID(recordName: id.uuidString))
          record["status"] = status.rawValue
          record["decidedByKind"] = decidedByKind.rawValue
          record["decidedById"] = decidedById
          record["decidedAt"] = decidedAt
          record["decisionNote"] = decisionNote
          try await saveRecord(record)
      }

      func fetchPendingApprovalRequests(agentId: UUID) async throws -> [ApprovalRequest] {
          let predicate = NSPredicate(format: "agentId == %@ AND status == 'pending'", agentId.uuidString)
          let query = CKQuery(recordType: ApprovalRequest.recordType, predicate: predicate)
          return try await fetchAll(query: query, transform: ApprovalRequest.init(record:))
      }

      // MARK: - ActivityLog

      func appendLog(_ log: ActivityLog) async throws {
          try await saveRecord(log.toCKRecord())
      }

      func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog] {
          let predicate = NSPredicate(format: "agentId == %@", agentId.uuidString)
          let query = CKQuery(recordType: ActivityLog.recordType, predicate: predicate)
          query.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
          return try await fetchAll(query: query, resultsLimit: limit, transform: ActivityLog.init(record:))
      }

      // MARK: - TokenUsage

      func upsertTokenUsage(_ usage: TokenUsage) async throws {
          // runId 기준으로 기존 레코드를 업데이트하거나 신규 삽입
          let predicate = NSPredicate(format: "agentId == %@ AND runId == %@",
                                      usage.agentId.uuidString, usage.runId)
          let query = CKQuery(recordType: TokenUsage.recordType, predicate: predicate)
          let existing = try await fetchAll(query: query, resultsLimit: 1, transform: { $0 })
          let record = existing.first.map { usage.toCKRecord(existingRecord: $0) } ?? usage.toCKRecord()
          try await saveRecord(record)
      }

      // MARK: - AgentSession

      func save(_ session: AgentSession) async throws {
          try await saveRecord(session.toCKRecord())
      }

      func fetchAgentSession(agentId: UUID) async throws -> AgentSession? {
          let predicate = NSPredicate(format: "agentId == %@", agentId.uuidString)
          let query = CKQuery(recordType: AgentSession.recordType, predicate: predicate)
          let results = try await fetchAll(query: query, transform: AgentSession.init(record:))
          return results.first
      }

      // MARK: - AgentInstructionsBundle

      func save(_ bundle: AgentInstructionsBundle) async throws {
          try await saveRecord(bundle.toCKRecord())
      }

      func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle? {
          let predicate = NSPredicate(format: "agentId == %@", agentId.uuidString)
          let query = CKQuery(recordType: AgentInstructionsBundle.recordType, predicate: predicate)
          let results = try await fetchAll(query: query, transform: AgentInstructionsBundle.init(record:))
          return results.first
      }

      // MARK: - Private Helpers

      private func saveRecord(_ record: CKRecord) async throws {
          do {
              try await db.save(record)
          } catch {
              await writeQueue.enqueue(record)
              throw error
          }
      }

      private func fetchAll<T>(
          query: CKQuery,
          resultsLimit: Int = CKQueryOperation.maximumResults,
          transform: (CKRecord) -> T?
      ) async throws -> [T] {
          var results: [T] = []
          var cursor: CKQueryOperation.Cursor? = nil

          repeat {
              let (matchResults, nextCursor) = cursor == nil
                  ? try await db.records(matching: query, resultsLimit: resultsLimit)
                  : try await db.records(continuingMatchFrom: cursor!)

              for (_, result) in matchResults {
                  if let record = try? result.get(), let item = transform(record) {
                      results.append(item)
                  }
              }
              cursor = nextCursor
          } while cursor != nil && results.count < resultsLimit

          return results
      }
  }
  ```

- [ ] **Step 2: WriteQueue 재시도 메서드 추가**

  `WriteQueue.swift`에 다음을 추가한다:

  ```swift
  // WriteQueue.swift에 추가 (actor 내부)
  func retryAll(using db: CKDatabase) async {
      let records = drainAll()
      for record in records {
          do {
              try await db.save(record)
          } catch {
              // 재시도도 실패하면 다시 큐에 넣음
              enqueue(record)
          }
      }
  }
  ```

  > 이 메서드는 Plan 2에서 `CKAccountStatus` 변경 감지 시 호출한다.

- [ ] **Step 3: 빌드 확인**

  Expected: Build Succeeded (경고 있어도 에러 없음)

- [ ] **Step 4: 커밋**

  ```bash
  git add Voyage/Persistence/CloudKitStore.swift Voyage/Persistence/WriteQueue.swift
  git commit -m "feat: CloudKitStore 구현 + WriteQueue.retryAll"
  ```

---

### Task 11: CloudKit 스키마 초기화 확인 (수동 검증)

> CloudKit Dashboard에서 레코드 타입이 올바르게 정의되었는지 확인한다.  
> 코드 변경 없음. 검증만 한다.

**Files:** 없음

- [ ] **Step 1: 앱 빌드 + 시뮬레이터/디바이스에서 실행**

  Xcode → Product → Run (⌘R)
  macOS에서 실행되면서 CloudKit container에 연결됨.

- [ ] **Step 2: CloudKit Console에서 스키마 확인**

  브라우저에서 CloudKit Console 접속 → Development 환경 선택 → Schema:
  다음 Record Type 10개가 존재해야 한다:
  - `Project`, `Agent`, `BudgetPolicy`, `BudgetIncident`, `Task`
  - `ApprovalRequest`, `ActivityLog`, `TokenUsage`, `AgentSession`, `AgentInstructionsBundle`

  > 앱을 최초 실행하면 CloudKit이 코드에서 사용된 recordType을 자동 등록한다.  
  > 등록되지 않은 경우: Task 9-10의 코드에서 `recordType` 문자열이 스펙과 일치하는지 확인.

- [ ] **Step 3: 전체 테스트 실행 — 모두 통과 확인**

  Xcode → Product → Test (⌘U)
  Expected: 전체 **27개 테스트** PASS

  | 파일 | 테스트 수 |
  |------|-----------|
  | VoyageProjectTests | 3 |
  | VoyageAgentTests | 4 |
  | BudgetPolicyTests | 3 |
  | BudgetIncidentTests | 2 |
  | VoyageTaskTests | 2 |
  | ApprovalRequestTests | 3 |
  | ActivityLogTests | 2 |
  | TokenUsageTests | 2 |
  | AgentSessionTests | 2 |
  | AgentInstructionsBundleTests | 3 |
  | WriteQueueTests | 4 |
  | **합계** | **30** |

- [ ] **Step 4: 최종 커밋**

  ```bash
  git add .
  git commit -m "feat: Plan 1 완료 — CloudKit 스키마 + 데이터 모델 + WriteQueue"
  ```

---

## 다음 플랜

- **Plan 2:** AgentActor + ContextBuilder + HeartbeatScheduler
- **Plan 3:** AppServerClient (Codex JSON-RPC) + Approval + LogStreamer
- **Plan 4:** ProcessClient (Gemini) + HookServer + approval.sh + RedactionFilter
- **Plan 5:** SleepWatcher + HeartbeatRunSummary + CKSubscription 폴백
- **Plan 6:** SwiftUI UI Layer
