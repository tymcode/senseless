import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
  @ObservedObject var fixer: Fixer
  @State private var choosing = false
  @State private var dropTargeted = false

  private static let package = UTType(filenameExtension: "pkg") ?? .data

  var body: some View {
    VStack(spacing: 14) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .frame(width: 80, height: 80)
        .accessibilityHidden(true)
      content
    }
    .multilineTextAlignment(.center)
    .fixedSize(horizontal: false, vertical: true)
    .padding(28)
    .frame(width: 460)
    .frame(minHeight: 340)
    .overlay {
      if dropTargeted {
        RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3).padding(6)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      guard acceptsInstaller, let url = urls.first, url.pathExtension.lowercased() == "pkg" else { return false }
      Task { await fixer.fix(installer: url) }
      return true
    } isTargeted: { dropTargeted = $0 && acceptsInstaller }
    .fileImporter(isPresented: $choosing, allowedContentTypes: [Self.package]) { result in
      if case .success(let url) = result { Task { await fixer.fix(installer: url) } }
    }
  }

  private var acceptsInstaller: Bool {
    switch fixer.phase {
    case .ready, .failed, .done: return true
    case .checking, .needsRosetta, .working: return false
    }
  }

  @ViewBuilder private var content: some View {
    switch fixer.phase {
    case .checking:
      heading("Looking for SenselApp…")
      ProgressView().controlSize(.small)

    case .ready:
      heading("Get SenselApp working again")
      text("This downloads Sensel’s last version of SenselApp (41 MB), repairs it so macOS will open it, and puts it in the Applications folder in your home folder.")
      primary("Fix SenselApp") { Task { await fixer.fix() } }
      chooseButton

    case .needsRosetta:
      heading("SenselApp needs Rosetta")
      text("SenselApp was made for Intel Macs. Apple’s Rosetta lets it run on this one. Installing Rosetta means you accept Apple’s software license for it.")
      primary("Install Rosetta") { Task { await fixer.installRosetta() } }

    case .working(let step, let fraction):
      heading("Fixing SenselApp")
      ProgressView(value: fraction).progressViewStyle(.linear).frame(width: 280)
      text(step)
      Button("Cancel", role: .cancel) { fixer.cancel() }.keyboardShortcut(.cancelAction)

    case .done(let app, let justFixed):
      heading(justFixed ? "SenselApp is ready" : "SenselApp is already working")
      text("Connect your Morph and open SenselApp. SenselApp’s own update checks no longer work, so ignore any update messages.")
      primary("Open SenselApp") { fixer.open(app) }
      HStack(spacing: 16) {
        Button("Show in Finder") { reveal(app) }
        if !justFixed { Button("Repair Again") { Task { await fixer.fix() } } }
      }
      .buttonStyle(.link)
      if let broken = fixer.brokenCopy {
        Divider()
        text("The damaged copy is still in your main Applications folder. Move it to the Trash so you don’t open it by mistake.")
        Button("Show Damaged Copy") { reveal(broken) }.buttonStyle(.link)
      }

    case .failed(let failure):
      heading(failure.title)
      text(failure.message).textSelection(.enabled)
      primary("Try Again") { Task { await fixer.check() ; if fixer.phase == .ready { await fixer.fix() } } }
      HStack(spacing: 16) {
        if failure.suggestsBrowser {
          Button("Download in Browser") { NSWorkspace.shared.open(Fixer.installerPage) }.buttonStyle(.link)
        }
        if failure.suggestsInstaller { chooseButton }
      }
    }
  }

  private var chooseButton: some View {
    Button("I already have the installer…") { choosing = true }.buttonStyle(.link)
  }

  private func heading(_ string: String) -> some View {
    Text(string).font(.title2.bold()).accessibilityAddTraits(.isHeader)
  }

  private func text(_ string: String) -> some View {
    Text(string).foregroundStyle(.secondary)
  }

  private func primary(_ title: String, action: @escaping () -> Void) -> some View {
    Button(title, action: action)
      .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
  }

  private func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}
