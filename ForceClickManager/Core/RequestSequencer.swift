import Foundation

/// Номер «поколения» запроса. Ответ применяется, только если его номер всё ещё текущий.
struct LatestOnlyGate {
    private(set) var current: UInt64 = 0

    mutating func next() -> UInt64 {
        current &+= 1
        return current
    }

    mutating func invalidate() { current &+= 1 }

    func isCurrent(_ token: UInt64) -> Bool { token == current }
}

/// Запускает асинхронную работу так, что новый запрос отменяет предыдущий,
/// а поздний ответ на старый запрос никогда не применяется.
@MainActor
final class RequestSequencer {
    private var gate = LatestOnlyGate()
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    func run<T>(_ work: @escaping @Sendable () async throws -> T,
                apply: @escaping (Result<T, Error>) -> Void) {
        let token = gate.next()
        task?.cancel()
        task = Task { @MainActor [weak self] in
            let result: Result<T, Error>
            do {
                result = .success(try await work())
            } catch {
                result = .failure(error)
            }
            guard let self, self.gate.isCurrent(token), !Task.isCancelled else { return }
            self.task = nil
            if case .failure(let e) = result, e is CancellationError { return }
            if case .failure(let e as URLError) = result, e.code == .cancelled { return }
            apply(result)
        }
    }

    func cancel() {
        gate.invalidate()
        task?.cancel()
        task = nil
    }
}
