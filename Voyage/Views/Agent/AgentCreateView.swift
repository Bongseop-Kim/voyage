import SwiftUI

struct AgentCreateView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm: AgentCreateViewModel

    // MVP: 단일 프로젝트 가정 — 프로젝트 선택 UI는 Spec 2에서 추가
    // 프로젝트 ID는 저장 시 store에서 첫 번째 프로젝트를 조회해 사용
    private let store: CloudKitStoreProtocol

    init(store: CloudKitStoreProtocol) {
        self.store = store
        self._vm = StateObject(wrappedValue: AgentCreateViewModel(store: store))
    }

    var body: some View {
        Form {
            Section("기본 정보") {
                TextField("에이전트 이름", text: $vm.name)

                Picker("LLM", selection: $vm.llmKind) {
                    Text("Codex (ChatGPT)").tag(LLMKind.codex)
                    Text("Gemini CLI").tag(LLMKind.gemini)
                }
                .pickerStyle(.segmented)

                Picker("Heartbeat 간격", selection: $vm.heartbeatInterval) {
                    ForEach(vm.heartbeatIntervalOptions, id: \.self) { interval in
                        Text(vm.intervalLabel(interval)).tag(interval)
                    }
                }
            }

            Section("예산 정책") {
                HStack {
                    Text("토큰 상한")
                    Spacer()
                    TextField("", value: $vm.limitTokens, format: .number)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 120)
                    Text("tokens")
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("경고 임계값")
                    Spacer()
                    Stepper("\(vm.warnPercent)%", value: $vm.warnPercent, in: 50...95, step: 5)
                }

                Toggle("상한 도달 시 강제 정지", isOn: $vm.hardStopEnabled)

                if vm.llmKind == .gemini {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("단일 실행 토큰 상한")
                            Text("Gemini 과소비 방어")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        TextField("", value: Binding(
                            get: { vm.maxTokensPerRun ?? 50_000 },
                            set: { vm.maxTokensPerRun = $0 }
                        ), format: .number)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 100)
                        Text("tokens")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let error = vm.error {
                Section {
                    Text(error)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("에이전트 추가")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("취소") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("저장") {
                    Task {
                        await saveAgent()
                    }
                }
                .disabled(!vm.canSave || vm.isSaving)
            }
        }
    }

    private func saveAgent() async {
        // MVP: 첫 번째 프로젝트 사용, 없으면 기본 프로젝트 생성
        let projectId: UUID
        if let firstProject = try? await store.fetchAllProjects().first {
            projectId = firstProject.id
        } else {
            let defaultProject = VoyageProject(id: UUID(), name: "기본 프로젝트", goal: "", stack: "", context: "", createdAt: Date())
            do {
                try await store.save(defaultProject)
            } catch {
                vm.error = error.localizedDescription
                return
            }
            projectId = defaultProject.id
        }
        await vm.save(projectId: projectId)
        if vm.error == nil { dismiss() }
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        AgentCreateView(store: PreviewCloudKitStore())
    }
}
#endif
