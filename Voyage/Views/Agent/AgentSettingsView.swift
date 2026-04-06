import SwiftUI

struct AgentSettingsView: View {
    let agent: VoyageAgent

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

#if DEBUG
#Preview {
    AgentSettingsView(agent: VoyageAgent.fixture(status: .active))
        .frame(width: 480)
}
#endif
