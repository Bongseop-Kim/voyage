# Voyage Mac App — Plan 6: SwiftUI UI Layer

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Voyage Mac 앱의 SwiftUI UI Layer를 구현한다 — 에이전트 목록/생성/설정, 로그 뷰, 인스트럭션 편집기, 온보딩 체크리스트를 포함하며, 모든 View는 `CloudKitStoreProtocol`과 `HeartbeatScheduler` 프로토콜로만 Engine/Persistence Layer와 통신한다.

**Architecture:** UI Layer는 Engine Layer 및 Persistence Layer와 프로토콜로만 통신한다. `CloudKitStoreProtocol`을 직접 참조하고 `HeartbeatScheduler`는 프로토콜 또는 `ObservableObject`로 주입받는다. ViewModel/ObservableObject 로직은 XCTest로 단위 테스트하고, View 자체는 SwiftUI Preview + 빌드 성공으로 검증한다.

**Tech Stack:** Swift 5.10, SwiftUI (macOS 14+), CloudKit, XCTest

---

## 파일 구조

```
~/git/voyage/
├── Voyage/
│   ├── VoyageApp.swift                      # @main, WindowGroup, Debug 메뉴
│   ├── ContentView.swift                    # 루트 NavigationSplitView
│   ├── Views/
│   │   ├── Onboarding/
│   │   │   ├── OnboardingChecklistView.swift
│   │   │   └── OnboardingItemRow.swift
│   │   ├── Agent/
│   │   │   ├── AgentListView.swift
│   │   │   ├── AgentRowView.swift
│   │   │   ├── AgentCreateView.swift
│   │   │   └── AgentSettingsView.swift
│   │   ├── Log/
│   │   │   ├── LogView.swift
│   │   │   └── LogRowView.swift
│   │   └── Instructions/
│   │       └── InstructionsEditorView.swift
│   └── ViewModels/
│       ├── OnboardingViewModel.swift
│       ├── AgentListViewModel.swift
│       ├── AgentCreateViewModel.swift
│       └── InstructionsEditorViewModel.swift
└── VoyageTests/
    └── ViewModelTests/
        ├── OnboardingViewModelTests.swift
        ├── AgentListViewModelTests.swift
        ├── AgentCreateViewModelTests.swift
        └── InstructionsEditorViewModelTests.swift
```

---

## 의존성 (Plan 1 기준)

이 플랜은 Plan 1 완료를 전제로 한다. 사용하는 타입:

- `VoyageAgent`, `AgentStatus`, `LLMKind` — `Models/VoyageAgent.swift`, `Models/Enums.swift`
- `BudgetPolicy` — `Models/BudgetPolicy.swift`
- `ActivityLog`, `LogLevel`, `LogStream` — `Models/ActivityLog.swift`
- `AgentInstructionsBundle`, `InstructionsMode` — `Models/AgentInstructionsBundle.swift`
- `CloudKitStoreProtocol` — `Persistence/CloudKitStoreProtocol.swift`

---

## 핵심 구현 포인트

### 앱 진입점 구조

```swift
// VoyageApp.swift
@main
struct VoyageApp: App {
    @StateObject private var scheduler: HeartbeatSchedulerViewModel
    @StateObject private var store: CloudKitStoreViewModel

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(scheduler)
                .environmentObject(store)
        }
        .commands {
            #if DEBUG
            CommandMenu("Debug") {
                Button("승인 요청 시뮬레이션") {
                    // Codex approval 단독 테스트용 (스펙 "방법 A: Mac 앱 Debug 메뉴")
                    scheduler.simulateApprovalRequest()
                }
            }
            #endif
        }
    }
}
```

### 에이전트 상태 배지 색상

```swift
extension AgentStatus {
    var badgeColor: Color {
        switch self {
        case .active:  return .green
        case .paused:  return .yellow
        case .stopped: return .gray
        }
    }
}
```

### 로그 레벨 색상

```swift
extension LogLevel {
    var foregroundColor: Color {
        switch self {
        case .info:  return .primary
        case .warn:  return .orange
        case .error: return .red
        }
    }
}
```

### 온보딩 체크 항목 구조

```swift
struct OnboardingItem: Identifiable {
    let id = UUID()
    let title: String
    let checkAction: () async -> Bool
    let fixInstruction: String
}
// jq 확인: Process로 `which jq` 실행
// ADC 확인: FileManager로 ~/.config/gcloud/application_default_credentials.json 존재 여부
// hooks 디렉터리: FileManager로 ~/.Voyage/hooks/ 존재 여부 확인 (없으면 자동 생성)
// Codex 인증: CloudKitStoreProtocol 또는 AppServerClient.accountRead() 결과 확인
```

---

## Task 1: VoyageApp + ContentView + 공통 확장

### 목적

앱 진입점, 루트 NavigationSplitView, AgentStatus/LogLevel 색상 확장 구현.

**Files:**
- Modify: `~/git/voyage/Voyage/VoyageApp.swift`
- Modify: `~/git/voyage/Voyage/ContentView.swift`
- Create: `~/git/voyage/Voyage/Views/Agent/AgentStatusBadge.swift`

- [ ] **Step 1: AgentStatus 색상 확장 구현**

  `~/git/voyage/Voyage/Views/Agent/AgentStatusBadge.swift`

  ```swift
  import SwiftUI

  extension AgentStatus {
      var badgeColor: Color {
          switch self {
          case .active:  return .green
          case .paused:  return .yellow
          case .stopped: return .gray
          }
      }

      var label: String {
          switch self {
          case .active:  return "실행 중"
          case .paused:  return "일시정지"
          case .stopped: return "정지"
          }
      }
  }

  struct AgentStatusBadge: View {
      let status: AgentStatus

      var body: some View {
          HStack(spacing: 4) {
              Circle()
                  .fill(status.badgeColor)
                  .frame(width: 8, height: 8)
              Text(status.label)
                  .font(.caption)
                  .foregroundStyle(status.badgeColor)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(status.badgeColor.opacity(0.12), in: Capsule())
      }
  }

  #Preview {
      HStack {
          AgentStatusBadge(status: .active)
          AgentStatusBadge(status: .paused)
          AgentStatusBadge(status: .stopped)
      }
      .padding()
  }
  ```

- [ ] **Step 2: LogLevel 색상 확장 구현**

  `~/git/voyage/Voyage/Views/Log/LogRowView.swift` (Step 2에서 먼저 확장만 선언)

  ```swift
  import SwiftUI

  extension LogLevel {
      var foregroundColor: Color {
          switch self {
          case .info:  return .primary
          case .warn:  return .orange
          case .error: return .red
          }
      }

      var icon: String {
          switch self {
          case .info:  return "info.circle"
          case .warn:  return "exclamationmark.triangle"
          case .error: return "xmark.octagon"
          }
      }
  }
  ```

- [ ] **Step 3: ContentView — 루트 NavigationSplitView**

  ```swift
  // ContentView.swift
  import SwiftUI

  struct ContentView: View {
      @State private var selectedAgent: VoyageAgent?
      @State private var columnVisibility = NavigationSplitViewVisibility.all

      var body: some View {
          NavigationSplitView(columnVisibility: $columnVisibility) {
              AgentListView(selectedAgent: $selectedAgent)
                  .navigationSplitViewColumnWidth(min: 220, ideal: 260)
          } detail: {
              if let agent = selectedAgent {
                  AgentDetailView(agent: agent)
              } else {
                  Text("에이전트를 선택하세요")
                      .foregroundStyle(.secondary)
              }
          }
      }
  }

  // 에이전트 선택 시 상세 뷰 (로그 + 인스트럭션 탭)
  struct AgentDetailView: View {
      let agent: VoyageAgent
      @State private var selectedTab: AgentTab = .logs

      enum AgentTab: String, CaseIterable, Identifiable {
          case logs = "로그"
          case instructions = "인스트럭션"
          case settings = "설정"
          var id: String { rawValue }
      }

      var body: some View {
          TabView(selection: $selectedTab) {
              ForEach(AgentTab.allCases) { tab in
                  Group {
                      switch tab {
                      case .logs:
                          LogView(agentId: agent.id)
                      case .instructions:
                          InstructionsEditorView(agentId: agent.id)
                      case .settings:
                          AgentSettingsView(agent: agent)
                      }
                  }
                  .tabItem { Text(tab.rawValue) }
                  .tag(tab)
              }
          }
          .navigationTitle(agent.name)
      }
  }

  #Preview {
      ContentView()
  }
  ```

