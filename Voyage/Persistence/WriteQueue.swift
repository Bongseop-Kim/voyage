import CloudKit

actor WriteQueue {
    private var queue: [CKRecord] = []
    private let maxSize = 100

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
