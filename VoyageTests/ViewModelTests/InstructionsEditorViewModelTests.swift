import XCTest
@testable import Voyage

@MainActor
final class InstructionsEditorViewModelTests: XCTestCase {

    func test_load_populatesContent_inManagedMode() async {
        let mockStore = ViewModelMockStore()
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
        let mockStore = ViewModelMockStore()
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
        let mockStore = ViewModelMockStore()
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
        let mockStore = ViewModelMockStore()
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
        let mockStore = ViewModelMockStore()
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