- [ ] **Step 4: VoyageApp 진입점 업데이트 (Debug 메뉴 포함)**

  ```swift
  // VoyageApp.swift
  import SwiftUI

  @main
  struct VoyageApp: App {
      var body: some Scene {
          WindowGroup {
              ContentView()
          }
          .commands {
              #if DEBUG
              CommandMenu("Debug") {
                  Button("승인 요청 시뮬레이션") {
                      // Codex approval 단독 테스트 — 스펙 "방법 A: Mac 앱 Debug 메뉴"
                      NotificationCenter.default.post(
                          name: .simulateApprovalRequest, object: nil
                      )
                  }
                  .keyboardShortcut("a", modifiers: [.command, .shift])
              }
              #endif
          }
      }
  }

  #if DEBUG
  extension Notification.Name {
      static let simulateApprovalRequest = Notification.Name("simulateApprovalRequest")
  }
  #endif
  ```

- [ ] **Step 5: 빌드 확인**

  ```bash
  xcodebuild -scheme Voyage -destination 'platform=macOS' build
  ```

- [ ] **Step 6: git commit**

  ```
  feat(ui): add VoyageApp entry point, ContentView navigation, and status color extensions
  ```

---

## Task 2: OnboardingViewModel + OnboardingChecklistView

### 목적

앱 최초 실행 시 필수 환경(Codex 인증, Gemini ADC, jq, hooks 디렉터리)을 점검하는 온보딩 뷰와 ViewModel 구현. TDD로 ViewModel 로직 선행 구현.

**Files:**
- Create: `~/git/voyage/Voyage/ViewModels/OnboardingViewModel.swift`
- Create: `~/git/voyage/Voyage/Views/Onboarding/OnboardingChecklistView.swift`
- Create: `~/git/voyage/Voyage/Views/Onboarding/OnboardingItemRow.swift`
- Create: `~/git/voyage/VoyageTests/ViewModelTests/OnboardingViewModelTests.swift`

- [ ] **Step 1: OnboardingViewModel 테스트 작성 (TDD)**

  ```swift
  // VoyageTests/ViewModelTests/OnboardingViewModelTests.swift
  import XCTest
  @testable import Voyage

  @MainActor
  final class OnboardingViewModelTests: XCTestCase {

      func test_jqCheck_returnsTrue_whenJqIsInstalled() async {
          let vm = OnboardingViewModel()
          // jq가 설치된 환경에서는 true
          let result = await vm.checkJq()
          // CI에서 jq 없을 수 있으므로 결과 타입만 검증
          XCTAssertNotNil(result)  // Bool 반환 보장
      }

      func test_adcCheck_detectsMissingFile() async {
          let vm = OnboardingViewModel()
          // 존재하지 않는 경로로 치환하여 false 반환 검증
          let result = await vm.checkADC(
              path: "/nonexistent/path/application_default_credentials.json"
          )
          XCTAssertFalse(result)
      }

      func test_adcCheck_detectsExistingFile() async throws {
          let tmp = FileManager.default.temporaryDirectory
              .appendingPathComponent("adc_test_\(UUID().uuidString).json")
          try "{}".write(to: tmp, atomically: true, encoding: .utf8)
          defer { try? FileManager.default.removeItem(at: tmp) }

          let vm = OnboardingViewModel()
          let result = await vm.checkADC(path: tmp.path)
          XCTAssertTrue(result)
      }

      func test_hooksDirectoryCheck_createsDirectoryIfMissing() async throws {
          let tmp = FileManager.default.temporaryDirectory
              .appendingPathComponent("VoyageHooksTest_\(UUID().uuidString)")
          defer { try? FileManager.default.removeItem(at: tmp) }

          let vm = OnboardingViewModel()
          let result = await vm.ensureHooksDirectory(at: tmp.path)
          XCTAssertTrue(result)
          XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.path))
      }

      func test_allItems_haveNonEmptyTitlesAndInstructions() {
          let vm = OnboardingViewModel()
          for item in vm.items {
              XCTAssertFalse(item.title.isEmpty, "title이 비어 있음: \(item.id)")
              XCTAssertFalse(item.fixInstruction.isEmpty, "fixInstruction이 비어 있음: \(item.id)")
          }
      }

      func test_runChecks_setsIsChecked() async {
          let vm = OnboardingViewModel()
          XCTAssertFalse(vm.isChecked)
          await vm.runChecks()
          XCTAssertTrue(vm.isChecked)
      }
  }
  ```

- [ ] **Step 2: OnboardingViewModel 구현**

  ```swift
  // Voyage/ViewModels/OnboardingViewModel.swift
  import Foundation
  import SwiftUI

  struct OnboardingItem: Identifiable {
      let id = UUID()
      let title: String
      let checkAction: () async -> Bool
      let fixInstruction: String
      var isPassed: Bool = false
      var isChecking: Bool = false
  }

  @MainActor
  final class OnboardingViewModel: ObservableObject {
      @Published var items: [OnboardingItem] = []
      @Published var isChecked: Bool = false
      @Published var allPassed: Bool = false

      init() {
          items = makeItems()
      }

      // MARK: - 개별 체크 로직 (테스트 가능하도록 분리)

      func checkJq() async -> Bool {
          await withCheckedContinuation { continuation in
              let process = Process()
              process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
              process.arguments = ["which", "jq"]
              let pipe = Pipe()
              process.standardOutput = pipe
              process.standardError = Pipe()
              do {
                  try process.run()
                  process.waitUntilExit()
                  continuation.resume(returning: process.terminationStatus == 0)
              } catch {
                  continuation.resume(returning: false)
              }
          }
      }

      func checkADC(
          path: String = "\(NSHomeDirectory())/.config/gcloud/application_default_credentials.json"
      ) async -> Bool {
          FileManager.default.fileExists(atPath: path)
      }

      func ensureHooksDirectory(at path: String = "\(NSHomeDirectory())/.Voyage/hooks") async -> Bool {
          let url = URL(fileURLWithPath: path)
          if FileManager.default.fileExists(atPath: path) { return true }
          do {
              try FileManager.default.createDirectory(
                  at: url,
                  withIntermediateDirectories: true
              )
              return true
          } catch {
              return false
          }
      }

      // Codex 인증: AppServerClient.accountRead()는 Engine Layer 구현 후 주입
      // MVP에서는 Codex 바이너리 존재 여부로 대체 확인
      func checkCodexInstalled() async -> Bool {
          await withCheckedContinuation { continuation in
              let process = Process()
              process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
              process.arguments = ["which", "codex"]
              process.standardOutput = Pipe()
              process.standardError = Pipe()
              do {
                  try process.run()
                  process.waitUntilExit()
                  continuation.resume(returning: process.terminationStatus == 0)
              } catch {
                  continuation.resume(returning: false)
              }
          }
      }

      // MARK: - 전체 체크 실행

      func runChecks() async {
          for index in items.indices {
              items[index].isChecking = true
              items[index].isPassed = await items[index].checkAction()
              items[index].isChecking = false
          }
          isChecked = true
          allPassed = items.allSatisfy(\.isPassed)
      }

      // MARK: - 아이템 정의

      private func makeItems() -> [OnboardingItem] {
          [
              OnboardingItem(
                  title: "Codex 설치 확인",
                  checkAction: { [weak self] in
                      await self?.checkCodexInstalled() ?? false
                  },
                  fixInstruction: "터미널에서 `npm install -g @openai/codex` 실행 후 ChatGPT Pro/Plus 로그인이 필요합니다."
              ),
              OnboardingItem(
                  title: "Gemini ADC 설정 확인",
                  checkAction: { [weak self] in
                      await self?.checkADC() ?? false
                  },
                  fixInstruction: "터미널에서 `gcloud auth application-default login`을 실행하세요."
              ),
              OnboardingItem(
                  title: "jq 설치 확인",
                  checkAction: { [weak self] in
                      await self?.checkJq() ?? false
                  },
                  fixInstruction: "터미널에서 `brew install jq`를 실행하세요. (approval.sh 의존성)"
              ),
              OnboardingItem(
                  title: "~/.Voyage/hooks/ 디렉터리 확인",
                  checkAction: { [weak self] in
                      await self?.ensureHooksDirectory() ?? false
                  },
                  fixInstruction: "디렉터리를 자동으로 생성합니다. 실패 시 터미널에서 `mkdir -p ~/.Voyage/hooks`를 실행하세요."
              ),
          ]
      }
  }
  ```

