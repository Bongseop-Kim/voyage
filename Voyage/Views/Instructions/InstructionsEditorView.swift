import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct InstructionsEditorView: View {
    let agentId: UUID
    @StateObject private var vm: InstructionsEditorViewModel

    init(agentId: UUID, store: CloudKitStoreProtocol) {
        self.agentId = agentId
        self._vm = StateObject(
            wrappedValue: InstructionsEditorViewModel(agentId: agentId, store: store)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 모드 선택 + 저장 버튼
            HStack {
                Picker("모드", selection: $vm.mode) {
                    Text("직접 편집 (managed)").tag(InstructionsBundleMode.managed)
                    Text("파일 연결 (external)").tag(InstructionsBundleMode.external)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                Spacer()

                if vm.hasUnsavedChanges {
                    Text("저장되지 않은 변경사항")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Button("저장") {
                    Task { await vm.save() }
                }
                .disabled(!vm.hasUnsavedChanges || vm.isSaving)
                .keyboardShortcut("s", modifiers: .command)
            }
            .padding()

            Divider()

            // 모드별 편집 영역
            switch vm.mode {
            case .managed:
                managedEditor

            case .external:
                externalPicker
            }
        }
        .task {
            await vm.load()
        }
    }

    // MARK: - managed 모드: TextEditor

    private var managedEditor: some View {
        TextEditor(text: $vm.content)
            .font(.system(.body, design: .monospaced))
            .padding(8)
            .overlay(alignment: .topLeading) {
                if vm.content.isEmpty {
                    Text("에이전트 인스트럭션을 입력하세요 (AGENTS.md 형식)")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
    }

    // MARK: - external 모드: 파일 경로 선택

    private var externalPicker: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("외부 파일을 연결하면 FSEvents로 변경을 감지해 CloudKit에 자동 동기화합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField("파일 경로 (예: ~/Projects/AGENTS.md)", text: $vm.filePath)
                    .textFieldStyle(.roundedBorder)

                Button("파일 선택...") {
                    selectFile()
                }
            }

            if !vm.filePath.isEmpty {
                let expanded = (vm.filePath as NSString).expandingTildeInPath
                let exists = FileManager.default.fileExists(atPath: expanded)
                Label(
                    exists ? "파일이 존재합니다" : "파일을 찾을 수 없습니다",
                    systemImage: exists ? "checkmark.circle" : "exclamationmark.triangle"
                )
                .foregroundStyle(exists ? .green : .orange)
                .font(.caption)
            }

            Spacer()
        }
        .padding()
    }

    private func selectFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText]
        panel.title = "AGENTS.md 파일 선택"

        if panel.runModal() == .OK, let url = panel.url {
            vm.filePath = url.path
        }
    }
}

#if DEBUG
#Preview {
    InstructionsEditorView(
        agentId: UUID(),
        store: PreviewCloudKitStore()
    )
    .frame(width: 600, height: 400)
}
#endif
