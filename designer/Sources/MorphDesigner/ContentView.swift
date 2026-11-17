import DesignerCore
import SwiftUI

struct ContentView: View {
  @Binding var document: DesignDocument
  let fileURL: URL?
  @StateObject private var holder = ModelHolder()

  var body: some View {
    let model = holder.model(document: $document, fileURL: fileURL)
    Editor(design: document.design, model: model)
      .focusedSceneValue(\.editor, model)
  }
}

/// Keeps one EditorModel per window while letting SwiftUI refresh its document binding.
final class ModelHolder: ObservableObject {
  private var m: EditorModel?
  func model(document: Binding<DesignDocument>, fileURL: URL?) -> EditorModel {
    if let m { m.document = document; m.fileURL = fileURL; return m }
    let n = EditorModel(document: document, fileURL: fileURL)
    m = n
    return n
  }
}

private struct Editor: View {
  let design: MorphDesign
  @ObservedObject var model: EditorModel
  @FocusState private var canvasFocused: Bool

  var body: some View {
    HSplitView {
      SidebarView(design: design, model: model)
        .frame(minWidth: 220, idealWidth: 260, maxWidth: 380)
      CanvasView(design: design, model: model)
        .frame(minWidth: 420, minHeight: 300)
        .focusable()
        .focused($canvasFocused)
        .onCopyCommand { model.copyProviders() }
        .onCutCommand { model.cutProviders() }
        .onPasteCommand(of: [.senselessClipboard]) { model.paste($0) }
        .onDeleteCommand { model.deleteSelection() }
        .onMoveCommand { dir in
          let step = model.snap ? model.gridMM : 0.5
          switch dir {
          case .left: model.nudge(dx: -step, dy: 0)
          case .right: model.nudge(dx: step, dy: 0)
          case .up: model.nudge(dx: 0, dy: -step)
          case .down: model.nudge(dx: 0, dy: step)
          @unknown default: break
          }
        }
        .onExitCommand {
          if !model.polygonDraft.isEmpty { model.polygonDraft = [] } else { model.selection = []; model.vectorSelection = [] }
        }
      InspectorView(design: design, model: model)
        .frame(minWidth: 260, idealWidth: 300, maxWidth: 400)
    }
    .toolbar { toolbar }
    .overlay(alignment: .bottom) { statusBar }
    .alert(item: $model.alert) { a in Alert(title: Text(a.title), message: Text(a.message)) }
    .sheet(item: $model.pendingFlash) { p in FlashSheet(pending: p, model: model) }
    .onChange(of: model.tool) { t in if t != .polygon { model.polygonDraft = [] } }
    .onChange(of: model.focusCanvasRequest) { _ in canvasFocused = true }
    .onAppear { canvasFocused = true }
  }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    ToolbarItem(placement: .principal) {
      Picker("Tool", selection: $model.tool) {
        ForEach(Tool.allCases) { t in
          Label(t.title, systemImage: t.symbol).tag(t).help(help(for: t))
        }
      }
      .pickerStyle(.segmented)
      .disabled(!design.isFreeLayout)
    }
    ToolbarItemGroup(placement: .primaryAction) {
      Menu {
        Button("Import Background Image…") { model.importBackground() }
        Button("Import SVG…") { model.importSVG() }
      } label: { Label("Import", systemImage: "square.and.arrow.down") }
      Button { model.zoom = max(0.5, model.zoom / 1.25) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
      Button { model.zoom = 1 } label: { Label("Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") }
      Button { model.zoom = min(8, model.zoom * 1.25) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
      Menu {
        Button("Install in SenselApp") { model.installInSenselApp() }
        Button("Send to Morph…") { model.sendToMorph() }
        Divider()
        Button("Export Map (.senselmap)…") { model.exportMap() }
        Button("Export Layout for senseless-mpe…") { model.exportHostLayout() }.disabled(!model.canExportHostLayout)
      } label: { Label("Send", systemImage: "paperplane") }
    }
  }

  private func help(for t: Tool) -> String {
    switch t {
    case .select: return "Select, move and resize regions; click SVG shapes to select them. Drag on empty space to select several."
    case .rect, .oval, .hex: return "Drag to draw a \(t.title.lowercased()) region."
    case .polygon: return "Click to add points; click the first point or double-click to finish. Esc cancels."
    }
  }

  @ViewBuilder private var statusBar: some View {
    if let busy = model.busy {
      HStack(spacing: 8) { ProgressView().controlSize(.small); Text(busy) }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 12)
    } else if model.tool == .polygon {
      Text(model.polygonDraft.isEmpty ? "Click to place the first point" :
           "\(model.polygonDraft.count) points: click the first point or double-click to finish, Esc to cancel")
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 12)
    }
  }
}

private struct FlashSheet: View {
  let pending: PendingFlash
  @ObservedObject var model: EditorModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("Send “\(pending.compiled.label)” to the Morph?", systemImage: "paperplane")
        .font(.headline)
      Text(model.flashDescription(pending))
        .fixedSize(horizontal: false, vertical: true)
      if pending.compiled.overlay.isInnovator {
        Text("Drawn layouts go to the Innovator's overlay slot: the Morph uses them only while an Innovator's overlay is attached.")
          .font(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { model.pendingFlash = nil; dismiss() }
          .keyboardShortcut(.cancelAction)
        Button("Send to Morph") { let p = pending; dismiss(); model.confirmFlash(p) }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 460)
  }
}
