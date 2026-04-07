import SwiftUI

struct AgentListView: View {
    @Binding var selectedAgent: VoyageAgent?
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
                    AgentCreateView(store: vm.store)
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
            } else if vm.filteredAgents.isEmpty {
                ContentUnavailableView(
                    "검색 결과 없음",
                    systemImage: "magnifyingglass",
                    description: Text("조건에 맞는 에이전트가 없습니다.")
                )
            }
        }
        .task {
            await vm.load()
        }
    }
}
