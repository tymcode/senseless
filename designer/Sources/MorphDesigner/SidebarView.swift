import DesignerCore
import SwiftUI

struct SidebarView: View {
  let design: MorphDesign
  @ObservedObject var model: EditorModel

  var body: some View {
    List {
      Section {
        if design.regions.isEmpty {
          Text(design.isFreeLayout ? "Draw regions with the tools above the canvas, or convert imported SVG shapes."
                                   : "No regions.")
            .font(.callout).foregroundStyle(.secondary)
        }
        ForEach(Array(design.regions.enumerated()), id: \.element.id) { i, r in
          RegionRow(index: i, region: r, selected: model.selection.contains(r.id))
            .contentShape(Rectangle())
            .onTapGesture { select(r.id) }
        }
      } header: {
        HStack {
          Text(design.isFreeLayout ? "Regions (\(design.regions.count) of 96)" : "\(design.overlay) regions")
          if design.isFreeLayout && design.regions.count > 96 {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
              .help("The Morph's firmware holds up to 96 regions. Larger layouts can still be played with senseless-mpe.")
          }
        }
      }

      if !design.vectors.isEmpty {
        Section {
          ForEach(design.vectors) { v in
            VectorRow(element: v, selected: model.vectorSelection.contains(v.id)) {
              model.update { d in
                if let i = d.vectors.firstIndex(where: { $0.id == v.id }) { d.vectors[i].hidden.toggle() }
              }
            }
            .contentShape(Rectangle())
            .onTapGesture { selectVector(v.id) }
          }
          HStack {
            Button("Delete") { model.deleteSelection() }
              .disabled(model.vectorSelection.isEmpty)
            Menu("Make Regions") {
              Button("From Outlines") { model.makeRegionsFromVectors(asBoxes: false) }
              Button("As Bounding Boxes") { model.makeRegionsFromVectors(asBoxes: true) }
            }
            .disabled(model.vectorSelection.isEmpty || !design.isFreeLayout)
            .fixedSize()
          }
          .controlSize(.small)
        } header: {
          HStack {
            Text("Imported SVG (\(design.vectors.count))")
            Spacer()
            Button(model.showVectors ? "Hide" : "Show") { model.showVectors.toggle() }
              .buttonStyle(.borderless).font(.caption)
          }
        }
      }

      if let bg = design.background {
        Section("Background image") {
          Toggle("Show", isOn: $model.showBackground)
          HStack {
            Text("Opacity")
            Slider(value: Binding(get: { bg.opacity }, set: { v in model.update { $0.background?.opacity = v } }), in: 0.05...1)
          }
          Toggle("Locked", isOn: Binding(get: { bg.locked }, set: { v in model.update { $0.background?.locked = v } }))
            .help("Unlock to drag the image on the canvas.")
          Button("Fit to Surface") {
            model.update { d in
              guard let img = NSImage(data: bg.pngData), img.size.width > 0 else { return }
              let s = min(Surface.width / img.size.width, Surface.height / img.size.height)
              let w = img.size.width * s, h = img.size.height * s
              d.background?.frame = MMRect(x: (Surface.width - w) / 2, y: (Surface.height - h) / 2, width: w, height: h)
            }
          }
          Button("Remove Background", role: .destructive) { model.update { $0.background = nil } }
        }
      }
    }
    .listStyle(.sidebar)
  }

  private func select(_ id: UUID) {
    if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
      if model.selection.contains(id) { model.selection.remove(id) } else { model.selection.insert(id) }
    } else {
      model.selection = [id]
    }
    model.vectorSelection = []
    model.focusCanvasRequest += 1   // so ⌘C / ⌘V / ⌫ act on the selection
  }

  private func selectVector(_ id: UUID) {
    if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
      if model.vectorSelection.contains(id) { model.vectorSelection.remove(id) } else { model.vectorSelection.insert(id) }
    } else {
      model.vectorSelection = [id]
    }
    model.selection = []
    model.focusCanvasRequest += 1
  }
}

private struct RegionRow: View {
  let index: Int
  let region: Region
  let selected: Bool
  var body: some View {
    HStack(spacing: 8) {
      RoundedRectangle(cornerRadius: 3)
        .fill(Color(red: Double(region.color.r) / 255, green: Double(region.color.g) / 255, blue: Double(region.color.b) / 255))
        .frame(width: 12, height: 12)
      VStack(alignment: .leading, spacing: 1) {
        Text(region.name.isEmpty ? "Region \(index + 1)" : region.name).lineLimit(1)
        Text(region.function.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer()
      if region.shape == .polygon {
        Image(systemName: "pentagon").foregroundStyle(.secondary).help("Polygon: sent to the Morph as its bounding box")
      }
    }
    .padding(.vertical, 2)
    .listRowBackground(selected ? Color.accentColor.opacity(0.25) : Color.clear)
  }
}

private struct VectorRow: View {
  let element: VectorElement
  let selected: Bool
  let toggleHidden: () -> Void
  var body: some View {
    HStack {
      Button(action: toggleHidden) {
        Image(systemName: element.hidden ? "eye.slash" : "eye").foregroundStyle(element.hidden ? .tertiary : .secondary)
      }
      .buttonStyle(.borderless)
      Text(element.name).lineLimit(1).foregroundStyle(element.hidden ? .secondary : .primary)
      Spacer()
      Text(String(format: "%.0f×%.0f", element.bounds.width, element.bounds.height))
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }
    .listRowBackground(selected ? Color.accentColor.opacity(0.25) : Color.clear)
  }
}