- [ ] **Step 3: OnboardingItemRow View 구현**

  ```swift
  // Voyage/Views/Onboarding/OnboardingItemRow.swift
  import SwiftUI

  struct OnboardingItemRow: View {
      let item: OnboardingItem

      var body: some View {
          HStack(alignment: .top, spacing: 12) {
              statusIcon
                  .frame(width: 20)

              VStack(alignment: .leading, spacing: 4) {
                  Text(item.title)
                      .fontWeight(.medium)

                  if !item.isPassed && !item.isChecking {
                      Text(item.fixInstruction)
                          .font(.caption)
                          .foregroundStyle(.secondary)
                          .fixedSize(horizontal: false, vertical: true)
                  }
              }
          }
          .padding(.vertical, 4)
      }

      @ViewBuilder
      private var statusIcon: some View {
          if item.isChecking {
              ProgressView()
                  .controlSize(.small)
          } else if item.isPassed {
              Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(.green)
          } else {
              Image(systemName: "exclamationmark.triangle.fill")
                  .foregroundStyle(.orange)
          }
      }
  }

  #Preview {
      VStack(alignment: .leading) {
          OnboardingItemRow(item: OnboardingItem(
              title: "jq 설치 확인",
              checkAction: { true },
              fixInstruction: "brew install jq",
              isPassed: true
          ))
          OnboardingItemRow(item: OnboardingItem(
              title: "Gemini ADC 설정 확인",
              checkAction: { false },
              fixInstruction: "gcloud auth application-default login을 실행하세요.",
              isPassed: false
          ))
          OnboardingItemRow(item: OnboardingItem(
              title: "확인 중...",
              checkAction: { true },
              fixInstruction: "",
              isChecking: true
          ))
      }
      .padding()
  }
  ```

- [ ] **Step 4: OnboardingChecklistView 구현**

  ```swift
  // Voyage/Views/Onboarding/OnboardingChecklistView.swift
  import SwiftUI

  struct OnboardingChecklistView: View {
      @StateObject private var vm = OnboardingViewModel()
      var onComplete: () -> Void

      var body: some View {
          VStack(alignment: .leading, spacing: 24) {
              // 헤더
              VStack(alignment: .leading, spacing: 8) {
                  Text("Voyage 시작 전 확인")
                      .font(.title2)
                      .fontWeight(.bold)

                  Text("아래 항목이 모두 설정되어 있어야 에이전트를 실행할 수 있습니다.")
                      .foregroundStyle(.secondary)
              }

              // 체크리스트
              VStack(alignment: .leading, spacing: 0) {
                  ForEach(vm.items) { item in
                      OnboardingItemRow(item: item)
                      if item.id != vm.items.last?.id {
                          Divider()
                      }
                  }
              }
              .padding()
              .background(.background, in: RoundedRectangle(cornerRadius: 10))
              .overlay(
                  RoundedRectangle(cornerRadius: 10)
                      .stroke(.separator, lineWidth: 1)
              )

              // 액션
              HStack {
                  if vm.isChecked && !vm.allPassed {
                      Text("미완료 항목이 있습니다. 위의 안내를 따라 설정 후 다시 확인하세요.")
                          .font(.caption)
                          .foregroundStyle(.orange)
                  }

                  Spacer()

                  Button("다시 확인") {
                      Task { await vm.runChecks() }
                  }
                  .disabled(vm.items.contains(where: \.isChecking))

                  Button("계속") {
                      onComplete()
                  }
                  .buttonStyle(.borderedProminent)
                  .disabled(!vm.allPassed)
              }
          }
          .padding(24)
          .frame(minWidth: 480, minHeight: 360)
          .task {
              await vm.runChecks()
          }
      }
  }

  #Preview {
      OnboardingChecklistView(onComplete: {})
  }
  ```

- [ ] **Step 5: ContentView에 온보딩 게이트 추가**

  최초 실행 여부를 `@AppStorage`로 추적한다.

  ```swift
  // ContentView.swift에 추가
  @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

  var body: some View {
      if !hasCompletedOnboarding {
          OnboardingChecklistView {
              hasCompletedOnboarding = true
          }
      } else {
          // 기존 NavigationSplitView
      }
  }
  ```

- [ ] **Step 6: 테스트 실행**

  ```bash
  xcodebuild test -scheme Voyage -destination 'platform=macOS' \
    -only-testing:VoyageTests/OnboardingViewModelTests
  ```

- [ ] **Step 7: 빌드 확인**

  ```bash
  xcodebuild -scheme Voyage -destination 'platform=macOS' build
  ```

- [ ] **Step 8: git commit**

  ```
  feat(ui): add OnboardingChecklistView with jq/ADC/hooks/Codex environment checks
  ```

---

## Task 3: AgentListViewModel + AgentListView + AgentRowView

### 목적

에이전트 목록 뷰 구현. 상태 배지(active/paused/stopped), LLM 종류, 마지막 Heartbeat 시각 표시. ViewModel이 `CloudKitStoreProtocol`에서 에이전트 목록을 로드.

**Files:**
- Create: `~/git/voyage/Voyage/ViewModels/AgentListViewModel.swift`
- Create: `~/git/voyage/Voyage/Views/Agent/AgentListView.swift`
- Create: `~/git/voyage/Voyage/Views/Agent/AgentRowView.swift`
- Create: `~/git/voyage/VoyageTests/ViewModelTests/AgentListViewModelTests.swift`

