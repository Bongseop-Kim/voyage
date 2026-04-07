import Foundation
import Combine
import SwiftUI
import os

@MainActor
final class AgentCreateViewModel: ObservableObject {
    // 기본 설정
    @Published var name: String = ""
    @Published var llmKind: LLMKind = .codex
    @Published var heartbeatInterval: Int = 300  // 초

    // BudgetPolicy
    @Published var limitTokens: Int = 500_000
    @Published var warnPercent: Int = 75
    @Published var hardStopEnabled: Bool = false
    @Published var maxTokensPerRun: Int? = 50_000  // Gemini 전용

    @Published var isSaving: Bool = false
    @Published var error: String?

    private let store: CloudKitStoreProtocol
    private static let logger = Logger(subsystem: "ai.voyage", category: "AgentCreateViewModel")

    init(store: CloudKitStoreProtocol) {
        self.store = store
    }

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && limitTokens > 0
            && (0...100).contains(warnPercent)
            && (maxTokensPerRun == nil || maxTokensPerRun! > 0)
    }

    // Codex는 maxTokensPerRun 미적용
    var resolvedMaxTokensPerRun: Int? {
        llmKind == .gemini ? maxTokensPerRun : nil
    }

    let heartbeatIntervalOptions: [Int] = [60, 300, 600, 1800, 3600]

    func intervalLabel(_ seconds: Int) -> String {
        switch seconds {
        case 60:   return "1분"
        case 300:  return "5분"
        case 600:  return "10분"
        case 1800: return "30분"
        case 3600: return "1시간"
        default:   return "\(seconds)초"
        }
    }

    func save(projectId: UUID) async {
        guard canSave else { return }
        isSaving = true
        defer { isSaving = false }

        let agentId = UUID()
        let agent = VoyageAgent(
            id: agentId,
            projectId: projectId,
            name: name.trimmingCharacters(in: .whitespaces),
            llmKind: llmKind,
            heartbeatInterval: heartbeatInterval,
            status: .stopped,
            pauseReason: nil,
            reportsTo: nil,
            authKind: llmKind == .gemini ? .oauth : nil,
            lastHeartbeatAt: nil
        )
        let policy = BudgetPolicy(
            id: UUID(),
            agentId: agentId,
            windowKind: .monthly,
            limitTokens: limitTokens,
            warnPercent: warnPercent,
            hardStopEnabled: hardStopEnabled,
            maxTokensPerRun: resolvedMaxTokensPerRun
        )

        do {
            try await store.save(agent)
        } catch {
            self.error = error.localizedDescription
            return
        }
        do {
            try await store.save(policy)
        } catch {
            do {
                try await store.delete(agent)
            } catch let deleteError {
                Self.logger.error("에이전트 저장 롤백 실패 agentId=\(agentId): \(deleteError)")
            }
            self.error = error.localizedDescription
        }
    }
}
