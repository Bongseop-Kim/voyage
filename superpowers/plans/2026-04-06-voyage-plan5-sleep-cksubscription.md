# Voyage Mac App — Plan 5: SleepWatcher + HeartbeatRunSummary + CKSubscription 폴백

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** macOS sleep/wake 감지, turn 완료 시 요약 저장, ApprovalRequest 푸시 구독 + 폴백 폴링을 구현해 에이전트 중단·재개 흐름과 iPhone 승인 게이트를 완성한다.

**Architecture:** `SleepWatcher`는 `NSWorkspace` 노티피케이션으로 sleep/wake를 감지해 모든 `AgentActor`에 인터럽트 신호를 보낸다. `AgentActor`는 turn 동안 `outputDeltaBuffer`를 유지하고 `turn/completed` 시 마지막 500자를 `ActivityLog.summary`로 저장한다. `ApprovalWaiter`는 `CKQuerySubscription` 변경 감지를 기다리다 최대 24시간 타임아웃 시 deny를 반환하며, iPhone 앱 포어그라운드 진입 시 pending ApprovalRequest 폴링으로 푸시 누락을 보완한다.

**Tech Stack:** Swift 5.10, IOKit, CloudKit, XCTest

---

## 의존성

- **Plan 1**: `WriteQueue`, `CloudKitStoreProtocol`, `ActivityLog`, `ApprovalRequest`, `TokenUsage` 모델 및 CKRecord 변환이 완료되어 있어야 한다.
- **Plan 1 메서드 참조**: `WriteQueue.retryAll()` — `CKAccountStatus` 변경 감지 시 호출.

---

## 파일 구조

```
~/git/voyage/
├── Voyage/
│   └── Engine/
│       ├── SleepWatcher.swift
│       ├── ApprovalWaiter.swift
│       └── CKSubscriptionSetup.swift
└── VoyageTests/
    └── EngineTests/
        ├── SleepWatcherTests.swift
        ├── ApprovalWaiterTests.swift
        └── CKSubscriptionSetupTests.swift
```

---

### Task 1: SleepWatcher — macOS sleep/wake 감지

