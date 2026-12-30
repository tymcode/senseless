import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
  @MainActor static let fixer = Fixer()

  func applicationDidFinishLaunching(_ notification: Notification) {
    #if DEBUG
    if DebugCommands.run(AppDelegate.fixer) { return }
    #endif
    Task { await AppDelegate.fixer.check() }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationWillTerminate(_ notification: Notification) { AppDelegate.fixer.cancel() }
}

@main
struct FixSenselAppApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  var body: some Scene {
    Window("Fix SenselApp", id: "main") { ContentView(fixer: AppDelegate.fixer) }
      .windowResizability(.contentSize)
      .commands { CommandGroup(replacing: .newItem) {} }
  }
}
