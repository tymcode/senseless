// MorphDesign: the editable document (.morphdesign, JSON).
// Coordinates are millimetres on the Morph's 230 x 130 mm surface, origin top-left, y down
// (the same convention as SenselApp's Innovator's layout editor).
import Foundation

public enum Surface {
  public static let width: Double = 230
  public static let height: Double = 130
  public static var rect: MMRect { MMRect(x: 0, y: 0, width: width, height: height) }
}

public struct MMPoint: Codable, Hashable {
  public var x: Double, y: Double
  public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct MMRect: Codable, Hashable {
  public var x: Double, y: Double, width: Double, height: Double
  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x; self.y = y; self.width = width; self.height = height
  }
  public var maxX: Double { x + width }
  public var maxY: Double { y + height }
  public var center: MMPoint { MMPoint(x + width / 2, y + height / 2) }
  public func contains(_ p: MMPoint) -> Bool { p.x >= x && p.x <= maxX && p.y >= y && p.y <= maxY }
  public func intersects(_ r: MMRect) -> Bool { x < r.maxX && r.x < maxX && y < r.maxY && r.y < maxY }
  /// Normalised rect through two corner points.
  public static func spanning(_ a: MMPoint, _ b: MMPoint) -> MMRect {
    MMRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
  }
  public static func bounding(_ pts: [MMPoint]) -> MMRect {
    guard let f = pts.first else { return MMRect(x: 0, y: 0, width: 0, height: 0) }
    var r = MMRect(x: f.x, y: f.y, width: 0, height: 0)
    for p in pts.dropFirst() {
      let nx = min(r.x, p.x), ny = min(r.y, p.y)
      r = MMRect(x: nx, y: ny, width: max(r.maxX, p.x) - nx, height: max(r.maxY, p.y) - ny)
    }
    return r
  }
}

public struct RGB: Codable, Hashable {
  public var r: UInt8, g: UInt8, b: UInt8
  public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { self.r = r; self.g = g; self.b = b }
  public static let defaultRegion = RGB(76, 76, 76)   // SenselApp's default region grey
}

public enum RegionShape: String, Codable, CaseIterable {
  case rect, oval, hex, polygon
  /// Shapes the firmware can hit-test (Innovator's setting byte 0).
  public var firmwareShape: UInt8? {
    switch self { case .rect: return 0; case .oval: return 1; case .hex: return 2; case .polygon: return nil }
  }
}

public struct Region: Codable, Identifiable, Hashable {
  public var id = UUID()
  public var name: String = ""
  public var shape: RegionShape = .rect
  public var frame: MMRect                   // box for rect/oval/hex; bounding box for polygons
  public var points: [MMPoint] = []          // polygon outline (absolute mm), closed
  public var values: [UInt8] = RegionKind.mpePad.defaultValues   // the 7 widget bytes
  public var led: [UInt8] = [0, 0, 12]       // l2 = touch threshold
  public var color: RGB = .defaultRegion
  public var strings: String = ",,"          // SenselApp "String" widget texts (raw line)

  public init(shape: RegionShape, frame: MMRect, points: [MMPoint] = []) {
    self.shape = shape; self.frame = frame; self.points = points
    if shape == .polygon { self.frame = MMRect.bounding(points) }
  }

  /// Outline in mm, for drawing, hit-testing and the host layout. Curves are flattened.
  public func outline(segments: Int = 48) -> [MMPoint] {
    let f = frame
    switch shape {
    case .rect:
      return [MMPoint(f.x, f.y), MMPoint(f.maxX, f.y), MMPoint(f.maxX, f.maxY), MMPoint(f.x, f.maxY)]
    case .oval:
      let c = f.center
      return (0..<segments).map { i in
        let a = Double(i) / Double(segments) * 2 * .pi
        return MMPoint(c.x + cos(a) * f.width / 2, c.y + sin(a) * f.height / 2)
      }
    case .hex:
      // SenselApp's hexagon: points at the left and right edge midpoints.
      return [MMPoint(f.x, f.y + f.height / 2), MMPoint(f.x + f.width / 4, f.y),
              MMPoint(f.x + 3 * f.width / 4, f.y), MMPoint(f.maxX, f.y + f.height / 2),
              MMPoint(f.x + 3 * f.width / 4, f.maxY), MMPoint(f.x + f.width / 4, f.maxY)]
    case .polygon:
      return points
    }
  }

