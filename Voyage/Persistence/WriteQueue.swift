import CloudKit

protocol WriteQueueProtocol: Actor {
    func retryAll() async
}

actor WriteQueue: WriteQueueProtocol {
    private var queue: [CKRecord] = []
    private let maxSize = 100
    private let db: CKDatabase?

    init(db: CKDatabase? = nil) {
        self.db = db
    }

    func enqueue(_ record: CKRecord) {
        if queue.count >= maxSize {
            queue.removeFirst()
        }
        queue.append(record)
    }

    func drainAll() -> [CKRecord] {
        let records = queue
        queue.removeAll()
        return records
    }

    var count: Int { queue.count }

    /// WriteQueueProtocol: db가 설정된 경우 큐에 쌓인 레코드를 재시도한다.
    func retryAll() async {
        guard let db else { return }
        await retryAll(using: db)
    }

    func retryAll(using db: CKDatabase) async {
        let records = drainAll()
        for record in records {
            do {
                try await db.save(record)
            } catch {
                enqueue(record)
            }
        }
    }
}
