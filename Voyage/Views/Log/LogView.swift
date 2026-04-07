import SwiftUI
import os

struct LogView: View {
    let agentId: UUID
    private let store: CloudKitStoreProtocol

    @State private var logs: [ActivityLog] = []
    @State private var isLoading: Bool = false
    @State private var levelFilter: LogLevel? = nil
    @State private var autoScroll: Bool = true

    private let fetchLimit = 200

    init(agentId: UUID, store: CloudKitStoreProtocol) {
        self.agentId = agentId
        self.store = store
    }

    var filteredLogs: [ActivityLog] {
        guard let filter = levelFilter else { return logs }
        return logs.filter { $0.level == filter }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 툴바 (필터 + 자동 스크롤 토글)
            HStack {
                Picker("레벨 필터", selection: $levelFilter) {
                    Text("전체").tag(Optional<LogLevel>.none)
                    Text("Info").tag(Optional<LogLevel>.some(.info))
                    Text("Warn").tag(Optional<LogLevel>.some(.warn))
                    Text("Error").tag(Optional<LogLevel>.some(.error))
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)

                Spacer()

                Toggle("자동 스크롤", isOn: $autoScroll)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            Divider()

            // 로그 목록
            if isLoading {
                ProgressView("로그 로딩 중...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredLogs.isEmpty {
                ContentUnavailableView(
                    "로그 없음",
                    systemImage: "text.alignleft",
                    description: Text("에이전트가 실행되면 여기에 로그가 표시됩니다.")
                )
            } else {
                ScrollViewReader { proxy in
                    List(filteredLogs) { log in
                        LogRowView(log: log)
                            .listRowSeparator(.hidden)
                            .id(log.id)
                    }
                    .listStyle(.plain)
                    .onChange(of: filteredLogs.count) { _, _ in
                        if autoScroll, let last = filteredLogs.last {
                            withAnimation {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .task {
            await fetchLogs()
        }
        // CloudKit 변경 감지 시 재로드 (CKSubscription 연동은 Engine Layer에서 처리)
        .onReceive(
            NotificationCenter.default.publisher(
                for: .voyageLogsDidUpdate
            )
        ) { notification in
            guard let id = notification.userInfo?["agentId"] as? UUID,
                  id == agentId else { return }
            Task { await fetchLogs() }
        }
    }

    private static let logger = Logger(subsystem: "ai.voyage", category: "LogView")

    private func fetchLogs() async {
        isLoading = true
        defer { isLoading = false }
        do {
            logs = try await store.fetchRecentLogs(agentId: agentId, limit: fetchLimit)
        } catch {
            Self.logger.error("로그 fetch 실패 agentId=\(agentId): \(error)")
        }
    }
}

extension Notification.Name {
    static let voyageLogsDidUpdate = Notification.Name("voyageLogsDidUpdate")
}

#if DEBUG
#Preview {
    LogView(agentId: UUID(), store: PreviewCloudKitStore())
        .frame(width: 600, height: 400)
}
#endif