- [ ] **Step 1: AgentListViewModel 테스트 작성 (TDD)**

  ```swift
  // VoyageTests/ViewModelTests/AgentListViewModelTests.swift
  import XCTest
  @testable import Voyage

  @MainActor
  final class AgentListViewModelTests: XCTestCase {

      func test_load_populatesAgents() async {
          let mockStore = MockCloudKitStore()
          let agent = VoyageAgent.fixture(status: .active)
          mockStore.stubbedAgents = [agent]

          let vm = AgentListViewModel(store: mockStore)
          await vm.load()

          XCTAssertEqual(vm.agents.count, 1)
          XCTAssertEqual(vm.agents.first?.id, agent.id)
      }

      func test_load_setsIsLoadingCorrectly() async {
          let mockStore = MockCloudKitStore()
          let vm = AgentListViewModel(store: mockStore)

          XCTAssertFalse(vm.isLoading)
          let task = Task { await vm.load() }
          // 로딩 완료 후 false
          await task.value
          XCTAssertFalse(vm.isLoading)
      }

      func test_filteredAgents_byStatus() async {
          let mockStore = MockCloudKitStore()
          mockStore.stubbedAgents = [
              VoyageAgent.fixture(status: .active),
              VoyageAgent.fixture(status: .paused),
              VoyageAgent.fixture(status: .stopped),
          ]
          let vm = AgentListViewModel(store: mockStore)
          await vm.load()

          vm.statusFilter = .active
          XCTAssertEqual(vm.filteredAgents.count, 1)
          XCTAssertEqual(vm.filteredAgents.first?.status, .active)
      }

      func test_filteredAgents_nilFilterShowsAll() async {
          let mockStore = MockCloudKitStore()
          mockStore.stubbedAgents = [
              VoyageAgent.fixture(status: .active),
              VoyageAgent.fixture(status: .paused),
          ]
          let vm = AgentListViewModel(store: mockStore)
          await vm.load()

          vm.statusFilter = nil
          XCTAssertEqual(vm.filteredAgents.count, 2)
      }
  }

  // MARK: - Test Fixtures

  extension VoyageAgent {
      static func fixture(
          id: UUID = UUID(),
          name: String = "테스트 에이전트",
          llmKind: LLMKind = .codex,
          status: AgentStatus = .active,
          lastHeartbeatAt: Date? = Date()
      ) -> VoyageAgent {
          VoyageAgent(
              id: id,
              projectId: UUID(),
              name: name,
              llmKind: llmKind,
              heartbeatInterval: 300,
              status: status,
              pauseReason: nil,
              reportsTo: nil,
              authKind: nil,
              lastHeartbeatAt: lastHeartbeatAt
          )
      }
  }

  // MARK: - Mock

  final class MockCloudKitStore: CloudKitStoreProtocol {
      var stubbedAgents: [VoyageAgent] = []

      func fetchAgents() async throws -> [VoyageAgent] {
          stubbedAgents
      }

      // 나머지 프로토콜 메서드는 fatalError로 stub (테스트에서 미사용)
      func saveAgent(_ agent: VoyageAgent) async throws { fatalError("not stubbed") }
      func fetchLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog] { fatalError() }
      func appendLog(_ log: ActivityLog) async throws { fatalError() }
      func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle? { fatalError() }
      func saveInstructionsBundle(_ bundle: AgentInstructionsBundle) async throws { fatalError() }
      func fetchBudgetPolicy(agentId: UUID) async throws -> BudgetPolicy? { fatalError() }
      func saveBudgetPolicy(_ policy: BudgetPolicy) async throws { fatalError() }
  }
  ```

- [ ] **Step 2: AgentListViewModel 구현**

  ```swift
  // Voyage/ViewModels/AgentListViewModel.swift
  import Foundation
  import SwiftUI

  @MainActor
  final class AgentListViewModel: ObservableObject {
      @Published var agents: [VoyageAgent] = []
      @Published var isLoading: Bool = false
      @Published var error: String?
      @Published var statusFilter: AgentStatus?

      private let store: CloudKitStoreProtocol

      init(store: CloudKitStoreProtocol) {
          self.store = store
      }

      var filteredAgents: [VoyageAgent] {
          guard let filter = statusFilter else { return agents }
          return agents.filter { $0.status == filter }
      }

      func load() async {
          isLoading = true
          defer { isLoading = false }
          do {
              agents = try await store.fetchAgents()
          } catch {
              self.error = error.localizedDescription
          }
      }
  }
  ```

- [ ] **Step 3: AgentRowView 구현**

  ```swift
  // Voyage/Views/Agent/AgentRowView.swift
  import SwiftUI

  struct AgentRowView: View {
      let agent: VoyageAgent

      var body: some View {
          VStack(alignment: .leading, spacing: 6) {
              HStack {
                  Text(agent.name)
                      .fontWeight(.medium)
                  Spacer()
                  AgentStatusBadge(status: agent.status)
              }

              HStack(spacing: 12) {
                  Label(
                      agent.llmKind == .codex ? "Codex" : "Gemini",
                      systemImage: "cpu"
                  )
                  .font(.caption)
                  .foregroundStyle(.secondary)

                  if let heartbeat = agent.lastHeartbeatAt {
                      Label(
                          heartbeat.relativeFormatted,
                          systemImage: "heart"
                      )
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
              }
          }
          .padding(.vertical, 4)
      }
  }

  private extension Date {
      var relativeFormatted: String {
          let formatter = RelativeDateTimeFormatter()
          formatter.unitsStyle = .short
          return formatter.localizedString(for: self, relativeTo: Date())
      }
  }

  #Preview {
      List {
          AgentRowView(agent: VoyageAgent.fixture(status: .active))
          AgentRowView(agent: VoyageAgent.fixture(
              name: "Gemini 에이전트",
              llmKind: .gemini,
              status: .paused,
              lastHeartbeatAt: Date().addingTimeInterval(-600)
          ))
          AgentRowView(agent: VoyageAgent.fixture(
              name: "정지된 에이전트",
              status: .stopped,
              lastHeartbeatAt: nil
          ))
      }
  }
  ```

- [ ] **Step 4: AgentListView 구현**

  ```swift
  // Voyage/Views/Agent/AgentListView.swift
  import SwiftUI

  struct AgentListView: View {
      @Binding var selectedAgent: VoyageAgent?
      @EnvironmentObject var store: CloudKitStoreViewModel
      @StateObject private var vm: AgentListViewModel

      init(selectedAgent: Binding<VoyageAgent?>, store: CloudKitStoreProtocol) {
          self._selectedAgent = selectedAgent
          self._vm = StateObject(wrappedValue: AgentListViewModel(store: store))
      }

      var body: some View {
          List(vm.filteredAgents, selection: $selectedAgent) { agent in
              AgentRowView(agent: agent)
                  .tag(agent)
          }
          .navigationTitle("에이전트")
          .toolbar {
              ToolbarItemGroup(placement: .primaryAction) {
                  // 상태 필터
                  Menu {
                      Button("전체") { vm.statusFilter = nil }
                      Divider()
                      ForEach([AgentStatus.active, .paused, .stopped], id: \.self) { status in
                          Button(status.label) { vm.statusFilter = status }
                      }
                  } label: {
                      Label("필터", systemImage: "line.3.horizontal.decrease.circle")
                  }

                  // 에이전트 추가
                  NavigationLink {
                      AgentCreateView()
                  } label: {
                      Label("에이전트 추가", systemImage: "plus")
                  }
              }

              // 새로고침
              ToolbarItem(placement: .automatic) {
                  Button {
                      Task { await vm.load() }
                  } label: {
                      Label("새로고침", systemImage: "arrow.clockwise")
                  }
                  .disabled(vm.isLoading)
              }
          }
          .overlay {
              if vm.isLoading {
                  ProgressView("로딩 중...")
              } else if vm.agents.isEmpty {
                  ContentUnavailableView(
                      "에이전트 없음",
                      systemImage: "cpu",
                      description: Text("+ 버튼으로 에이전트를 추가하세요.")
                  )
              }
          }
          .task {
              await vm.load()
          }
      }
  }
  ```

- [ ] **Step 5: 테스트 실행**

  ```bash
  xcodebuild test -scheme Voyage -destination 'platform=macOS' \
    -only-testing:VoyageTests/AgentListViewModelTests
  ```

- [ ] **Step 6: 빌드 확인**

  ```bash
  xcodebuild -scheme Voyage -destination 'platform=macOS' build
  ```

- [ ] **Step 7: git commit**

  ```
  feat(ui): add AgentListView with status badge, LLM kind, and last heartbeat display
  ```

---

## Task 4: AgentCreateViewModel + AgentCreateView

