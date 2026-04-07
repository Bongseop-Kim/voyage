import Foundation
import Combine
import SwiftUI

@MainActor
final class AgentListViewModel: ObservableObject {
    @Published var agents: [VoyageAgent] = []
    @Published var isLoading: Bool = false
    @Published var error: String?
    @Published var statusFilter: AgentStatus?

    let store: CloudKitStoreProtocol

    init(store: CloudKitStoreProtocol) {
        self.store = store
    }

    var filteredAgents: [VoyageAgent] {
        guard let filter = statusFilter else { return agents }
        return agents.filter { $0.status == filter }
    }

    func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            // MVP: 모든 프로젝트의 에이전트를 합쳐서 표시
            let projects = try await store.fetchAllProjects()
            var allAgents: [VoyageAgent] = []
            for project in projects {
                let projectAgents = try await store.fetchAgents(projectId: project.id)
                allAgents.append(contentsOf: projectAgents)
            }
            agents = allAgents
        } catch {
            self.error = error.localizedDescription
        }
    }
}
