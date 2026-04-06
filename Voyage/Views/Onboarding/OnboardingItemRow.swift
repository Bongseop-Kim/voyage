import SwiftUI

struct OnboardingItemRow: View {
    let item: OnboardingItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            statusIcon
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .fontWeight(.medium)

                if !item.isPassed && !item.isChecking {
                    Text(item.fixInstruction)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusIcon: some View {
        if item.isChecking {
            ProgressView()
                .controlSize(.small)
        } else if item.isPassed {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}

#Preview {
    VStack(alignment: .leading) {
        OnboardingItemRow(item: OnboardingItem(
            title: "jq 설치 확인",
            checkAction: { true },
            fixInstruction: "brew install jq",
            isPassed: true
        ))
        OnboardingItemRow(item: OnboardingItem(
            title: "Gemini ADC 설정 확인",
            checkAction: { false },
            fixInstruction: "gcloud auth application-default login을 실행하세요.",
            isPassed: false
        ))
        OnboardingItemRow(item: OnboardingItem(
            title: "확인 중...",
            checkAction: { true },
            fixInstruction: "",
            isChecking: true
        ))
    }
    .padding()
}