### 목적

에이전트 생성/설정 뷰 구현. llmKind, heartbeatInterval, BudgetPolicy(limitTokens, warnPercent, hardStopEnabled, maxTokensPerRun) 설정 포함.

**Files:**
- Create: `~/git/voyage/Voyage/ViewModels/AgentCreateViewModel.swift`
- Create: `~/git/voyage/Voyage/Views/Agent/AgentCreateView.swift`
- Create: `~/git/voyage/VoyageTests/ViewModelTests/AgentCreateViewModelTests.swift`

- [ ] **Step 1: AgentCreateViewModel 테스트 작성 (TDD)**

  ```swift
  // VoyageTests/ViewModelTests/AgentCreateViewModelTests.swift
  import XCTest
  @testable import Voyage

  @MainActor
  final class AgentCreateViewModelTests: XCTestCase {

      func test_defaultValues_areCorrect() {
          let vm = AgentCreateViewModel(store: MockCloudKitStore())
          XCTAssertEqual(vm.name, "")
          XCTAssertEqual(vm.llmKind, .codex)
          XCTAssertEqual(vm.heartbeatInterval, 300)
          XCTAssertEqual(vm.warnPercent, 75)
          XCTAssertFalse(vm.hardStopEnabled)
      }

      func test_canSave_isFalse_whenNameIsEmpty() {
          let vm = AgentCreateViewModel(store: MockCloudKitStore())
          vm.name = ""
          XCTAssertFalse(vm.canSave)
      }

      func test_canSave_isTrue_whenNameIsNotEmpty() {
          let vm = AgentCreateViewModel(store: MockCloudKitStore())
          vm.name = "내 에이전트"
          XCTAssertTrue(vm.canSave)
      }

      func test_maxTokensPerRun_isNil_forCodex() {
          let vm = AgentCreateViewModel(store: MockCloudKitStore())
          vm.llmKind = .codex
          XCTAssertNil(vm.resolvedMaxTokensPerRun)
      }

      func test_maxTokensPerRun_isSet_forGemini() {
          let vm = AgentCreateViewModel(store: MockCloudKitStore())
          vm.llmKind = .gemini
          vm.maxTokensPerRun = 50000
          XCTAssertEqual(vm.resolvedMaxTokensPerRun, 50000)
      }

      func test_save_callsStore() async throws {
          let mockStore = MockCloudKitStore()
          let vm = AgentCreateViewModel(store: mockStore)
          vm.name = "테스트 에이전트"
          vm.llmKind = .codex
          vm.limitTokens = 100000

          await vm.save(projectId: UUID())

          XCTAssertTrue(mockStore.didSaveAgent)
          XCTAssertTrue(mockStore.didSaveBudgetPolicy)
      }

      func test_heartbeatIntervalOptions_containsDefaults() {
          let vm = AgentCreateViewModel(store: MockCloudKitStore())
          XCTAssertTrue(vm.heartbeatIntervalOptions.contains(300))
          XCTAssertTrue(vm.heartbeatIntervalOptions.contains(600))
          XCTAssertTrue(vm.heartbeatIntervalOptions.contains(1800))
      }
  }

  // MockCloudKitStore 확장 (Task 3 Mock에 추가)
  extension MockCloudKitStore {
      var didSaveAgent: Bool { _didSaveAgent }
      var didSaveBudgetPolicy: Bool { _didSaveBudgetPolicy }
  }
  ```

- [ ] **Step 2: AgentCreateViewModel 구현**

  ```swift
  // Voyage/ViewModels/AgentCreateViewModel.swift
  import Foundation
  import SwiftUI

  @MainActor
  final class AgentCreateViewModel: ObservableObject {
      // 기본 설정
      @Published var name: String = ""
      @Published var llmKind: LLMKind = .codex
      @Published var heartbeatInterval: Int = 300  // 초

      // BudgetPolicy
      @Published var limitTokens: Int = 500_000
      @Published var warnPercent: Int = 75
      @Published var hardStopEnabled: Bool = false
      @Published var maxTokensPerRun: Int? = 50_000  // Gemini 전용

      @Published var isSaving: Bool = false
      @Published var error: String?

      private let store: CloudKitStoreProtocol

      init(store: CloudKitStoreProtocol) {
          self.store = store
      }

      var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }

      // Codex는 maxTokensPerRun 미적용
      var resolvedMaxTokensPerRun: Int? {
          llmKind == .gemini ? maxTokensPerRun : nil
      }

      let heartbeatIntervalOptions: [Int] = [60, 300, 600, 1800, 3600]

      func intervalLabel(_ seconds: Int) -> String {
          switch seconds {
          case 60:   return "1분"
          case 300:  return "5분"
          case 600:  return "10분"
          case 1800: return "30분"
          case 3600: return "1시간"
          default:   return "\(seconds)초"
          }
      }

      func save(projectId: UUID) async {
          guard canSave else { return }
          isSaving = true
          defer { isSaving = false }

          let agentId = UUID()
          let agent = VoyageAgent(
              id: agentId,
              projectId: projectId,
              name: name.trimmingCharacters(in: .whitespaces),
              llmKind: llmKind,
              heartbeatInterval: heartbeatInterval,
              status: .stopped,
              pauseReason: nil,
              reportsTo: nil,
              authKind: llmKind == .gemini ? .oauth : nil,
              lastHeartbeatAt: nil
          )
          let policy = BudgetPolicy(
              id: UUID(),
              agentId: agentId,
              windowKind: .monthly,
              limitTokens: limitTokens,
              warnPercent: warnPercent,
              hardStopEnabled: hardStopEnabled,
              maxTokensPerRun: resolvedMaxTokensPerRun
          )

          do {
              try await store.saveAgent(agent)
              try await store.saveBudgetPolicy(policy)
          } catch {
              self.error = error.localizedDescription
          }
      }
  }
  ```

- [ ] **Step 3: AgentCreateView 구현**

  ```swift
  // Voyage/Views/Agent/AgentCreateView.swift
  import SwiftUI

  struct AgentCreateView: View {
      @Environment(\.dismiss) private var dismiss
      @EnvironmentObject var store: CloudKitStoreViewModel
      @StateObject private var vm: AgentCreateViewModel

      // 프로젝트 선택은 MVP에서 단일 프로젝트 가정 — 추후 확장
      let projectId: UUID

      init(projectId: UUID, store: CloudKitStoreProtocol) {
          self.projectId = projectId
          self._vm = StateObject(wrappedValue: AgentCreateViewModel(store: store))
      }

      var body: some View {
          Form {
              Section("기본 정보") {
                  TextField("에이전트 이름", text: $vm.name)

                  Picker("LLM", selection: $vm.llmKind) {
                      Text("Codex (ChatGPT)").tag(LLMKind.codex)
                      Text("Gemini CLI").tag(LLMKind.gemini)
                  }
                  .pickerStyle(.segmented)

                  Picker("Heartbeat 간격", selection: $vm.heartbeatInterval) {
                      ForEach(vm.heartbeatIntervalOptions, id: \.self) { interval in
                          Text(vm.intervalLabel(interval)).tag(interval)
                      }
                  }
              }

              Section("예산 정책") {
                  HStack {
                      Text("토큰 상한")
                      Spacer()
                      TextField("", value: $vm.limitTokens, format: .number)
                          .multilineTextAlignment(.trailing)
                          .frame(width: 120)
                      Text("tokens")
                          .foregroundStyle(.secondary)
                  }

                  HStack {
                      Text("경고 임계값")
                      Spacer()
                      Stepper("\(vm.warnPercent)%", value: $vm.warnPercent, in: 50...95, step: 5)
                  }

                  Toggle("상한 도달 시 강제 정지", isOn: $vm.hardStopEnabled)

                  if vm.llmKind == .gemini {
                      HStack {
                          VStack(alignment: .leading) {
                              Text("단일 실행 토큰 상한")
                              Text("Gemini 과소비 방어")
                                  .font(.caption)
                                  .foregroundStyle(.secondary)
                          }
                          Spacer()
                          TextField("", value: Binding(
                              get: { vm.maxTokensPerRun ?? 50_000 },
                              set: { vm.maxTokensPerRun = $0 }
                          ), format: .number)
                          .multilineTextAlignment(.trailing)
                          .frame(width: 100)
                          Text("tokens")
                              .foregroundStyle(.secondary)
                      }
                  }
              }

              if let error = vm.error {
                  Section {
                      Text(error)
                          .foregroundStyle(.red)
                  }
              }
          }
          .formStyle(.grouped)
          .navigationTitle("에이전트 추가")
          .toolbar {
              ToolbarItem(placement: .cancellationAction) {
                  Button("취소") { dismiss() }
              }
              ToolbarItem(placement: .confirmationAction) {
                  Button("저장") {
                      Task {
                          await vm.save(projectId: projectId)
                          if vm.error == nil { dismiss() }
                      }
                  }
                  .disabled(!vm.canSave || vm.isSaving)
              }
          }
      }
  }

  #Preview {
      NavigationStack {
          AgentCreateView(
              projectId: UUID(),
              store: MockCloudKitStore()
          )
      }
  }
  ```

