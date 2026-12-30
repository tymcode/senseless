import AppKit

struct Failure: Equatable {
  var title: String
  var message: String
  var suggestsInstaller = false
  var suggestsBrowser = false
}

enum Phase: Equatable {
  case checking
  case ready
  case needsRosetta
  case working(String, Double?)
  case done(URL, justFixed: Bool)
  case failed(Failure)
}

@MainActor
final class Fixer: ObservableObject {
  @Published var phase: Phase = .checking
  /// A copy in /Applications that macOS refuses to open, left by Sensel's installer.
  @Published var brokenCopy: URL?

  /// The same address as ARCHIVE_URL in fix-senselapp.sh.
  static let installerPage = URL(string: "https://web.archive.org/web/20240327074839if_/http://senselapp.com/download/mac.php")!
  static let systemCopy = URL(fileURLWithPath: "/Applications/SenselApp.app")
  var destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
  var target: URL { destination.appendingPathComponent("SenselApp.app") }

  private var shell: Shell?
  private var cancelled = false

  func check() async {
    phase = .checking
    brokenCopy = nil
    if exists(Self.systemCopy), await !opens(Self.systemCopy) { brokenCopy = Self.systemCopy }

    if await !hasRosetta() {
      phase = .needsRosetta
    } else if await opens(target) {
      phase = .done(target, justFixed: false)
    } else if brokenCopy == nil, await opens(Self.systemCopy) {
      phase = .done(Self.systemCopy, justFixed: false)
    } else {
      phase = .ready
    }
  }

  /// Repairs SenselApp from `installer`, or from a downloaded copy of it.
  func fix(installer: URL? = nil) async {
    if case .working = phase { return }
    guard let script = Bundle.main.url(forResource: "fix-senselapp", withExtension: "sh") else {
      phase = .failed(Failure(title: "This app is incomplete", message: "Download Fix SenselApp again."))
      return
    }
    cancelled = false
    phase = .working("Getting ready…", nil)

    var arguments = [script.path, "--force", "--dest", destination.path]
    arguments.append(installer?.path ?? "--download")

    let (status, error) = await run("/bin/sh", arguments) { line in
      switch line {
      case _ where line.hasPrefix("Downloading"): return "Downloading SenselApp from the Internet Archive…"
      case _ where line.hasPrefix("Installer:"): return "Checking Sensel’s installer…"
      case _ where line.hasPrefix("Unpacking"): return "Unpacking SenselApp…"
      case _ where line.hasPrefix("Re-signing"): return "Repairing the signature…"
      case _ where line.hasPrefix("Installing"): return "Installing SenselApp…"
      default: return nil
      }
    }
    if status == 0 {
      phase = .done(target, justFixed: true)
    } else if cancelled {
      await check()
    } else {
      phase = .failed(Self.failure(status: status, message: error))
    }
  }

  func installRosetta() async {
    cancelled = false
    phase = .working("Installing Rosetta…", nil)
    let (status, error) = await run("/usr/sbin/softwareupdate", ["--install-rosetta", "--agree-to-license"]) { _ in nil }
    if cancelled { await check(); return }
    if status == 0, await hasRosetta() {
      await check()
    } else {
      phase = .failed(Failure(
        title: "Rosetta couldn’t be installed",
        message: "Check your internet connection and try again. Newer versions of macOS may not offer Rosetta, and SenselApp can’t run without it."
          + (error.isEmpty ? "" : "\n\n\(error)")))
    }
  }

  func cancel() {
    cancelled = true
    shell?.cancel()
  }

  func open(_ app: URL) {
    NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, error in
      let message = error?.localizedDescription
      Task { @MainActor in
        if let message {
          self.phase = .failed(Failure(title: "SenselApp didn’t open", message: message))
        } else {
          NSApp.terminate(nil)
        }
      }
    }
  }

  static func failure(status: Int32, message: String) -> Failure {
    switch status {
    case 3:
      return Failure(
        title: "The download didn’t finish",
        message: "The Internet Archive may be busy. Try again in a few minutes, or download SenselApp0.19.32.pkg in your browser and drop it on this window.",
        suggestsInstaller: true, suggestsBrowser: true)
    case 4:
      return Failure(
        title: "That isn’t the right installer",
        message: "Fix SenselApp needs Sensel’s original SenselApp0.19.32.pkg. This file is different or damaged. Try again to download the right one.",
        suggestsInstaller: true)
    case 5:
      return Failure(title: "SenselApp is open", message: "Quit SenselApp, then try again.")
    default:
      return Failure(
        title: "SenselApp couldn’t be fixed",
        message: message.isEmpty ? "Something went wrong (status \(status))." : message)
    }
  }

  // MARK: -

  /// Runs a command, showing its progress. `step` turns a line of output into what to show, if anything.
  /// Returns the exit status and the message after "error: ".
  private func run(_ path: String, _ arguments: [String],
                   step: @escaping @Sendable (String) -> String?) async -> (Int32, String) {
    let shell = Shell()
    self.shell = shell
    let (lines, feed) = AsyncStream.makeStream(of: String.self)
    async let status = {
      let status = await shell.run(path, arguments) { feed.yield($0) }
      feed.finish()
      return status
    }()

    var error: [String] = []
    for await line in lines {
      if line.hasPrefix("error: ") {
        error = [String(line.dropFirst("error: ".count))]
      } else if !error.isEmpty {
        error.append(line)
      } else if let text = step(line) {
        phase = .working(text, nil)
      } else if let percent = Self.percent(line), case .working(let text, _) = phase {
        phase = .working(text, percent / 100)
      }
    }
    let result = await status
    self.shell = nil
    return (result, error.joined(separator: "\n"))
  }

  /// The number in a line of curl's progress bar, such as "#####      42.0%".
  nonisolated static func percent(_ line: String) -> Double? {
    guard line.hasSuffix("%"), let last = line.dropLast().split(whereSeparator: { $0 == " " || $0 == "#" }).last,
          let value = Double(last), (0...100).contains(value) else { return nil }
    return value
  }

  private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

  /// Whether the app's signature is intact, which is what decides if macOS calls it damaged.
  private func opens(_ app: URL) async -> Bool {
    guard exists(app) else { return false }
    return await Shell().run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0
  }

  private func hasRosetta() async -> Bool {
    #if arch(arm64)
    return await Shell().run("/usr/bin/arch", ["-x86_64", "/usr/bin/true"]) == 0
    #else
    return true
    #endif
  }
}
