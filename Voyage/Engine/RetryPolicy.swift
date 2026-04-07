// Voyage/Engine/RetryPolicy.swift
import Foundation

/// Encapsulates retry-loop logic so callers and their tests share the exact
/// same implementation without duplicating the loop/back-off code.
struct RetryPolicy: Sendable {
    let maxRetries: Int
    private let delayFn: (@Sendable (Int) async throws -> Void)?

    init(maxRetries: Int, delayFn: (@Sendable (Int) async throws -> Void)? = nil) {
        self.maxRetries = maxRetries
        self.delayFn = delayFn
    }

    /// Exponential back-off: 1 s, 2 s, 4 s … (production default)
    static let `default` = RetryPolicy(maxRetries: 3, delayFn: { attempt in
        let ns = UInt64(pow(2.0, Double(attempt - 1))) * 1_000_000_000
        try await Task.sleep(nanoseconds: ns)
    })

    /// No delay between retries — for unit tests.
    static let immediate = RetryPolicy(maxRetries: 3)

    func run<T>(_ block: @Sendable () async throws -> T) async throws -> T {
        var lastError: Error?
        for attempt in 1...maxRetries {
            do {
                return try await block()
            } catch {
                lastError = error
                if attempt < maxRetries {
                    try await delayFn?(attempt)
                }
            }
        }
        throw lastError!
    }
}

extension Double {
    /// Converts a seconds value to nanoseconds, guarding against overflow and non-finite values.
    func toNanoseconds(fallback: UInt64) -> UInt64 {
        isFinite && self >= 0 && self <= Double(UInt64.max) / 1_000_000_000
            ? UInt64(self * 1_000_000_000)
            : fallback
    }
}
