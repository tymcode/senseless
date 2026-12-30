#if DEBUG
import SwiftUI

/// For testing without clicking. Debug builds only.
///   --snapshot DIR                 draw every screen into DIR as PNG
///   --fix DEST LOG [PKG] [--cancel-after SECONDS]
///                                  run the repair into DEST, writing each phase to LOG
@MainActor
enum DebugCommands {
  static func run(_ fixer: Fixer) -> Bool {
    var arguments = Array(CommandLine.arguments.dropFirst())
    guard let command = arguments.first else { return false }
    arguments.removeFirst()
    switch command {
    case "--snapshot": snapshot(to: URL(fileURLWithPath: arguments[0]))
    case "--fix": Task { await fix(fixer, arguments) }
    default: return false
    }
    return true
  }

  private static func fix(_ fixer: Fixer, _ arguments: [String]) async {
    var arguments = arguments
    if let index = arguments.firstIndex(of: "--cancel-after") {
      let seconds = Double(arguments[index + 1])!
      arguments.removeSubrange(index...(index + 1))
      Task { try? await Task.sleep(for: .seconds(seconds)); fixer.cancel() }
    }
    fixer.destination = URL(fileURLWithPath: arguments[0])
    var log = ""
    let watch = fixer.$phase.sink { log += "\($0)\n" }
    await fixer.fix(installer: arguments.count > 2 ? URL(fileURLWithPath: arguments[2]) : nil)
    watch.cancel()
    try? log.write(toFile: arguments[1], atomically: true, encoding: .utf8)
    NSApp.terminate(nil)
  }

  private static func snapshot(to directory: URL) {
    let app = Fixer.systemCopy
    let screens: [(String, Phase, URL?)] = [
      ("ready", .ready, nil), ("rosetta", .needsRosetta, nil),
      ("download", .working("Downloading SenselApp from the Internet Archive…", 0.42), nil),
      ("done", .done(app, justFixed: true), nil), ("done-broken", .done(app, justFixed: true), app),
      ("already", .done(app, justFixed: false), nil),
      ("failed", .failed(Fixer.failure(status: 3, message: "")), nil),
    ]
    for (name, phase, broken) in screens {
      let fixer = Fixer()
      fixer.phase = phase
      fixer.brokenCopy = broken
      let view = NSHostingView(rootView: ContentView(fixer: fixer).background(Color(nsColor: .windowBackgroundColor)))
      view.frame.size = view.fittingSize
      let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
      window.contentView = view
      view.layoutSubtreeIfNeeded()
      RunLoop.current.run(until: Date().addingTimeInterval(0.3))
      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: bitmap)
      try? bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("\(name).png"))
    }
    NSApp.terminate(nil)
  }
}
#endif
