import XCTest
@testable import Voyage

@MainActor
final class AgentListViewModelTests: XCTestCase {

    func test_load_populatesAgents() async {
        let mockStore = ViewModelMockStore()
        let agent = VoyageAgent.fixture(status: .active)
        mockStore.stubbedAgents = [agent]

        let vm = AgentListViewModel(store: mockStore)
        await vm.load()

        XCTAssertEqual(vm.agents.count, 1)
        XCTAssertEqual(vm.agents.first?.id, agent.id)
    }

    func test_load_setsIsLoadingCorrectly() async {
        let mockStore = ViewModelMockStore()
        let vm = AgentListViewModel(store: mockStore)

        XCTAssertFalse(vm.isLoading)
        let task = Task { await vm.load() }
        await Task.yield()
        XCTAssertTrue(vm.isLoading)
        await task.value
        XCTAssertFalse(vm.isLoading)
    }

    func test_filteredAgents_byStatus() async {
        let mockStore = ViewModelMockStore()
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
        let mockStore = ViewModelMockStore()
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
