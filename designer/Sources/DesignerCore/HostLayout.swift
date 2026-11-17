// HostLayout: a plain-text layout senseless-mpe plays on the computer (`--layout file`).
// Unlike firmware maps, regions can be any polygon (ovals and SVG curves are flattened)
// and there is no region limit.
//
//   senseless-layout 1
//   # free text
//   region <v0> <v1> <v2> <v3> <v4> <v5> <v6> <threshold> <n> x1 y1 … xn yn   [# name]
//
// Bytes are the same 7 widget bytes as a .senselmap region. Coordinates are mm, origin
// top-left, y down. Later regions are on top (checked first).
import Foundation

public enum HostLayout {
  public static func text(for design: MorphDesign) -> String {
    var out = ["senseless-layout 1", "# \(design.name.replacingOccurrences(of: "\n", with: " "))",
               "# exported by Morph Designer; mm, origin top-left, y down; later regions are on top"]
    for r in design.regions where design.isFreeLayout {
      let pts = r.outline(segments: 36)
      guard pts.count >= 3 else { continue }
      let bytes = RegionFunction(values: r.values).values.map(String.init).joined(separator: " ")
      let coords = pts.map { String(format: "%.2f %.2f", $0.x, $0.y) }.joined(separator: " ")
      let name = r.name.replacingOccurrences(of: "\n", with: " ")
      out.append("region \(bytes) \(r.threshold) \(pts.count) \(coords)" + (name.isEmpty ? "" : "  # \(name)"))
    }
    return out.joined(separator: "\n") + "\n"
  }
}
