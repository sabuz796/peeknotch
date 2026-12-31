import Foundation

// Runs a program and collects what it prints. nil when it could not start or
// ran longer than `timeout`; then it is stopped, by force if it must be.
// The output is read while the program runs, because a full pipe would block it,
// and a helper it leaves behind with the pipe open cannot hold this up either.
func runProcess(_ p: Process, timeout: TimeInterval) -> (status: Int32, out: Data, err: Data)? {
    let deadline = DispatchTime.now() + timeout
    let out = PipeReader(), err = PipeReader()
    p.standardOutput = out.pipe
    p.standardError = err.pipe
    defer { out.stop(); err.stop() }
    // Set before run(): a fast command can exit before a later assignment.
    let exited = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in exited.signal() }
    guard (try? p.run()) != nil else { return nil }
    if exited.wait(timeout: deadline) == .timedOut {
        p.terminate()
        if exited.wait(timeout: .now() + 1) == .timedOut { kill(p.processIdentifier, SIGKILL) }
        return nil
    }
    return (p.terminationStatus, out.data(by: deadline), err.data(by: deadline))
}

private final class PipeReader {
    let pipe = Pipe()
    private let lock = NSLock(), ended = DispatchSemaphore(value: 0)
    private var collected = Data()

    init() {
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let part = handle.availableData
            guard let self, !part.isEmpty else {
                handle.readabilityHandler = nil
                self?.ended.signal()
                return
            }
            // The rest is read but not kept: at a gigabyte a second, a program that never stops printing would fill the memory.
            self.lock.withLock { self.collected += part.prefix(64 * 1024 * 1024 - self.collected.count) }
        }
    }

    // Everything, or what there is at the deadline.
    func data(by deadline: DispatchTime) -> Data {
        _ = ended.wait(timeout: deadline)
        return lock.withLock { collected }
    }
    func stop() { pipe.fileHandleForReading.readabilityHandler = nil }
}
