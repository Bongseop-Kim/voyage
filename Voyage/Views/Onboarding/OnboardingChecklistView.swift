import SwiftUI

struct OnboardingChecklistView: View {
    @StateObject private var vm = OnboardingViewModel()
    var onComplete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            // 헤더
            VStack(alignment: .leading, spacing: 8) {
                Text("Voyage 시작 전 확인")
                    .font(.title2)
                    .fontWeight(.bold)

                Text("아래 항목이 모두 설정되어 있어야 에이전트를 실행할 수 있습니다.")
                    .foregroundStyle(.secondary)
            }

            // 체크리스트
            VStack(alignment: .leading, spacing: 0) {
                ForEach(vm.items) { item in
                    OnboardingItemRow(item: item)
                    if item.id != vm.items.last?.id {
                        Divider()
                    }
                }
            }
            .padding()
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.separator, lineWidth: 1)
            )

            // 액션
            HStack {
                if vm.isChecked && !vm.allPassed {
                    Text("미완료 항목이 있습니다. 위의 안내를 따라 설정 후 다시 확인하세요.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Spacer()

                Button("다시 확인") {
                    Task { await vm.runChecks() }
                }
                .disabled(vm.items.contains(where: \.isChecking))

                Button("계속") {
                    onComplete()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!vm.allPassed)
            }
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 360)
        .task {
            await vm.runChecks()
        }
    }
}

#Preview {
    OnboardingChecklistView(onComplete: {})
}
