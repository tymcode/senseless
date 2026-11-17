import DesignerCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
  static let morphDesign = UTType(exportedAs: "io.github.tymcode.senseless.morphdesign", conformingTo: .json)
  static let senselMap = UTType(importedAs: "com.sensel.senselmap", conformingTo: .utf8PlainText)
  static let senselessLayout = UTType(exportedAs: "io.github.tymcode.senseless.layout", conformingTo: .utf8PlainText)
  static let senselessClipboard = UTType(exportedAs: ClipboardContents.typeIdentifier, conformingTo: .data)
}

struct DesignDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.morphDesign, .senselMap] }
  static var writableContentTypes: [UTType] { [.morphDesign] }

  var design: MorphDesign

  init(design: MorphDesign = MorphDesign()) { self.design = design }

  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
    if configuration.contentType == .senselMap {
      let label = (configuration.file.filename as NSString?)?.deletingPathExtension ?? "Imported map"
      guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      design = MapConversion.design(from: try SenselMapFile(text: text), fileLabel: label)
    } else {
      design = try JSONDecoder().decode(MorphDesign.self, from: data)
      guard design.format <= MorphDesign.formatVersion else {
        throw CocoaError(.fileReadUnsupportedScheme, userInfo: [
          NSLocalizedDescriptionKey: "This design was made with a newer version of Morph Designer."])
      }
    }
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    return FileWrapper(regularFileWithContents: try enc.encode(design))
  }
}

@main
struct MorphDesignerApp: App {
  init() {
    // Developer aid: `Morph Designer --snapshot <design|senselmap> <out.png> [svg]` renders the
    // canvas offscreen and exits (no window, no screen-recording permission needed).
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--snapshot"), args.count > i + 2 {
      exit(Snapshot.render(input: URL(fileURLWithPath: args[i + 1]), output: URL(fileURLWithPath: args[i + 2]),
                           svg: args.count > i + 3 ? URL(fileURLWithPath: args[i + 3]) : nil))
    }
  }

  var body: some Scene {
    DocumentGroup(newDocument: DesignDocument()) { file in
      ContentView(document: file.$document, fileURL: file.fileURL)
    }
    .commands { DesignerCommands() }
  }
}

struct EditorKey: FocusedValueKey { typealias Value = EditorModel }
extension FocusedValues {
  var editor: EditorModel? {
    get { self[EditorKey.self] }
    set { self[EditorKey.self] = newValue }
  }
}

struct DesignerCommands: Commands {
  @FocusedValue(\.editor) var editor

  var body: some Commands {
    CommandGroup(after: .importExport) {
      Divider()
      Button("Import Background Image…") { editor?.importBackground() }
        .keyboardShortcut("i", modifiers: [.command, .shift])
        .disabled(editor == nil)
      Button("Import SVG…") { editor?.importSVG() }
        .keyboardShortcut("i", modifiers: [.command, .option])
        .disabled(editor == nil)
      Divider()
      Button("Export Map (.senselmap)…") { editor?.exportMap() }
        .keyboardShortcut("e", modifiers: [.command, .shift])
        .disabled(editor == nil)
      Button("Export Layout for senseless-mpe…") { editor?.exportHostLayout() }
        .disabled(editor?.canExportHostLayout != true)
    }
    CommandMenu("Morph") {
      Button("Install in SenselApp") { editor?.installInSenselApp() }
        .keyboardShortcut("k", modifiers: [.command, .shift])
        .disabled(editor == nil)
      Button("Send to Morph…") { editor?.sendToMorph() }
        .keyboardShortcut("u", modifiers: [.command, .shift])
        .disabled(editor == nil)
      Divider()
      Button("Show Maps on Morph") { editor?.showMapsOnMorph() }
        .disabled(editor == nil)
      Button("Reveal Backups in Finder") { EditorModel.revealBackups() }
    }
    CommandGroup(after: .pasteboard) {
      Divider()
      Button("Select All Regions") { editor?.selectAllRegions() }
        .keyboardShortcut("a", modifiers: [.command, .option])
        .disabled(editor == nil)
      Button("Duplicate") { editor?.duplicateSelection() }
        .keyboardShortcut("d", modifiers: .command)
        .disabled(editor == nil || (editor!.selection.isEmpty && editor!.vectorSelection.isEmpty))
    }
  }
}
