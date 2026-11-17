import AppKit
import DesignerCore
import SwiftUI

/// Offscreen rendering of the canvas, for checking drawing code without a window.
enum Snapshot {
  @MainActor
  static func render(input: URL, output: URL, svg: URL?) -> Int32 {
    do {
      var design: MorphDesign
      if input.pathExtension == "senselmap" {
        design = MapConversion.design(from: try SenselMapFile(contentsOf: input),
                                      fileLabel: input.deletingPathExtension().lastPathComponent)
      } else {
        design = try JSONDecoder().decode(MorphDesign.self, from: Data(contentsOf: input))
      }
      if let svg {
        design.vectors += SVGImporter.place(try SVGImporter.load(Data(contentsOf: svg)))
      }
      var doc = DesignDocument(design: design)
      let binding = Binding(get: { doc }, set: { doc = $0 })
      let model = EditorModel(document: binding, fileURL: input)
      if let first = design.regions.first { model.selection = [first.id] }
      if CommandLine.arguments.contains("--guides"), let first = design.regions.first {
        // Show the guides for the first region nudged slightly off its snapped position.
        var f = first.frame
        f.x += 0.6; f.y -= 0.4
        let snap = model.snapper(excluding: [first.id], scale: 4).snap(f, x: .all, y: .all)
        model.guides = snap.guides
        var moved = first
        moved.offset(dx: 0.6 + (snap.dx ?? 0), dy: -0.4 + (snap.dy ?? 0))
        design.regions[0] = moved
      }
      let view = CanvasView(design: design, model: model, snapshotScale: 4)
      let r = ImageRenderer(content: view)
      r.scale = 2
      guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
            let png = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write("render failed\n".data(using: .utf8)!)
        return 1
      }
      try png.write(to: output)
      print("wrote \(output.path) (\(design.regions.count) regions, \(design.vectors.count) vectors)")
      return 0
    } catch {
      FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
      return 1
    }
  }
}
