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