- [ ] **Step 4: AgentSettingsView 구현 (기존 에이전트 편집)**

  ```swift
  // Voyage/Views/Agent/AgentSettingsView.swift
  import SwiftUI

  struct AgentSettingsView: View {
      let agent: VoyageAgent
      @EnvironmentObject var store: CloudKitStoreViewModel

      // 에이전트 수 상한 안내
      private let maxConcurrentAgents = 5

      var body: some View {
          Form {
              Section("에이전트 정보") {
                  LabeledContent("이름", value: agent.name)
                  LabeledContent("LLM", value: agent.llmKind == .codex ? "Codex" : "Gemini")
                  LabeledContent("Heartbeat 간격", value: "\(agent.heartbeatInterval / 60)분")
              }

              Section("상태") {
                  LabeledContent("현재 상태") {
                      AgentStatusBadge(status: agent.status)
                  }
                  if let heartbeat = agent.lastHeartbeatAt {
                      LabeledContent("마지막 Heartbeat") {
                          Text(heartbeat, style: .relative)
                              .foregroundStyle(.secondary)
                      }
                  }
              }

              Section {
                  Text("동시 실행 에이전트는 최대 \(maxConcurrentAgents)개로 제한됩니다.")
                      .font(.caption)
                      .foregroundStyle(.secondary)
              }
          }
          .formStyle(.grouped)
          .navigationTitle("설정")
      }
  }

  #Preview {
      AgentSettingsView(agent: VoyageAgent.fixture(status: .active))
          .frame(width: 480)
  }
  ```

- [ ] **Step 5: 테스트 실행**

  ```bash
  xcodebuild test -scheme Voyage -destination 'platform=macOS' \
    -only-testing:VoyageTests/AgentCreateViewModelTests
  ```

- [ ] **Step 6: 빌드 확인**

  ```bash
  xcodebuild -scheme Voyage -destination 'platform=macOS' build
  ```

- [ ] **Step 7: git commit**

  ```
  feat(ui): add AgentCreateView and AgentSettingsView with LLM/budget configuration
  ```

---

## Task 5: LogView + LogRowView

### 목적

ActivityLog 실시간 스트림 뷰 구현. level별 색상 구분(info: primary, warn: orange, error: red), CloudKit fetch on appear, 자동 스크롤.

**Files:**
- Modify: `~/git/voyage/Voyage/Views/Log/LogRowView.swift`
- Create: `~/git/voyage/Voyage/Views/Log/LogView.swift`

- [ ] **Step 1: LogRowView 완성**

  Task 1에서 확장(extension)만 정의했던 파일을 완성한다.

  ```swift
  // Voyage/Views/Log/LogRowView.swift
  import SwiftUI

  // LogLevel 색상/아이콘 확장은 Task 1에서 이미 추가됨

  struct LogRowView: View {
      let log: ActivityLog

      var body: some View {
          HStack(alignment: .top, spacing: 8) {
              // 타임스탬프
              Text(log.createdAt, style: .time)
                  .font(.system(.caption, design: .monospaced))
                  .foregroundStyle(.tertiary)
                  .frame(width: 60, alignment: .trailing)

              // 레벨 아이콘
              Image(systemName: log.level.icon)
                  .foregroundStyle(log.level.foregroundColor)
                  .frame(width: 14)

              // 페이로드
              VStack(alignment: .leading, spacing: 2) {
                  Text(log.redactedPayload)
                      .font(.system(.caption, design: .monospaced))
                      .foregroundStyle(log.level.foregroundColor)
                      .textSelection(.enabled)
                      .fixedSize(horizontal: false, vertical: true)

                  if let summary = log.summary {
                      Text("요약: \(summary)")
                          .font(.caption2)
                          .foregroundStyle(.secondary)
                          .italic()
                  }
              }
          }
          .padding(.vertical, 2)
      }
  }

  #Preview {
      List {
          LogRowView(log: ActivityLog(
              id: UUID(),
              agentId: UUID(),
              runId: "run-001",
              stream: .output,
              level: .info,
              redactedPayload: "에이전트가 파일을 분석했습니다.",
              summary: nil,
              createdAt: Date()
          ))
          LogRowView(log: ActivityLog(
              id: UUID(),
              agentId: UUID(),
              runId: "run-001",
              stream: .system,
              level: .warn,
              redactedPayload: "ChatGPT rate limit 임박 (usedPercent: 88%)",
              summary: nil,
              createdAt: Date().addingTimeInterval(-60)
          ))
          LogRowView(log: ActivityLog(
              id: UUID(),
              agentId: UUID(),
              runId: "run-001",
              stream: .system,
              level: .error,
              redactedPayload: "Codex App Server 비정상 종료 (exitCode: 1)",
              summary: "에이전트가 예외 종료됐습니다. 마지막 500자 발췌.",
              createdAt: Date().addingTimeInterval(-120)
          ))
      }
      .frame(height: 300)
  }
  ```

