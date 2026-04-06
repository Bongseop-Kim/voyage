import SwiftUI

// MARK: - LogLevel extensions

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

// MARK: - LogRowView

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
