import Foundation
import Combine
import SwiftUI

@MainActor
final class InstructionsEditorViewModel: ObservableObject {
    @Published var mode: InstructionsBundleMode = .managed
    @Published var content: String = ""
    @Published var filePath: String = ""
    @Published var isSaving: Bool = false
    @Published var isLoading: Bool = false
    @Published var error: String?

    private var originalContent: String = ""
    private var originalFilePath: String = ""
    private var originalMode: InstructionsBundleMode = .managed
    private var bundleId: UUID?

    let agentId: UUID
    private let store: CloudKitStoreProtocol

    init(agentId: UUID, store: CloudKitStoreProtocol) {
        self.agentId = agentId
        self.store = store
    }

    var hasUnsavedChanges: Bool {
        if mode != originalMode { return true }
        switch mode {
        case .managed:  return content != originalContent
        case .external: return filePath != originalFilePath
        }
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            if let bundle = try await store.fetchInstructionsBundle(agentId: agentId) {
                bundleId = bundle.id
                mode = bundle.mode
                content = bundle.content
                filePath = bundle.filePath
                originalMode = bundle.mode
                originalContent = bundle.content
                originalFilePath = bundle.filePath
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func save() async {
        guard hasUnsavedChanges else { return }
        isSaving = true
        defer { isSaving = false }

        let bundle = AgentInstructionsBundle(
            id: bundleId ?? UUID(),
            agentId: agentId,
            mode: mode,
            content: content,
            filePath: filePath,
            updatedAt: Date()
        )
        do {
            try await store.save(bundle)
            originalMode = mode
            originalContent = content
            originalFilePath = filePath
            bundleId = bundle.id
        } catch {
            self.error = error.localizedDescription
        }
    }
}