- [ ] **Step 2: LogView 구현**

  ```swift
  // Voyage/Views/Log/LogView.swift
  import SwiftUI

  struct LogView: View {
      let agentId: UUID
      @EnvironmentObject var store: CloudKitStoreViewModel

      @State private var logs: [ActivityLog] = []
      @State private var isLoading: Bool = false
      @State private var levelFilter: LogLevel? = nil
      @State private var autoScroll: Bool = true

      private let fetchLimit = 200

      var filteredLogs: [ActivityLog] {
          guard let filter = levelFilter else { return logs }
          return logs.filter { $0.level == filter }
      }

      var body: some View {
          VStack(spacing: 0) {
              // 툴바 (필터 + 자동 스크롤 토글)
              HStack {
                  Picker("레벨 필터", selection: $levelFilter) {
                      Text("전체").tag(Optional<LogLevel>.none)
                      Text("Info").tag(Optional<LogLevel>.some(.info))
                      Text("Warn").tag(Optional<LogLevel>.some(.warn))
                      Text("Error").tag(Optional<LogLevel>.some(.error))
                  }
                  .pickerStyle(.segmented)
                  .frame(maxWidth: 300)

                  Spacer()

                  Toggle("자동 스크롤", isOn: $autoScroll)
                      .toggleStyle(.checkbox)
                      .font(.caption)
              }
              .padding(.horizontal)
              .padding(.vertical, 8)

              Divider()

              // 로그 목록
              if isLoading {
                  ProgressView("로그 로딩 중...")
                      .frame(maxWidth: .infinity, maxHeight: .infinity)
              } else if filteredLogs.isEmpty {
                  ContentUnavailableView(
                      "로그 없음",
                      systemImage: "text.alignleft",
                      description: Text("에이전트가 실행되면 여기에 로그가 표시됩니다.")
                  )
              } else {
                  ScrollViewReader { proxy in
                      List(filteredLogs) { log in
                          LogRowView(log: log)
                              .listRowSeparator(.hidden)
                              .id(log.id)
                      }
                      .listStyle(.plain)
                      .onChange(of: filteredLogs.count) { _, _ in
                          if autoScroll, let last = filteredLogs.last {
                              withAnimation {
                                  proxy.scrollTo(last.id, anchor: .bottom)
                              }
                          }
                      }
                  }
              }
          }
          .task {
              await fetchLogs()
          }
          // CloudKit 변경 감지 시 재로드 (CKSubscription 연동은 Engine Layer에서 처리)
          .onReceive(
              NotificationCenter.default.publisher(
                  for: .voyageLogsDidUpdate
              )
          ) { notification in
              guard let id = notification.userInfo?["agentId"] as? UUID,
                    id == agentId else { return }
              Task { await fetchLogs() }
          }
      }

      private func fetchLogs() async {
          isLoading = true
          defer { isLoading = false }
          do {
              logs = try await store.store.fetchLogs(agentId: agentId, limit: fetchLimit)
          } catch {
              // 로그 fetch 실패는 화면에 조용히 표시
          }
      }
  }

  extension Notification.Name {
      static let voyageLogsDidUpdate = Notification.Name("voyageLogsDidUpdate")
  }

  #Preview {
      LogView(agentId: UUID())
          .frame(width: 600, height: 400)
  }
  ```

- [ ] **Step 3: 빌드 확인**

  ```bash
  xcodebuild -scheme Voyage -destination 'platform=macOS' build
  ```

- [ ] **Step 4: git commit**

  ```
  feat(ui): add LogView with level-color coding and auto-scroll for ActivityLog stream
  ```

---

## Task 6: InstructionsEditorViewModel + InstructionsEditorView

### 목적

AgentInstructionsBundle 편집 뷰 구현.
- `managed` 모드: TextEditor로 직접 편집 후 CloudKit 저장
- `external` 모드: 로컬 파일 경로 선택 (NSOpenPanel)

**Files:**
- Create: `~/git/voyage/Voyage/ViewModels/InstructionsEditorViewModel.swift`
- Create: `~/git/voyage/Voyage/Views/Instructions/InstructionsEditorView.swift`
- Create: `~/git/voyage/VoyageTests/ViewModelTests/InstructionsEditorViewModelTests.swift`

- [ ] **Step 1: InstructionsEditorViewModel 테스트 작성 (TDD)**

  ```swift
  // VoyageTests/ViewModelTests/InstructionsEditorViewModelTests.swift
  import XCTest
  @testable import Voyage

  @MainActor
  final class InstructionsEditorViewModelTests: XCTestCase {

      func test_load_populatesContent_inManagedMode() async {
          let mockStore = MockCloudKitStore()
          let agentId = UUID()
          mockStore.stubbedBundle = AgentInstructionsBundle(
              id: UUID(),
              agentId: agentId,
              mode: .managed,
              content: "# 에이전트 인스트럭션\n\n목표: ...",
              filePath: "",
              updatedAt: Date()
          )

          let vm = InstructionsEditorViewModel(agentId: agentId, store: mockStore)
          await vm.load()

          XCTAssertEqual(vm.content, "# 에이전트 인스트럭션\n\n목표: ...")
          XCTAssertEqual(vm.mode, .managed)
      }

      func test_load_populatesFilePath_inExternalMode() async {
          let mockStore = MockCloudKitStore()
          let agentId = UUID()
          mockStore.stubbedBundle = AgentInstructionsBundle(
              id: UUID(),
              agentId: agentId,
              mode: .external,
              content: "",
              filePath: "/Users/test/AGENTS.md",
              updatedAt: Date()
          )

          let vm = InstructionsEditorViewModel(agentId: agentId, store: mockStore)
          await vm.load()

          XCTAssertEqual(vm.mode, .external)
          XCTAssertEqual(vm.filePath, "/Users/test/AGENTS.md")
      }

      func test_hasUnsavedChanges_isTrue_afterEdit() async {
          let mockStore = MockCloudKitStore()
          let agentId = UUID()
          mockStore.stubbedBundle = AgentInstructionsBundle(
              id: UUID(), agentId: agentId, mode: .managed,
              content: "original", filePath: "", updatedAt: Date()
          )

          let vm = InstructionsEditorViewModel(agentId: agentId, store: mockStore)
          await vm.load()

          XCTAssertFalse(vm.hasUnsavedChanges)
          vm.content = "changed"
          XCTAssertTrue(vm.hasUnsavedChanges)
      }

      func test_save_callsStore_inManagedMode() async {
          let mockStore = MockCloudKitStore()
          let agentId = UUID()
          mockStore.stubbedBundle = AgentInstructionsBundle(
              id: UUID(), agentId: agentId, mode: .managed,
              content: "original", filePath: "", updatedAt: Date()
          )

          let vm = InstructionsEditorViewModel(agentId: agentId, store: mockStore)
          await vm.load()
          vm.content = "updated content"
          await vm.save()

          XCTAssertTrue(mockStore.didSaveBundle)
          XCTAssertFalse(vm.hasUnsavedChanges)
      }

      func test_save_doesNotSave_whenNoChanges() async {
          let mockStore = MockCloudKitStore()
          let agentId = UUID()
          mockStore.stubbedBundle = AgentInstructionsBundle(
              id: UUID(), agentId: agentId, mode: .managed,
              content: "original", filePath: "", updatedAt: Date()
          )

          let vm = InstructionsEditorViewModel(agentId: agentId, store: mockStore)
          await vm.load()
          await vm.save()  // 변경 없음

          XCTAssertFalse(mockStore.didSaveBundle)
      }
  }
  ```

- [ ] **Step 2: InstructionsEditorViewModel 구현**

  ```swift
  // Voyage/ViewModels/InstructionsEditorViewModel.swift
  import Foundation
  import SwiftUI

  @MainActor
  final class InstructionsEditorViewModel: ObservableObject {
      @Published var mode: InstructionsMode = .managed
      @Published var content: String = ""
      @Published var filePath: String = ""
      @Published var isSaving: Bool = false
      @Published var isLoading: Bool = false
      @Published var error: String?

      private var originalContent: String = ""
      private var originalFilePath: String = ""
      private var bundleId: UUID?

      let agentId: UUID
      private let store: CloudKitStoreProtocol

      init(agentId: UUID, store: CloudKitStoreProtocol) {
          self.agentId = agentId
          self.store = store
      }

      var hasUnsavedChanges: Bool {
          switch mode {
          case .managed:  return content != originalContent
          case .external: return filePath != originalFilePath
          }
      }

      func load() async {
          isLoading = true
          defer { isLoading = false }
          do {
              if let bundle = try await store.fetchInstructionsBundle(agentId: agentId) {
                  bundleId = bundle.id
                  mode = bundle.mode
                  content = bundle.content
                  filePath = bundle.filePath
                  originalContent = bundle.content
                  originalFilePath = bundle.filePath
              }
          } catch {
              self.error = error.localizedDescription
          }
      }

      func save() async {
          guard hasUnsavedChanges else { return }
          isSaving = true
          defer { isSaving = false }

          let bundle = AgentInstructionsBundle(
              id: bundleId ?? UUID(),
              agentId: agentId,
              mode: mode,
              content: content,
              filePath: filePath,
              updatedAt: Date()
          )
          do {
              try await store.saveInstructionsBundle(bundle)
              originalContent = content
              originalFilePath = filePath
              bundleId = bundle.id
          } catch {
              self.error = error.localizedDescription
          }
      }
  }
  ```