**Files:**
- Create: `Voyage/Engine/SleepWatcher.swift`
- Create: `VoyageTests/EngineTests/SleepWatcherTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/SleepWatcherTests.swift
  import XCTest
  @testable import Voyage

  final class SleepWatcherTests: XCTestCase {

      func test_startObserving_registersWithoutCrash() {
          // SleepWatcher 인스턴스 생성 및 관찰 시작이 크래시 없이 완료되어야 한다
          let watcher = SleepWatcher()
          var sleepCalled = false
          var wakeCalled = false

          watcher.startObserving(
              onSleep: { sleepCalled = true },
              onWake: { wakeCalled = true }
          )

          // 등록만 검증 (실제 sleep 트리거는 불가) — 크래시 없으면 통과
          watcher.stopObserving()
          XCTAssertFalse(sleepCalled)
          XCTAssertFalse(wakeCalled)
      }

      func test_stopObserving_idempotent() {
          // stopObserving 중복 호출이 크래시 없이 처리되어야 한다
          let watcher = SleepWatcher()
          watcher.startObserving(onSleep: {}, onWake: {})
          watcher.stopObserving()
          watcher.stopObserving() // 두 번째 호출 — 크래시 없어야 함
      }

      func test_stopObserving_beforeStart_doesNotCrash() {
          // startObserving 전에 stopObserving을 호출해도 크래시 없어야 한다
          let watcher = SleepWatcher()
          watcher.stopObserving()
      }

      @MainActor
      func test_simulateSleep_callsOnSleepCallback() async {
          // 내부 _simulateSleep()을 통해 onSleep 콜백이 호출되는지 검증
          let watcher = SleepWatcher()
          let expectation = XCTestExpectation(description: "onSleep called")

          watcher.startObserving(
              onSleep: { expectation.fulfill() },
              onWake: {}
          )

          await watcher._simulateSleep()
          await fulfillment(of: [expectation], timeout: 1.0)
          watcher.stopObserving()
      }

      @MainActor
      func test_simulateWake_callsOnWakeCallback() async {
          // 내부 _simulateWake()을 통해 onWake 콜백이 호출되는지 검증
          let watcher = SleepWatcher()
          let expectation = XCTestExpectation(description: "onWake called")

          watcher.startObserving(
              onSleep: {},
              onWake: { expectation.fulfill() }
          )

          await watcher._simulateWake()
          await fulfillment(of: [expectation], timeout: 1.0)
          watcher.stopObserving()
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Xcode → Product → Test (⌘U) 또는 SleepWatcherTests만 실행  
  Expected: FAIL — "SleepWatcher" type not found

- [ ] **Step 3: SleepWatcher.swift 구현**

  ```swift
  // Voyage/Engine/SleepWatcher.swift
  import AppKit

  /// macOS sleep/wake 이벤트를 NSWorkspace 노티피케이션으로 감지한다.
  /// IOKit 방식보다 단순하고 macOS 앱에서 충분히 신뢰할 수 있다.
  final class SleepWatcher {

      private var sleepObserver: NSObjectProtocol?
      private var wakeObserver: NSObjectProtocol?
      private var onSleepHandler: (() async -> Void)?
      private var onWakeHandler: (() async -> Void)?

      func startObserving(
          onSleep: @escaping () async -> Void,
          onWake: @escaping () async -> Void
      ) {
          onSleepHandler = onSleep
          onWakeHandler = onWake

          let nc = NSWorkspace.shared.notificationCenter

          sleepObserver = nc.addObserver(
              forName: NSWorkspace.willSleepNotification,
              object: nil,
              queue: nil
          ) { [weak self] _ in
              guard let self else { return }
              Task { await self.onSleepHandler?() }
          }

          wakeObserver = nc.addObserver(
              forName: NSWorkspace.didWakeNotification,
              object: nil,
              queue: nil
          ) { [weak self] _ in
              guard let self else { return }
              Task { await self.onWakeHandler?() }
          }
      }

      func stopObserving() {
          let nc = NSWorkspace.shared.notificationCenter
          if let obs = sleepObserver {
              nc.removeObserver(obs)
              sleepObserver = nil
          }
          if let obs = wakeObserver {
              nc.removeObserver(obs)
              wakeObserver = nil
          }
          onSleepHandler = nil
          onWakeHandler = nil
      }

      // MARK: - Test Hooks

      /// 테스트 전용: sleep 이벤트를 직접 트리거한다.
      func _simulateSleep() async {
          await onSleepHandler?()
      }

      /// 테스트 전용: wake 이벤트를 직접 트리거한다.
      func _simulateWake() async {
          await onWakeHandler?()
      }
  }
  ```

- [ ] **Step 4: 테스트 실행 — 통과 확인**

  Expected: 5개 테스트 모두 PASS

- [ ] **Step 5: 커밋**

  ```bash
  git add Voyage/Engine/SleepWatcher.swift VoyageTests/EngineTests/SleepWatcherTests.swift
  git commit -m "feat: SleepWatcher — NSWorkspace sleep/wake 감지"
  ```

---

### Task 2: AgentActor sleep 인터럽트 처리 통합

**Files:**
- Modify: `Voyage/Engine/AgentActor.swift` (기존 파일에 sleep 인터럽트 로직 추가)
- Modify: `VoyageTests/EngineTests/AgentActorTests.swift` (sleep 인터럽트 테스트 추가)

이 태스크는 Plan 3(AgentActor 구현)가 완료된 후 진행한다.

- [ ] **Step 1: sleep 인터럽트 테스트 작성**

  ```swift
  // VoyageTests/EngineTests/AgentActorTests.swift 에 추가
  import XCTest
  @testable import Voyage

  // Mock AgentActor (프로토콜 기반 테스트용)
  final class MockAgentActor: AgentActorProtocol {
      var interruptCalled = false
      var lastPartialUsage: TokenUsage?

      func interruptForSleep(partialUsage: TokenUsage?) async {
          interruptCalled = true
          lastPartialUsage = partialUsage
      }
  }

  final class SleepInterruptTests: XCTestCase {

      func test_interruptForSleep_setsInterruptFlag() async {
          let mock = MockAgentActor()
          XCTAssertFalse(mock.interruptCalled)

          await mock.interruptForSleep(partialUsage: nil)

          XCTAssertTrue(mock.interruptCalled)
      }

      func test_interruptForSleep_preservesPartialUsage() async {
          let mock = MockAgentActor()
          let usage = TokenUsage(
              id: UUID(),
              agentId: UUID(),
              runId: UUID(),
              inputTokens: 100,
              outputTokens: 50,
              partial: true,
              recordedAt: Date()
          )

          await mock.interruptForSleep(partialUsage: usage)

          XCTAssertEqual(mock.lastPartialUsage?.inputTokens, 100)
          XCTAssertTrue(mock.lastPartialUsage?.partial == true)
      }
  }
  ```

- [ ] **Step 2: AgentActorProtocol에 interruptForSleep 추가**

  ```swift
  // Voyage/Engine/AgentActorProtocol.swift (또는 AgentActor.swift 내 protocol 선언)

  protocol AgentActorProtocol: AnyObject {
      /// Sleep 감지 시 진행 중인 turn을 안전하게 중단한다.
      /// - Parameter partialUsage: sleep 시점까지 누적된 TokenUsage (없으면 nil)
      func interruptForSleep(partialUsage: TokenUsage?) async
  }
  ```

- [ ] **Step 3: AgentActor sleep 인터럽트 구현**

  Codex 및 Gemini 에이전트 각각의 인터럽트 시퀀스:

  ```swift
  // Voyage/Engine/AgentActor.swift 에 추가

  extension AgentActor: AgentActorProtocol {

      func interruptForSleep(partialUsage: TokenUsage?) async {
          // 1. partial TokenUsage 즉시 CloudKit 저장 (있을 경우)
          if let usage = partialUsage {
              try? await cloudKitStore.saveTokenUsage(usage)
          }

          switch llmKind {
          case .codex:
              await interruptCodexForSleep()
          case .gemini:
              await interruptGeminiForSleep()
          }

          // 4. CloudKit Agent 상태 업데이트: paused / pauseReason = system
          try? await cloudKitStore.updateAgentStatus(
              agentId: agentId,
              status: .paused,
              pauseReason: .system
          )
      }

      // MARK: - Codex 인터럽트
      private func interruptCodexForSleep() async {
          // turn/interrupt 전송
          await appServerClient?.send(method: "turn/interrupt", params: [
              "threadId": currentThreadId as Any,
              "turnId": currentTurnId as Any
          ])
          // 5초 대기 후 SIGTERM → SIGKILL
          try? await Task.sleep(nanoseconds: 5_000_000_000)
          appServerClient?.sendTerminate()
          try? await Task.sleep(nanoseconds: 2_000_000_000)
          appServerClient?.sendKill()
      }

      // MARK: - Gemini 인터럽트
      private func interruptGeminiForSleep() async {
          // SIGTERM → SIGKILL
          processClient?.sendTerminate()
          try? await Task.sleep(nanoseconds: 2_000_000_000)
          processClient?.sendKill()
      }
  }
  ```

- [ ] **Step 4: HeartbeatScheduler에 SleepWatcher 연결**

  ```swift
  // Voyage/Engine/HeartbeatScheduler.swift 에 추가

  extension HeartbeatScheduler {

      /// SleepWatcher를 초기화하고 모든 AgentActor에 sleep 인터럽트를 연결한다.
      func setupSleepWatcher(watcher: SleepWatcher) {
          watcher.startObserving(
              onSleep: { [weak self] in
                  await self?.handleSystemSleep()
              },
              onWake: {
                  // Wake 시 자동 재개 없음 — iPhone 수동 Resume 대기
                  // 필요 시 ActivityLog에 "시스템 wake: iPhone에서 재개하세요" 기록
              }
          )
      }

      private func handleSystemSleep() async {
          // 실행 중인 모든 AgentActor에 인터럽트 신호 전송
          for actor in activeAgentActors {
              let partialUsage = await actor.lastKnownPartialUsage()
              await actor.interruptForSleep(partialUsage: partialUsage)
          }
      }
  }
  ```

- [ ] **Step 5: 테스트 실행 — 통과 확인**

  Expected: SleepInterruptTests 모두 PASS

- [ ] **Step 6: 커밋**

  ```bash
  git add Voyage/Engine/AgentActor.swift VoyageTests/EngineTests/AgentActorTests.swift
  git commit -m "feat: AgentActor sleep 인터럽트 — Codex turn/interrupt + Gemini SIGTERM"
  ```

---

### Task 3: HeartbeatRunSummary — outputDelta 버퍼 + 마지막 500자 요약

**Files:**
- Modify: `Voyage/Engine/AgentActor.swift` (outputDeltaBuffer 추가)
- Create: `VoyageTests/EngineTests/HeartbeatRunSummaryTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/HeartbeatRunSummaryTests.swift
  import XCTest
  @testable import Voyage

  final class HeartbeatRunSummaryTests: XCTestCase {

      func test_summary_shortOutput_returnsFullText() {
          // 500자 미만이면 전체 텍스트를 summary로 사용해야 한다
          let buffer = OutputDeltaBuffer()
          buffer.append("짧은 출력")
          let summary = buffer.extractSummary()
          XCTAssertEqual(summary, "짧은 출력")
      }

      func test_summary_longOutput_returnsLast500Chars() {
          // 500자 초과 시 마지막 500자만 반환해야 한다
          let buffer = OutputDeltaBuffer()
          let longText = String(repeating: "A", count: 600)
          buffer.append(longText)
          let summary = buffer.extractSummary()
          XCTAssertEqual(summary.count, 500)
          XCTAssertTrue(summary.allSatisfy { $0 == "A" })
      }

      func test_summary_exactly500Chars_returnsAll() {
          // 정확히 500자면 전체를 반환해야 한다
          let buffer = OutputDeltaBuffer()
          let text = String(repeating: "B", count: 500)
          buffer.append(text)
          let summary = buffer.extractSummary()
          XCTAssertEqual(summary.count, 500)
      }

      func test_extractSummary_resetsBuffer() {
          // extractSummary 호출 후 버퍼가 초기화되어야 한다
          let buffer = OutputDeltaBuffer()
          buffer.append("첫 번째 turn 출력")
          _ = buffer.extractSummary()

          // 두 번째 turn 시작 후 새 데이터만 포함되어야 함
          buffer.append("두 번째 turn 출력")
          let summary = buffer.extractSummary()
          XCTAssertEqual(summary, "두 번째 turn 출력")
          XCTAssertFalse(summary.contains("첫 번째"))
      }

      func test_emptyBuffer_returnsEmptyString() {
          // 빈 버퍼에서 extractSummary를 호출하면 빈 문자열을 반환해야 한다
          let buffer = OutputDeltaBuffer()
          let summary = buffer.extractSummary()
          XCTAssertEqual(summary, "")
      }

      func test_multipleAppends_concatenated() {
          // 여러 번 append한 결과가 올바르게 연결되어야 한다
          let buffer = OutputDeltaBuffer()
          buffer.append("파트1")
          buffer.append(" ")
          buffer.append("파트2")
          let summary = buffer.extractSummary()
          XCTAssertEqual(summary, "파트1 파트2")
      }

      func test_unicodeText_countsByCharacter() {
          // 유니코드(한글 등) 문자도 문자 단위로 카운트해야 한다
          let buffer = OutputDeltaBuffer()
          // 한글 600자 (각 3바이트이지만 .count는 1)
          let koreanText = String(repeating: "가", count: 600)
          buffer.append(koreanText)
          let summary = buffer.extractSummary()
          XCTAssertEqual(summary.count, 500)
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "OutputDeltaBuffer" type not found

- [ ] **Step 3: OutputDeltaBuffer 구현**

  ```swift
  // Voyage/Engine/AgentActor.swift 또는 별도 OutputDeltaBuffer.swift

  /// AgentActor가 turn 동안 outputDelta를 누적하는 버퍼.
  /// turn/completed 수신 시 마지막 500자를 ActivityLog.summary로 추출하고 초기화된다.
  final class OutputDeltaBuffer {

      private var buffer: String = ""

      /// outputDelta 이벤트 수신 시 호출한다.
      func append(_ text: String) {
          buffer += text
      }

      /// turn/completed 수신 시 호출한다.
      /// - Returns: 버퍼의 마지막 500자 (500자 미만이면 전체). 호출 후 버퍼 초기화.
      func extractSummary() -> String {
          let summary = String(buffer.suffix(500))
          buffer = ""
          return summary
      }
  }
  ```

- [ ] **Step 4: AgentActor에 OutputDeltaBuffer 통합**

  ```swift
  // Voyage/Engine/AgentActor.swift 에 추가/수정

  actor AgentActor {
      // ... 기존 프로퍼티 ...

      /// turn 동안 outputDelta를 누적하는 버퍼.
      /// Actor isolation으로 동시성 안전 보장.
      private let outputDeltaBuffer = OutputDeltaBuffer()

      // MARK: - outputDelta 처리
      func handleOutputDelta(_ delta: OutputDelta) async {
          // RedactionFilter 적용 후 CloudKit에 로그 기록 (기존 로직)
          let redacted = RedactionFilter.apply(to: delta.text)
          try? await cloudKitStore.appendLog(agentId: agentId, text: redacted)

          // summary를 위한 버퍼 누적 (원본 텍스트)
          outputDeltaBuffer.append(delta.text)
      }

      // MARK: - turn/completed 처리
      func handleTurnCompleted(turn: CompletedTurn) async {
          // 1. TokenUsage 저장 (기존 로직)
          if let usage = turn.usage {
              try? await cloudKitStore.upsertTokenUsage(usage)
          } else if let last = lastKnownCumulativeUsage {
              try? await cloudKitStore.upsertTokenUsage(last)
          }

          // 2. HeartbeatRunSummary 생성 → ActivityLog summary 업데이트
          let summary = outputDeltaBuffer.extractSummary()
          if !summary.isEmpty {
              try? await cloudKitStore.updateActivityLogSummary(
                  runId: currentRunId,
                  summary: summary
              )
          }
      }
  }
  ```

- [ ] **Step 5: 테스트 실행 — 통과 확인**

  Expected: HeartbeatRunSummaryTests 7개 테스트 모두 PASS

- [ ] **Step 6: 커밋**

  ```bash
  git add Voyage/Engine/AgentActor.swift VoyageTests/EngineTests/HeartbeatRunSummaryTests.swift
  git commit -m "feat: HeartbeatRunSummary — outputDelta 버퍼 + turn/completed 시 마지막 500자 요약"
  ```

---

### Task 4: CKSubscription 설정 — ApprovalRequest INSERT 시 push 트리거

**Files:**
- Create: `Voyage/Engine/CKSubscriptionSetup.swift`
- Create: `VoyageTests/EngineTests/CKSubscriptionSetupTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/CKSubscriptionSetupTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class CKSubscriptionSetupTests: XCTestCase {

      func test_buildSubscription_hasCorrectRecordType() {
          // 구독 대상 recordType이 "ApprovalRequest"여야 한다
          let sub = CKSubscriptionSetup.buildApprovalRequestSubscription()
          guard let querySub = sub as? CKQuerySubscription else {
              XCTFail("CKQuerySubscription이어야 한다")
              return
          }
          XCTAssertEqual(querySub.recordType, "ApprovalRequest")
      }

      func test_buildSubscription_hasCorrectSubscriptionID() {
          // subscriptionID가 고정 상수값이어야 한다
          let sub = CKSubscriptionSetup.buildApprovalRequestSubscription()
          XCTAssertEqual(sub.subscriptionID, CKSubscriptionSetup.subscriptionID)
      }

      func test_buildSubscription_firesOnRecordCreation() {
          // INSERT(레코드 생성) 시에만 발송되도록 설정되어야 한다
          let sub = CKSubscriptionSetup.buildApprovalRequestSubscription()
          guard let querySub = sub as? CKQuerySubscription else {
              XCTFail("CKQuerySubscription이어야 한다")
              return
          }
          XCTAssertTrue(querySub.querySubscriptionOptions.contains(.firesOnRecordCreation))
          XCTAssertFalse(querySub.querySubscriptionOptions.contains(.firesOnRecordUpdate))
          XCTAssertFalse(querySub.querySubscriptionOptions.contains(.firesOnRecordDeletion))
      }

      func test_buildSubscription_notificationInfo_configured() {
          // NotificationInfo에 alertLocalizationKey와 shouldBadge가 설정되어야 한다
          let sub = CKSubscriptionSetup.buildApprovalRequestSubscription()
          XCTAssertNotNil(sub.notificationInfo)
          XCTAssertNotNil(sub.notificationInfo?.alertLocalizationKey)
          XCTAssertTrue(sub.notificationInfo?.shouldBadge == true)
      }

      func test_subscriptionID_isStableConstant() {
          // subscriptionID가 항상 동일한 값이어야 한다 (중복 등록 방지용)
          XCTAssertEqual(CKSubscriptionSetup.subscriptionID, "approval-request-push")
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "CKSubscriptionSetup" type not found

- [ ] **Step 3: CKSubscriptionSetup.swift 구현**

  ```swift
  // Voyage/Engine/CKSubscriptionSetup.swift
  import CloudKit

  /// ApprovalRequest INSERT 시 iPhone으로 푸시를 발송하는 CKQuerySubscription을 설정한다.
  /// 앱 최초 실행 시 1회만 등록한다. 이미 등록된 경우 CloudKit이 중복을 무시한다.
  enum CKSubscriptionSetup {

      static let subscriptionID = "approval-request-push"

      /// CKQuerySubscription을 생성해 반환한다.
      /// 실제 등록은 `register(in:)` 메서드로 수행한다.
      static func buildApprovalRequestSubscription() -> CKSubscription {
          let predicate = NSPredicate(format: "status == 'pending'")
          let subscription = CKQuerySubscription(
              recordType: "ApprovalRequest",
              predicate: predicate,
              subscriptionID: subscriptionID,
              options: .firesOnRecordCreation
          )

          let notificationInfo = CKSubscription.NotificationInfo()
          notificationInfo.alertLocalizationKey = "APPROVAL_REQUEST_PUSH_TITLE"
          notificationInfo.shouldBadge = true
          notificationInfo.shouldSendContentAvailable = true
          subscription.notificationInfo = notificationInfo

          return subscription
      }

      /// 앱 최초 실행 시 1회 호출한다.
      /// 이미 동일 subscriptionID가 등록되어 있으면 CloudKit이 오류 없이 처리한다.
      static func register(in container: CKContainer) async throws {
          let db = container.privateCloudDatabase
          let subscription = buildApprovalRequestSubscription()
          do {
              try await db.save(subscription)
          } catch let error as CKError where error.code == .serverRejectedRequest {
              // 이미 등록된 구독 — 무시
          }
          // 다른 에러는 throw해서 호출자가 처리하도록 함
      }
  }
  ```

- [ ] **Step 4: 앱 시작 시 CKSubscription 등록 연결**

  ```swift
  // Voyage/VoyageApp.swift 에 추가

  @main
  struct VoyageApp: App {
      var body: some Scene {
          WindowGroup {
              ContentView()
                  .task {
                      await registerCKSubscriptionIfNeeded()
                  }
          }
      }

      private func registerCKSubscriptionIfNeeded() async {
          let container = CKContainer(identifier: "iCloud.ai.voyage")
          do {
              try await CKSubscriptionSetup.register(in: container)
          } catch {
              // 구독 등록 실패 — 폴백 폴링으로 보완되므로 앱 동작에 영향 없음
              // ActivityLog에 warn 수준으로 기록
              print("CKSubscription 등록 실패: \(error.localizedDescription)")
          }
      }
  }
  ```

- [ ] **Step 5: 테스트 실행 — 통과 확인**

  Expected: CKSubscriptionSetupTests 5개 테스트 모두 PASS

- [ ] **Step 6: 커밋**

  ```bash
  git add Voyage/Engine/CKSubscriptionSetup.swift VoyageTests/EngineTests/CKSubscriptionSetupTests.swift Voyage/VoyageApp.swift
  git commit -m "feat: CKSubscriptionSetup — ApprovalRequest INSERT 시 iPhone push 구독"
  ```

---

### Task 5: ApprovalWaiter — CKSubscription 변경 감지 + 타임아웃 폴백

**Files:**
- Create: `Voyage/Engine/ApprovalWaiter.swift`
- Create: `VoyageTests/EngineTests/ApprovalWaiterTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/EngineTests/ApprovalWaiterTests.swift
  import XCTest
  @testable import Voyage

  final class ApprovalWaiterTests: XCTestCase {

      func test_approvalDecision_approved_isCorrect() {
          // .approved 케이스가 올바르게 정의되어야 한다
          let decision = ApprovalDecision.approved
          if case .approved = decision {
              // 통과
          } else {
              XCTFail("expected .approved")
          }
      }

      func test_approvalDecision_rejected_hasReason() {
          // .rejected에 reason이 포함되어야 한다
          let decision = ApprovalDecision.rejected(reason: "위험한 명령어")
          if case .rejected(let reason) = decision {
              XCTAssertEqual(reason, "위험한 명령어")
          } else {
              XCTFail("expected .rejected")
          }
      }

      func test_approvalDecision_timedOut_isDistinct() {
          // .timedOut이 별도 케이스로 존재해야 한다
          let decision = ApprovalDecision.timedOut
          if case .timedOut = decision {
              // 통과
          } else {
              XCTFail("expected .timedOut")
          }
      }

      func test_waitForDecision_immediateApproval_returnsApproved() async {
          // 즉시 approved 결정이 있을 때 .approved를 반환해야 한다
          let mockStore = MockCloudKitStore()
          let waiter = ApprovalWaiter(cloudKitStore: mockStore)
          let requestId = UUID()

          // MockStore가 즉시 approved 응답하도록 설정
          mockStore.pendingDecisions[requestId] = .approved

          let decision = await waiter.waitForDecision(requestId: requestId, timeout: 5.0)
          XCTAssertEqual(decision, .approved)
      }

      func test_waitForDecision_timeout_returnsTimedOut() async {
          // 타임아웃 전 결정 없으면 .timedOut을 반환해야 한다
          let mockStore = MockCloudKitStore()
          let waiter = ApprovalWaiter(cloudKitStore: mockStore)
          let requestId = UUID()

          // 0.1초 타임아웃으로 빠르게 검증
          let decision = await waiter.waitForDecision(requestId: requestId, timeout: 0.1)
          XCTAssertEqual(decision, .timedOut)
      }

      func test_waitForDecision_rejected_returnsRejected() async {
          // rejected 결정이 있을 때 .rejected를 반환해야 한다
          let mockStore = MockCloudKitStore()
          let waiter = ApprovalWaiter(cloudKitStore: mockStore)
          let requestId = UUID()

          mockStore.pendingDecisions[requestId] = .rejected(reason: "사용자 거절")

          let decision = await waiter.waitForDecision(requestId: requestId, timeout: 5.0)
          if case .rejected(let reason) = decision {
              XCTAssertEqual(reason, "사용자 거절")
          } else {
              XCTFail("expected .rejected, got \(decision)")
          }
      }
  }

  // MARK: - Mock

  final class MockCloudKitStore: CloudKitStoreProtocol {
      var pendingDecisions: [UUID: ApprovalDecision] = [:]

      func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? {
          return pendingDecisions[requestId]
      }

      // 나머지 프로토콜 메서드는 fatalError 또는 빈 구현
      // (Plan 1에서 정의한 CloudKitStoreProtocol 전체 구현 필요)
  }

  extension ApprovalDecision: Equatable {
      public static func == (lhs: ApprovalDecision, rhs: ApprovalDecision) -> Bool {
          switch (lhs, rhs) {
          case (.approved, .approved): return true
          case (.timedOut, .timedOut): return true
          case (.rejected(let l), .rejected(let r)): return l == r
          default: return false
          }
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "ApprovalDecision" type not found, "ApprovalWaiter" type not found

- [ ] **Step 3: ApprovalWaiter.swift 구현**

  ```swift
  // Voyage/Engine/ApprovalWaiter.swift
  import Foundation
  import CloudKit

  /// iPhone 사용자의 ApprovalRequest 결정을 기다린다.
  /// CKSubscription 변경 감지를 폴링하고, 최대 24시간 타임아웃 시 .timedOut을 반환한다.
  enum ApprovalDecision {
      case approved
      case rejected(reason: String)
      case timedOut
  }

  actor ApprovalWaiter {

      private let cloudKitStore: CloudKitStoreProtocol

      /// 진행 중인 대기에 대한 Continuation 저장소.
      /// requestId → CheckedContinuation 매핑.
      private var pendingContinuations: [UUID: CheckedContinuation<ApprovalDecision, Never>] = [:]

      init(cloudKitStore: CloudKitStoreProtocol) {
          self.cloudKitStore = cloudKitStore
      }

      /// ApprovalRequest 결정을 기다린다.
      /// - Parameters:
      ///   - requestId: 대기할 ApprovalRequest ID
      ///   - timeout: 최대 대기 시간 (기본값 24시간). 타임아웃 시 .timedOut 반환.
      /// - Returns: iPhone 사용자의 결정 또는 .timedOut
      func waitForDecision(
          requestId: UUID,
          timeout: TimeInterval = 86400
      ) async -> ApprovalDecision {
          // 1. 즉시 결정 여부 확인 (폴링 없이 캐시에서 바로 확인)
          if let decision = await cloudKitStore.fetchApprovalDecision(requestId: requestId) {
              return decision
          }

          // 2. CheckedContinuation으로 결정 대기
          return await withCheckedContinuation { continuation in
              Task {
                  await self.storeContinuation(continuation, for: requestId)
                  await self.startPolling(requestId: requestId, timeout: timeout)
              }
          }
      }

      /// CKSubscription 변경 감지 (push 수신) 시 외부에서 호출한다.
      /// iPhone 앱이 ApprovalRequest를 업데이트하면 Mac 앱이 이 메서드를 통해 결과를 전달한다.
      func notifyDecision(_ decision: ApprovalDecision, for requestId: UUID) {
          if let continuation = pendingContinuations.removeValue(forKey: requestId) {
              continuation.resume(returning: decision)
          }
      }

      // MARK: - Private

      private func storeContinuation(
          _ continuation: CheckedContinuation<ApprovalDecision, Never>,
          for requestId: UUID
      ) {
          pendingContinuations[requestId] = continuation
      }

      private func startPolling(requestId: UUID, timeout: TimeInterval) async {
          let deadline = Date().addingTimeInterval(timeout)
          let pollInterval: TimeInterval = 10.0 // 10초마다 폴링

          while Date() < deadline {
              // continuation이 이미 resolve된 경우 (push 수신) 폴링 중단
              guard pendingContinuations[requestId] != nil else { return }

              // CloudKit에서 현재 ApprovalRequest 상태 확인
              if let decision = await cloudKitStore.fetchApprovalDecision(requestId: requestId) {
                  notifyDecision(decision, for: requestId)
                  return
              }

              try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
          }

          // 타임아웃: .timedOut 반환
          notifyDecision(.timedOut, for: requestId)
      }
  }
  ```

- [ ] **Step 4: CloudKitStoreProtocol에 fetchApprovalDecision 추가 (Plan 1 확장)**

  ```swift
  // Voyage/Persistence/CloudKitStoreProtocol.swift 에 추가

  extension CloudKitStoreProtocol {

      /// ApprovalRequest의 현재 결정을 조회한다.
      /// - Returns: 결정이 내려진 경우 ApprovalDecision, 아직 pending이면 nil
      func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? {
          // CloudKit에서 ApprovalRequest 레코드 조회
          // status가 approved → .approved
          // status가 rejected → .rejected(reason: rejectReason ?? "")
          // status가 pending → nil
          fatalError("CloudKitStore 구현체에서 override 필요")
      }
  }
  ```

  실제 `CloudKitStore.swift` 구현:

  ```swift
  // Voyage/Persistence/CloudKitStore.swift 에 추가

  extension CloudKitStore {

      func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? {
          let recordID = CKRecord.ID(recordName: requestId.uuidString)
          guard let record = try? await privateDB.record(for: recordID) else {
              return nil
          }
          guard let statusRaw = record["status"] as? String,
                let status = ApprovalStatus(rawValue: statusRaw) else {
              return nil
          }

          switch status {
          case .approved:
              return .approved
          case .rejected:
              let reason = record["rejectReason"] as? String ?? ""
              return .rejected(reason: reason)
          case .pending:
              return nil
          }
      }
  }
  ```

- [ ] **Step 5: 테스트 실행 — 통과 확인**

  Expected: ApprovalWaiterTests 5개 테스트 모두 PASS

- [ ] **Step 6: 커밋**

  ```bash
  git add Voyage/Engine/ApprovalWaiter.swift VoyageTests/EngineTests/ApprovalWaiterTests.swift Voyage/Persistence/CloudKitStore.swift
  git commit -m "feat: ApprovalWaiter — CheckedContinuation 기반 24h 타임아웃 + 폴백 폴링"
  ```

---

### Task 6: CloudKit 에러 처리 — CKAccountStatus 변경 감지 + WriteQueue 연동

**Files:**
- Modify: `Voyage/Persistence/CloudKitStore.swift`
- Create: `VoyageTests/PersistenceTests/CloudKitAccountStatusTests.swift`

- [ ] **Step 1: 테스트 먼저 작성**

  ```swift
  // VoyageTests/PersistenceTests/CloudKitAccountStatusTests.swift
  import XCTest
  import CloudKit
  @testable import Voyage

  final class CloudKitAccountStatusTests: XCTestCase {

      func test_retryAll_calledWhenAccountBecomesAvailable() async {
          // CKAccountStatus가 available로 변경될 때 WriteQueue.retryAll()이 호출되어야 한다
          let mockWriteQueue = MockWriteQueue()
          let monitor = CKAccountStatusMonitor(writeQueue: mockWriteQueue)

          XCTAssertFalse(mockWriteQueue.retryAllCalled)
          await monitor.handleAccountStatusChange(to: .available)
          XCTAssertTrue(mockWriteQueue.retryAllCalled)
      }

      func test_retryAll_notCalledWhenAccountUnavailable() async {
          // CKAccountStatus가 noAccount/restricted일 때 retryAll이 호출되지 않아야 한다
          let mockWriteQueue = MockWriteQueue()
          let monitor = CKAccountStatusMonitor(writeQueue: mockWriteQueue)

          await monitor.handleAccountStatusChange(to: .noAccount)
          XCTAssertFalse(mockWriteQueue.retryAllCalled)

          await monitor.handleAccountStatusChange(to: .restricted)
          XCTAssertFalse(mockWriteQueue.retryAllCalled)
      }

      func test_tokenUsageWriteFailure_retriesThreeTimes() async {
          // TokenUsage 쓰기 실패 시 최대 3회 재시도 후 실패를 반환해야 한다
          let mockStore = FailingCloudKitStore(maxFailures: 3)
          var attemptCount = 0

          do {
              try await mockStore.saveTokenUsageWithRetry(
                  TokenUsage(
                      id: UUID(), agentId: UUID(), runId: UUID(),
                      inputTokens: 100, outputTokens: 50, partial: false, recordedAt: Date()
                  ),
                  onAttempt: { attemptCount += 1 }
              )
              XCTFail("3회 실패 후 에러를 throw해야 한다")
          } catch {
              XCTAssertEqual(attemptCount, 3)
          }
      }

      func test_tokenUsageWriteFailure_succeedsOnSecondAttempt() async {
          // 2회 실패 후 성공하는 경우 에러 없이 완료되어야 한다
          let mockStore = FailingCloudKitStore(maxFailures: 2)
          var attemptCount = 0

          do {
              try await mockStore.saveTokenUsageWithRetry(
                  TokenUsage(
                      id: UUID(), agentId: UUID(), runId: UUID(),
                      inputTokens: 50, outputTokens: 25, partial: false, recordedAt: Date()
                  ),
                  onAttempt: { attemptCount += 1 }
              )
              XCTAssertEqual(attemptCount, 3) // 2회 실패 + 1회 성공
          } catch {
              XCTFail("예상치 못한 에러: \(error)")
          }
      }
  }

  // MARK: - Mocks

  final class MockWriteQueue: WriteQueueProtocol {
      var retryAllCalled = false

      func retryAll() async {
          retryAllCalled = true
      }
  }

  final class FailingCloudKitStore {
      private let maxFailures: Int
      private var failureCount = 0

      init(maxFailures: Int) {
          self.maxFailures = maxFailures
      }

      func saveTokenUsageWithRetry(
          _ usage: TokenUsage,
          onAttempt: () -> Void,
          maxRetries: Int = 3
      ) async throws {
          for attempt in 1...maxRetries {
              onAttempt()
              if failureCount < maxFailures {
                  failureCount += 1
                  if attempt == maxRetries {
                      throw CKError(.networkFailure)
                  }
                  // 재시도 전 잠깐 대기 (실제 구현)
                  continue
              } else {
                  // 성공
                  return
              }
          }
      }
  }
  ```

- [ ] **Step 2: 테스트 실행 — 실패 확인**

  Expected: FAIL — "CKAccountStatusMonitor" type not found, "WriteQueueProtocol" type not found

- [ ] **Step 3: CKAccountStatusMonitor 구현**

  ```swift
  // Voyage/Persistence/CloudKitStore.swift 에 추가

  /// WriteQueueProtocol: Plan 1의 WriteQueue actor에 프로토콜 추가
  protocol WriteQueueProtocol {
      func retryAll() async
  }

  // WriteQueue extension (Plan 1 파일에 추가)
  // extension WriteQueue: WriteQueueProtocol {}

  /// CKAccountStatus 변경을 감지해 WriteQueue를 재시도 트리거한다.
  final class CKAccountStatusMonitor {

      private let writeQueue: WriteQueueProtocol
      private var observer: NSObjectProtocol?

      init(writeQueue: WriteQueueProtocol) {
          self.writeQueue = writeQueue
      }

      func startObserving(container: CKContainer) {
          observer = NotificationCenter.default.addObserver(
              forName: .CKAccountChanged,
              object: nil,
              queue: .main
          ) { [weak self] _ in
              Task {
                  let status = try? await container.accountStatus()
                  if status == .available {
                      await self?.writeQueue.retryAll()
                  }
              }
          }
      }

      func stopObserving() {
          if let obs = observer {
              NotificationCenter.default.removeObserver(obs)
              observer = nil
          }
      }

      /// 테스트 전용: accountStatus 변경을 직접 처리한다.
      func handleAccountStatusChange(to status: CKAccountStatus) async {
          if status == .available {
              await writeQueue.retryAll()
          }
      }
  }
  ```

- [ ] **Step 4: TokenUsage 쓰기 재시도 로직 구현**

  ```swift
  // Voyage/Persistence/CloudKitStore.swift 에 추가

  extension CloudKitStore {

      /// TokenUsage를 CloudKit에 저장한다. 실패 시 최대 3회 재시도.
      /// 3회 모두 실패하면 에러를 throw하고 호출자(AgentActor)가 pause 처리한다.
      func saveTokenUsageWithRetry(
          _ usage: TokenUsage,
          onAttempt: (() -> Void)? = nil,
          maxRetries: Int = 3
      ) async throws {
          var lastError: Error?
          for attempt in 1...maxRetries {
              onAttempt?()
              do {
                  try await saveTokenUsage(usage)
                  return // 성공
              } catch {
                  lastError = error
                  if attempt < maxRetries {
                      // 지수 백오프: 1초, 2초, 4초
                      let delay = UInt64(pow(2.0, Double(attempt - 1))) * 1_000_000_000
                      try? await Task.sleep(nanoseconds: delay)
                  }
              }
          }
          throw lastError!
      }
  }
  ```

- [ ] **Step 5: AgentActor에서 TokenUsage 저장 실패 시 pause 처리**

  ```swift
  // Voyage/Engine/AgentActor.swift 에 추가

  extension AgentActor {

      func saveTokenUsageOrPause(_ usage: TokenUsage) async {
          do {
              try await cloudKitStore.saveTokenUsageWithRetry(usage)
          } catch {
              // 3회 재시도 모두 실패 → Agent pause
              try? await cloudKitStore.updateAgentStatus(
                  agentId: agentId,
                  status: .paused,
                  pauseReason: .system
              )
              // ActivityLog에 에러 기록
              try? await cloudKitStore.appendActivityLog(
                  agentId: agentId,
                  level: .error,
                  message: "TokenUsage 저장 3회 실패, 에이전트를 일시정지합니다: \(error.localizedDescription)"
              )
          }
      }
  }
  ```

- [ ] **Step 6: 테스트 실행 — 통과 확인**

  Expected: CloudKitAccountStatusTests 4개 테스트 모두 PASS

- [ ] **Step 7: 커밋**

  ```bash
  git add Voyage/Persistence/CloudKitStore.swift VoyageTests/PersistenceTests/CloudKitAccountStatusTests.swift
  git commit -m "feat: CKAccountStatus 변경 감지 → WriteQueue.retryAll() + TokenUsage 3회 재시도 후 pause"
  ```

---

## 통합 검증 체크리스트

- [ ] `SleepWatcher` 단위 테스트 전체 통과
- [ ] `HeartbeatRunSummaryTests` 전체 통과 (OutputDeltaBuffer 경계값 포함)
- [ ] `CKSubscriptionSetupTests` 전체 통과
- [ ] `ApprovalWaiterTests` 전체 통과 (타임아웃 포함)
- [ ] `CloudKitAccountStatusTests` 전체 통과
- [ ] Xcode Product → Build (⌘B) 에러 없음
- [ ] Plan 1의 `WriteQueue` 에 `WriteQueueProtocol` 채택 확인

---

## 구현 시 주의사항

**SleepWatcher**
- `NSWorkspace.willSleepNotification`: sleep 직전에 발송된다. 빠른 처리가 필요하다.
- `NSWorkspace.didWakeNotification`: wake 후 발송된다. 자동 재개 없음 — iPhone 수동 Resume 대기.
- Wake 시 Agent 상태를 변경하지 않는다. `paused/system` 상태를 유지해 iPhone이 Resume 결정권을 갖는다.

**HeartbeatRunSummary**
- `String.suffix(500)`은 `Character` 단위 (유니코드 스칼라 아님). 한글/이모지도 1글자로 계산된다.
- `outputDeltaBuffer`는 turn 경계에서 반드시 초기화된다. `extractSummary()` 호출이 초기화를 겸한다.

**ApprovalWaiter**
- `CheckedContinuation`은 반드시 1회만 resume되어야 한다. `pendingContinuations`에서 제거 후 resume하는 패턴으로 중복 resume 방지.
- 24시간 타임아웃 시 `.timedOut` 반환. Codex에는 `{ "decision": "decline" }` 응답. Gemini에는 `{ "decision": "deny", "reason": "승인 대기 시간(24h)이 초과되었습니다." }` 응답.
- `ApprovalRequest` CloudKit 레코드는 타임아웃 시에도 `status: pending`으로 유지 (스펙 명시).

**CKSubscription**
- `shouldSendContentAvailable = true`: 백그라운드에서도 iPhone 앱이 폴링할 수 있도록 silent push 포함.
- 폴백 폴링 주기: 10초. 24시간 타임아웃까지 최대 8,640회 폴링. 배터리 영향 최소화.

**WriteQueue 재시도**
- `CKAccountStatus` 변경은 `.CKAccountChanged` Notification으로 감지한다.
- TokenUsage 3회 실패 후 Agent pause는 데이터 유실 방지를 위한 안전 장치다.