  public func contains(_ p: MMPoint) -> Bool { Geometry.polygonContains(outline(), p) }

  /// Move by an offset in mm.
  public mutating func offset(dx: Double, dy: Double) {
    frame.x += dx; frame.y += dy
    points = points.map { MMPoint($0.x + dx, $0.y + dy) }
  }

  /// Fit into a new frame (polygons are scaled about their bounding box).
  public mutating func setFrame(_ new: MMRect) {
    if shape == .polygon, frame.width > 0, frame.height > 0 {
      let sx = new.width / frame.width, sy = new.height / frame.height
      points = points.map { MMPoint(new.x + ($0.x - frame.x) * sx, new.y + ($0.y - frame.y) * sy) }
    }
    frame = new
  }

  public var function: RegionFunction { RegionFunction(values: values) }
  public var threshold: UInt8 {
    get { led.count > 2 ? led[2] : 0 }
    set { while led.count < 3 { led.append(0) }; led[2] = newValue }
  }
}

public struct BackgroundImage: Codable, Hashable {
  public var pngData: Data          // stored as PNG (other formats are converted on import)
  public var frame: MMRect
  public var opacity: Double = 0.5
  public var locked: Bool = true
  public init(pngData: Data, frame: MMRect) { self.pngData = pngData; self.frame = frame }
}

/// One element of an imported SVG, flattened to polylines in mm.
public struct VectorElement: Codable, Identifiable, Hashable {
  public var id = UUID()
  public var name: String                 // "path#logo", "rect", …
  public var subpaths: [[MMPoint]]
  public var closed: [Bool]
  public var stroke: RGB?
  public var fill: RGB?
  public var hidden = false
  public init(name: String, subpaths: [[MMPoint]], closed: [Bool], stroke: RGB?, fill: RGB?) {
    self.name = name; self.subpaths = subpaths; self.closed = closed; self.stroke = stroke; self.fill = fill
  }
  public var bounds: MMRect { MMRect.bounding(subpaths.flatMap { $0 }) }

  public mutating func transform(_ f: (MMPoint) -> MMPoint) {
    subpaths = subpaths.map { $0.map(f) }
  }
}

public struct MorphDesign: Codable, Hashable {
  public static let formatVersion = 1
  public var format = MorphDesign.formatVersion
  public var name: String = "Untitled"
  /// "Innovator's" for freely drawn layouts; another overlay name for a fixed overlay,
  /// whose regions keep their firmware order and have no editable geometry.
  public var overlay: String = "Innovator's"
  public var regions: [Region] = []
  public var background: BackgroundImage?
  public var vectors: [VectorElement] = []
  /// For fixed overlays: the original map, so values we don't edit survive a round trip.
  public var baseMap: SenselMapFile?

  public init() {}

  public var isFreeLayout: Bool { overlay == "Innovator's" }
}

extension SenselMapFile: Codable {
  enum CodingKeys: String, CodingKey { case text }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(text: try c.decode(String.self, forKey: .text))
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(text(), forKey: .text)
  }
}
extension SenselMapFile: Hashable {
  public func hash(into h: inout Hasher) { h.combine(text()) }
}

public enum Geometry {
  /// Even-odd point-in-polygon.
  public static func polygonContains(_ poly: [MMPoint], _ p: MMPoint) -> Bool {
    guard poly.count >= 3 else { return false }
    var inside = false
    var j = poly.count - 1
    for i in 0..<poly.count {
      let a = poly[i], b = poly[j]
      if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
      j = i
    }
    return inside
  }
}
