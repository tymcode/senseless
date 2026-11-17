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