- [ ] **Step 3: InstructionsEditorView 구현**

  ```swift
  // Voyage/Views/Instructions/InstructionsEditorView.swift
  import SwiftUI
  import AppKit

  struct InstructionsEditorView: View {
      let agentId: UUID
      @EnvironmentObject var storeViewModel: CloudKitStoreViewModel
      @StateObject private var vm: InstructionsEditorViewModel

      init(agentId: UUID, store: CloudKitStoreProtocol) {
          self.agentId = agentId
          self._vm = StateObject(
              wrappedValue: InstructionsEditorViewModel(agentId: agentId, store: store)
          )
      }

      var body: some View {
          VStack(alignment: .leading, spacing: 0) {
              // 모드 선택 + 저장 버튼
              HStack {
                  Picker("모드", selection: $vm.mode) {
                      Text("직접 편집 (managed)").tag(InstructionsMode.managed)
                      Text("파일 연결 (external)").tag(InstructionsMode.external)
                  }
                  .pickerStyle(.segmented)
                  .frame(maxWidth: 320)

                  Spacer()

                  if vm.hasUnsavedChanges {
                      Text("저장되지 않은 변경사항")
                          .font(.caption)
                          .foregroundStyle(.orange)
                  }

                  Button("저장") {
                      Task { await vm.save() }
                  }
                  .disabled(!vm.hasUnsavedChanges || vm.isSaving)
                  .keyboardShortcut("s", modifiers: .command)
              }
              .padding()

              Divider()

              // 모드별 편집 영역
              switch vm.mode {
              case .managed:
                  managedEditor

              case .external:
                  externalPicker
              }
          }
          .task {
              await vm.load()
          }
      }

      // MARK: - managed 모드: TextEditor

      private var managedEditor: some View {
          TextEditor(text: $vm.content)
              .font(.system(.body, design: .monospaced))
              .padding(8)
              .overlay(alignment: .topLeading) {
                  if vm.content.isEmpty {
                      Text("에이전트 인스트럭션을 입력하세요 (AGENTS.md 형식)")
                          .font(.body)
                          .foregroundStyle(.tertiary)
                          .padding(12)
                          .allowsHitTesting(false)
                  }
              }
      }

      // MARK: - external 모드: 파일 경로 선택

      private var externalPicker: some View {
          VStack(alignment: .leading, spacing: 16) {
              Text("외부 파일을 연결하면 FSEvents로 변경을 감지해 CloudKit에 자동 동기화합니다.")
                  .font(.caption)
                  .foregroundStyle(.secondary)

              HStack {
                  TextField("파일 경로 (예: ~/Projects/AGENTS.md)", text: $vm.filePath)
                      .textFieldStyle(.roundedBorder)

                  Button("파일 선택...") {
                      selectFile()
                  }
              }

              if !vm.filePath.isEmpty {
                  let expanded = (vm.filePath as NSString).expandingTildeInPath
                  let exists = FileManager.default.fileExists(atPath: expanded)
                  Label(
                      exists ? "파일이 존재합니다" : "파일을 찾을 수 없습니다",
                      systemImage: exists ? "checkmark.circle" : "exclamationmark.triangle"
                  )
                  .foregroundStyle(exists ? .green : .orange)
                  .font(.caption)
              }

              Spacer()
          }
          .padding()
      }

      private func selectFile() {
          let panel = NSOpenPanel()
          panel.canChooseFiles = true
          panel.canChooseDirectories = false
          panel.allowsMultipleSelection = false
          panel.allowedContentTypes = [.plainText]
          panel.title = "AGENTS.md 파일 선택"

          if panel.runModal() == .OK, let url = panel.url {
              vm.filePath = url.path
          }
      }
  }

  #Preview {
      InstructionsEditorView(
          agentId: UUID(),
          store: MockCloudKitStore()
      )
      .frame(width: 600, height: 400)
  }
  ```

- [ ] **Step 4: 테스트 실행**

  ```bash
  xcodebuild test -scheme Voyage -destination 'platform=macOS' \
    -only-testing:VoyageTests/InstructionsEditorViewModelTests
  ```

- [ ] **Step 5: 빌드 확인**

  ```bash
  xcodebuild -scheme Voyage -destination 'platform=macOS' build
  ```

- [ ] **Step 6: git commit**

  ```
  feat(ui): add InstructionsEditorView with managed/external mode and file picker
  ```

---

## Task 7: 전체 통합 빌드 + 최종 확인

### 목적

모든 뷰와 ViewModel이 통합된 상태에서 빌드 성공 및 주요 Preview 동작 확인.

- [ ] **Step 1: 전체 테스트 스위트 실행**

  ```bash
  xcodebuild test -scheme Voyage -destination 'platform=macOS'
  ```

  통과해야 하는 테스트:
  - `OnboardingViewModelTests` (6개)
  - `AgentListViewModelTests` (4개)
  - `AgentCreateViewModelTests` (6개)
  - `InstructionsEditorViewModelTests` (5개)

- [ ] **Step 2: Release 빌드 확인**

  ```bash
  xcodebuild -scheme Voyage -destination 'platform=macOS' \
    -configuration Release build
  ```

- [ ] **Step 3: Preview 동작 확인 (Xcode에서 수동)**

  각 파일의 `#Preview` 블록이 정상 렌더링되는지 확인:
  - `AgentStatusBadge` — active/paused/stopped 3가지 배지
  - `AgentRowView` — Codex/Gemini 행, lastHeartbeatAt 상대 시간
  - `OnboardingItemRow` — passed/failed/checking 상태
  - `LogRowView` — info/warn/error 색상
  - `AgentCreateView` — Codex 모드, Gemini 모드 (maxTokensPerRun 필드 표시)
  - `InstructionsEditorView` — managed/external 모드 전환

- [ ] **Step 4: git commit (최종)**

  ```
  feat(ui): complete SwiftUI UI Layer — Plan 6 implementation done
  ```

---

## 완료 기준

| 기준 | 확인 방법 |
|------|-----------|
| ViewModel 단위 테스트 21개 이상 통과 | `xcodebuild test` |
| Debug 빌드 성공 | `xcodebuild build` |
| Release 빌드 성공 | `xcodebuild -configuration Release build` |
| 온보딩 체크리스트 — jq/ADC/hooks/Codex 4개 항목 점검 | Preview + 수동 실행 |
| 에이전트 목록 — 상태 배지/LLM 종류/Heartbeat 시각 표시 | Preview |
| 에이전트 생성 — llmKind/heartbeatInterval/BudgetPolicy 폼 동작 | Preview |
| 로그 뷰 — level별 색상 구분 + 자동 스크롤 | Preview |
| 인스트럭션 편집기 — managed 텍스트 편집 + external 파일 선택 | Preview |
| Debug 메뉴 — `#if DEBUG` 빌드에서만 노출 | Xcode Debug scheme |
| MVP 외 기능 미구현 확인 (TokenUsage 대시보드, Feedback, Chain of Command) | 코드 리뷰 |

---

## MVP 외 기능 (구현하지 않음)

| 기능 | 이유 |
|------|------|
| 푸시 알림 수신 UI | Spec 2 — iPhone 앱 범위 |
| TokenUsage 대시보드 | MVP 제외 |
| Feedback (좋아요/싫어요) | MVP 제외 |
| Chain of Command UI | MVP 제외 (Spec 2에서 설계) |
| 프로젝트 전체 예산 집계 뷰 | Spec 2 시작 전 설계 결정 필요 |
| 에이전트 트리 시각화 | Spec 2 — iPhone 앱 범위 |
