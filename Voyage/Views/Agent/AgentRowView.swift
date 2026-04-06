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

#if DEBUG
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
#endif
