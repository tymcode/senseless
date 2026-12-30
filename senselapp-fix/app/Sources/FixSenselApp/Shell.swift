import Foundation

/// Runs a command, handing over its output (stdout and stderr together) line by line.
/// A carriage return also ends a line, because that is how curl redraws its progress bar.
final class Shell: @unchecked Sendable {
  private let process = Process()
  private let lock = NSLock()
  private var cancelled = false

  func run(_ path: String, _ arguments: [String],
           onLine: @escaping @Sendable (String) -> Void = { _ in }) async -> Int32 {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(returning: self.runBlocking(path, arguments, onLine))
      }
    }
  }

  private func runBlocking(_ path: String, _ arguments: [String], _ onLine: (String) -> Void) -> Int32 {
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe

    lock.lock()
    if cancelled { lock.unlock(); return 143 }
    do { try process.run() } catch {
      lock.unlock()
      onLine("error: \(error.localizedDescription)")
      return 1
    }
    lock.unlock()

    var pending = Data()
    func flush() {
      if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
      pending.removeAll()
    }
    while true {
      let data = pipe.fileHandleForReading.availableData
      if data.isEmpty { break }
      for byte in data {
        if byte == 0x0A || byte == 0x0D { flush() } else { pending.append(byte) }
      }
    }
    flush()
    process.waitUntilExit()
    return process.terminationStatus
  }

  /// Stops the command and whatever it started, such as curl.
  func cancel() {
    lock.lock()
    defer { lock.unlock() }
    cancelled = true
    guard process.isRunning else { return }
    let pid = process.processIdentifier
    if getpgid(pid) == pid { kill(-pid, SIGTERM) } else { process.terminate() }
  }
}
