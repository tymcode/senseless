// SmartSnap: alignment and spacing snapping for the canvas (like the smart guides in
// Figma or Sketch). A moving box or point snaps to:
//   - the edges and centres of other regions and imported SVG shapes, and of the surface;
//   - the gaps already used between neighbouring regions ("previously used spacings"), so
//     a new region can be placed the same distance from its neighbour.
import Foundation

public enum SnapGuide: Hashable {
  /// Vertical alignment line at x, drawn from y0 to y1.
  case alignX(x: Double, y0: Double, y1: Double)
  /// Horizontal alignment line at y, drawn from x0 to x1.
  case alignY(y: Double, x0: Double, x1: Double)
  /// Horizontal gap between x0 and x1 at height y (matches an existing spacing).
  case gapX(x0: Double, x1: Double, y: Double)
  /// Vertical gap between y0 and y1 at x.
  case gapY(y0: Double, y1: Double, x: Double)
}

public struct SmartSnapper {
  public struct Edges: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let min = Edges(rawValue: 1)      // left / top
    public static let mid = Edges(rawValue: 2)      // centre
    public static let max = Edges(rawValue: 4)      // right / bottom
    public static let all: Edges = [.min, .mid, .max]
  }

  public let targets: [MMRect]          // regions (spacing + alignment)
  public let alignOnly: [MMRect]        // SVG shapes (alignment only)
  public let tolerance: Double          // mm
  /// A spacing already used in the layout, with one pair of regions that uses it.
  struct Gap { let value: Double; let a: MMRect; let b: MMRect }
  let gapListX: [Gap]
  let gapListY: [Gap]
  public var gapsX: [Double] { gapListX.map(\.value) }
  public var gapsY: [Double] { gapListY.map(\.value) }

  public init(regions: [MMRect], shapes: [MMRect] = [], tolerance: Double) {
    targets = regions.filter { $0.width > 0 && $0.height > 0 }
    alignOnly = shapes
    self.tolerance = tolerance
    gapListX = Self.gaps(targets, horizontal: true)
    gapListY = Self.gaps(targets, horizontal: false)
  }

  /// Gaps between each region and its nearest neighbour to the right (or below) that
  /// overlaps it across the other axis. Deduplicated to 0.05 mm.
  static func gaps(_ rs: [MMRect], horizontal: Bool) -> [Gap] {
    var out: [Gap] = []
    for a in rs {
      var best: Gap?
      for b in rs {
        let overlaps = horizontal ? (a.y < b.maxY && b.y < a.maxY) : (a.x < b.maxX && b.x < a.maxX)
        guard overlaps else { continue }
        let g = horizontal ? b.x - a.maxX : b.y - a.maxY
        if g > 0.05, g < (best?.value ?? .infinity) { best = Gap(value: g, a: a, b: b) }
      }
      if let g = best, !out.contains(where: { abs($0.value - g.value) < 0.05 }) { out.append(g) }
    }
    return out.sorted { $0.value < $1.value }
  }

  /// Marker for the existing gap a spacing snap matched.
  private func reference(_ gap: Gap, horizontal: Bool) -> SnapGuide {
    if horizontal {
      return .gapX(x0: gap.a.maxX, x1: gap.b.x, y: (max(gap.a.y, gap.b.y) + min(gap.a.maxY, gap.b.maxY)) / 2)
    }
    return .gapY(y0: gap.a.maxY, y1: gap.b.y, x: (max(gap.a.x, gap.b.x) + min(gap.a.maxX, gap.b.maxX)) / 2)
  }

  private var surface: MMRect { Surface.rect }

  private func lines(horizontal: Bool) -> [(Double, MMRect)] {
    var l: [(Double, MMRect)] = []
    for r in targets + alignOnly + [surface] {
      if horizontal { l += [(r.x, r), (r.center.x, r), (r.maxX, r)] }
      else { l += [(r.y, r), (r.center.y, r), (r.maxY, r)] }
    }
    return l
  }

  /// Best offset to snap `r` along one axis, and the guides that justify it.
  private func snapAxis(_ r: MMRect, edges: Edges, horizontal: Bool) -> (Double, [SnapGuide])? {
    let pos = horizontal ? [r.x, r.center.x, r.maxX] : [r.y, r.center.y, r.maxY]
    let which: [Edges] = [.min, .mid, .max]
    var best: (d: Double, guides: [SnapGuide])?

    func consider(_ d: Double, _ g: SnapGuide) {
      guard abs(d) <= tolerance else { return }
      if best == nil || abs(d) < abs(best!.d) - 1e-6 { best = (d, [g]) }
      else if abs(d - best!.d) < 1e-6 { best!.guides.append(g) }
    }

    // Alignment with other edges and centres.
    for (line, other) in lines(horizontal: horizontal) {
      for (i, e) in which.enumerated() where edges.contains(e) {
        let d = line - pos[i]
        let moved = horizontal ? MMRect(x: r.x + d, y: r.y, width: r.width, height: r.height)
                               : MMRect(x: r.x, y: r.y + d, width: r.width, height: r.height)
        consider(d, horizontal
          ? .alignX(x: line, y0: min(moved.y, other.y), y1: max(moved.maxY, other.maxY))
          : .alignY(y: line, x0: min(moved.x, other.x), x1: max(moved.maxX, other.maxX)))
      }
    }

    // Spacing: put the box an existing gap away from a neighbour on the same row/column.
    let gaps = horizontal ? gapListX : gapListY
    for o in targets {
      let overlaps = horizontal ? (r.y < o.maxY && o.y < r.maxY) : (r.x < o.maxX && o.x < r.maxX)
      guard overlaps else { continue }
      let across = horizontal ? (max(r.y, o.y) + min(r.maxY, o.maxY)) / 2 : (max(r.x, o.x) + min(r.maxX, o.maxX)) / 2
      for gap in gaps {
        let g = gap.value
        let ref = reference(gap, horizontal: horizontal)
        if edges.contains(.min) {   // r after o
          let target = (horizontal ? o.maxX : o.maxY) + g
          let mark: SnapGuide = horizontal ? .gapX(x0: target - g, x1: target, y: across)
                                           : .gapY(y0: target - g, y1: target, x: across)
          consider(target - pos[0], mark)
          if let b = best, abs(b.d - (target - pos[0])) < 1e-6, mark != ref, !b.guides.contains(ref) { best!.guides.append(ref) }
        }
        if edges.contains(.max) {   // r before o
          let target = (horizontal ? o.x : o.y) - g
          let mark: SnapGuide = horizontal ? .gapX(x0: target, x1: target + g, y: across)
                                           : .gapY(y0: target, y1: target + g, x: across)
          consider(target - pos[2], mark)
          if let b = best, abs(b.d - (target - pos[2])) < 1e-6, mark != ref, !b.guides.contains(ref) { best!.guides.append(ref) }
        }
      }
    }
    return best.map { ($0.d, $0.guides) }
  }

  /// Snap a moving box. `x`/`y` say which of its edges move (all for a move; the dragged
  /// edges for a resize). Nil offsets mean "nothing close enough on that axis".
  public func snap(_ r: MMRect, x: Edges, y: Edges) -> (dx: Double?, dy: Double?, guides: [SnapGuide]) {
    let sx = x.isEmpty ? nil : snapAxis(r, edges: x, horizontal: true)
    let sy = y.isEmpty ? nil : snapAxis(r, edges: y, horizontal: false)
    // Guides are measured on the final box, after both axes have snapped.
    let f = MMRect(x: r.x + (sx?.0 ?? 0), y: r.y + (sy?.0 ?? 0), width: r.width, height: r.height)
    let gx = sx == nil ? [] : (snapAxis(f, edges: x, horizontal: true)?.1 ?? [])
    let gy = sy == nil ? [] : (snapAxis(f, edges: y, horizontal: false)?.1 ?? [])
    return (sx?.0, sy?.0, gx + gy)
  }

  /// Snap a single point (drawing a new box corner or a polygon vertex) to alignment lines.
  public func snap(_ p: MMPoint) -> (x: Double?, y: Double?, guides: [SnapGuide]) {
    let r = MMRect(x: p.x, y: p.y, width: 0, height: 0)
    let s = snap(r, x: .min, y: .min)
    return (s.dx.map { p.x + $0 }, s.dy.map { p.y + $0 }, s.guides)
  }
}
