import Foundation

/// App activation is asynchronous. Check on later run-loop turns and reassert the exact
/// window if the app restored its previous key window while coming to the foreground.
/// All entry points and scheduled callbacks run on the main thread.
final class WindowActivationRetrier {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    private let schedule: Scheduler
    private var generation = 0
    private let delays: [TimeInterval] = [0.08, 0.15, 0.3]

    private struct Request {
        let generation: Int
        let attempt: () -> Void
        let isFocused: () -> Bool
        let shouldContinue: () -> Bool
        let completion: (Bool) -> Void
    }

    init(schedule: @escaping Scheduler = { delay, action in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
    }) {
        self.schedule = schedule
    }

    func cancel() { generation += 1 }

    func start(attempt: @escaping () -> Void,
               isFocused: @escaping () -> Bool,
               shouldContinue: @escaping () -> Bool,
               completion: @escaping (Bool) -> Void) {
        cancel()
        let request = Request(
            generation: generation,
            attempt: attempt,
            isFocused: isFocused,
            shouldContinue: shouldContinue,
            completion: completion
        )
        attempt()
        verify(request: request, step: 0)
    }

    private func verify(request: Request, step: Int) {
        schedule(delays[step]) { [weak self] in
            guard let self, self.generation == request.generation, request.shouldContinue() else { return }
            if request.isFocused() {
                request.completion(true)
            } else if step + 1 < self.delays.count {
                request.attempt()
                self.verify(request: request, step: step + 1)
            } else {
                request.completion(false)
            }
        }
    }
}
