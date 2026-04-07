import SwiftUI

struct ContentView: View {
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @EnvironmentObject private var storeVM: CloudKitStoreViewModel
    @State private var selectedAgent: VoyageAgent?
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    var body: some View {
        if !hasCompletedOnboarding {
            OnboardingChecklistView {
                hasCompletedOnboarding = true
            }
        } else {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                AgentListView(selectedAgent: $selectedAgent, store: storeVM.store)
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260)
            } detail: {
                if let agent = selectedAgent {
                    AgentDetailView(agent: agent, store: storeVM.store)
                } else {
                    Text("에이전트를 선택하세요")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - AgentDetailView

struct AgentDetailView: View {
    let agent: VoyageAgent
    let store: CloudKitStoreProtocol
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
                        LogView(agentId: agent.id, store: store)
                    case .instructions:
                        InstructionsEditorView(agentId: agent.id, store: store)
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

#if DEBUG
#Preview {
    ContentView()
        .environmentObject(CloudKitStoreViewModel())
}
#endif
