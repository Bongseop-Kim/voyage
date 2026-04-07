import XCTest
@testable import Voyage

@MainActor
final class AgentCreateViewModelTests: XCTestCase {

    func test_defaultValues_areCorrect() async {
        let vm = AgentCreateViewModel(store: ViewModelMockStore())
        XCTAssertEqual(vm.name, "")
        XCTAssertEqual(vm.llmKind, .codex)
        XCTAssertEqual(vm.heartbeatInterval, 300)
        XCTAssertEqual(vm.warnPercent, 75)
        XCTAssertFalse(vm.hardStopEnabled)
    }

    func test_canSave_isFalse_whenNameIsEmpty() async {
        let vm = AgentCreateViewModel(store: ViewModelMockStore())
        vm.name = ""
        XCTAssertFalse(vm.canSave)
    }

    func test_canSave_isFalse_whenNameIsWhitespaceOnly() async {
        let vm = AgentCreateViewModel(store: ViewModelMockStore())
        vm.name = "   "
        XCTAssertFalse(vm.canSave)
    }

    func test_canSave_isTrue_whenNameIsNotEmpty() async {
        let vm = AgentCreateViewModel(store: ViewModelMockStore())
        vm.name = "내 에이전트"
        XCTAssertTrue(vm.canSave)
    }

    func test_maxTokensPerRun_isNil_forCodex() async {
        let vm = AgentCreateViewModel(store: ViewModelMockStore())
        vm.llmKind = .codex
        XCTAssertNil(vm.resolvedMaxTokensPerRun)
    }

    func test_maxTokensPerRun_isSet_forGemini() async {
        let vm = AgentCreateViewModel(store: ViewModelMockStore())
        vm.llmKind = .gemini
        vm.maxTokensPerRun = 50000
        XCTAssertEqual(vm.resolvedMaxTokensPerRun, 50000)
    }

    func test_save_callsStore() async throws {
        let mockStore = ViewModelMockStore()
        let vm = AgentCreateViewModel(store: mockStore)
        vm.name = "테스트 에이전트"
        vm.llmKind = .codex
        vm.limitTokens = 100000

        await vm.save(projectId: UUID())

        XCTAssertTrue(mockStore.didSaveAgent)
        XCTAssertTrue(mockStore.didSaveBudgetPolicy)
    }

    func test_heartbeatIntervalOptions_containsDefaults() async {
        let vm = AgentCreateViewModel(store: ViewModelMockStore())
        XCTAssertTrue(vm.heartbeatIntervalOptions.contains(300))
        XCTAssertTrue(vm.heartbeatIntervalOptions.contains(600))
        XCTAssertTrue(vm.heartbeatIntervalOptions.contains(1800))
    }
}
