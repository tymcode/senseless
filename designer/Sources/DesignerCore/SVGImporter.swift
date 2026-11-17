// SVGImporter: turns an SVG document into VectorElements (polylines in mm) that the user can
// keep, delete, or convert to regions. Supports the static subset design tools export:
// path / rect / circle / ellipse / line / polyline / polygon, nested <g> with transforms,
// presentation attributes and style="", and viewBox + physical units.
import Foundation

public struct SVGImportResult {
  public var elements: [VectorElement]
  public var sizeMM: (width: Double, height: Double)
  public var hasPhysicalSize: Bool          // width/height given in mm, cm, in, pt or pc
}

public enum SVGImportError: Error, LocalizedError {
  case parse(String)
  case empty
  public var errorDescription: String? {
    switch self {
    case let .parse(m): return "Couldn't read the SVG: \(m)"
    case .empty: return "The SVG has no shapes this importer understands (paths, rectangles, circles, ellipses, lines, polygons)."
    }
  }
}

public enum SVGImporter {
  public static func load(_ data: Data) throws -> SVGImportResult {
    let d = Delegate()
    let p = XMLParser(data: data)
    p.delegate = d
    p.shouldResolveExternalEntities = false
    if !p.parse(), d.elements.isEmpty {
      throw SVGImportError.parse(p.parserError?.localizedDescription ?? "invalid XML")
    }
    guard !d.elements.isEmpty else { throw SVGImportError.empty }
    return SVGImportResult(elements: d.elements, sizeMM: (d.docWidthMM, d.docHeightMM), hasPhysicalSize: d.physical)
  }

  /// Place imported elements on the surface: physical-size SVGs that fit keep their size
  /// (top-left aligned); anything else is scaled to fit, centred.
  public static func place(_ r: SVGImportResult) -> [VectorElement] {
    let all = r.elements.flatMap { $0.subpaths.flatMap { $0 } }
    guard !all.isEmpty else { return r.elements }
    let docW = r.sizeMM.width > 0 ? r.sizeMM.width : MMRect.bounding(all).maxX
    let docH = r.sizeMM.height > 0 ? r.sizeMM.height : MMRect.bounding(all).maxY
    if r.hasPhysicalSize, docW <= Surface.width + 0.01, docH <= Surface.height + 0.01 { return r.elements }
    let s = min(Surface.width / max(docW, 1e-6), Surface.height / max(docH, 1e-6))
    let ox = (Surface.width - docW * s) / 2, oy = (Surface.height - docH * s) / 2
    return r.elements.map { e in
      var e = e
      e.transform { MMPoint($0.x * s + ox, $0.y * s + oy) }
      return e
    }
  }

  // MARK: - parser

  struct Affine {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0
    func apply(_ x: Double, _ y: Double) -> (Double, Double) { (a * x + c * y + e, b * x + d * y + f) }
    static func * (l: Affine, r: Affine) -> Affine {   // l applied after r
      Affine(a: l.a * r.a + l.c * r.b, b: l.b * r.a + l.d * r.b,
             c: l.a * r.c + l.c * r.d, d: l.b * r.c + l.d * r.d,
             e: l.a * r.e + l.c * r.f + l.e, f: l.b * r.e + l.d * r.f + l.f)
    }
    var scale: Double { sqrt(abs(a * d - b * c)) }
  }

  struct Style {
    var fill: RGB? = RGB(0, 0, 0)
    var stroke: RGB? = nil
    var hidden = false
  }

  final class Delegate: NSObject, XMLParserDelegate {
    var elements: [VectorElement] = []
    var docWidthMM = 0.0, docHeightMM = 0.0, physical = false
    private var stack: [(Affine, Style, Bool)] = []   // transform, style, skip subtree
    private var root = Affine()
    private var counts: [String: Int] = [:]

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes a: [String: String] = [:]) {
      let tag = name.split(separator: ":").last.map(String.init) ?? name
      let (parentT, parentS, parentSkip) = stack.last ?? (root, Style(), false)
      var skip = parentSkip || ["defs", "clipPath", "mask", "symbol", "marker", "pattern", "metadata",
                                "title", "desc", "style", "linearGradient", "radialGradient", "text"].contains(tag)
      var style = parentS
      applyStyle(a, to: &style)
      if style.hidden { skip = true }

      if tag == "svg" && stack.isEmpty {
        setupRoot(a)
        stack.append((root, style, skip))
        return
      }
      let t = parentT * parseTransform(a["transform"] ?? "")
      stack.append((t, style, skip))
      guard !skip else { return }

      var subpaths: [[(Double, Double)]] = []
      var closed: [Bool] = []
      switch tag {
      case "path":
        (subpaths, closed) = PathParser.parse(a["d"] ?? "")
      case "rect":
        let x = num(a["x"]), y = num(a["y"]), w = num(a["width"]), h = num(a["height"])
        guard w > 0, h > 0 else { return }
        subpaths = [[(x, y), (x + w, y), (x + w, y + h), (x, y + h)]]; closed = [true]
      case "circle", "ellipse":
        let cx = num(a["cx"]), cy = num(a["cy"])
        let rx = tag == "circle" ? num(a["r"]) : num(a["rx"]), ry = tag == "circle" ? num(a["r"]) : num(a["ry"])
        guard rx > 0, ry > 0 else { return }
        subpaths = [(0..<64).map { i in
          let t = Double(i) / 64 * 2 * .pi
          return (cx + cos(t) * rx, cy + sin(t) * ry)
        }]
        closed = [true]
      case "line":
        subpaths = [[(num(a["x1"]), num(a["y1"])), (num(a["x2"]), num(a["y2"]))]]; closed = [false]
      case "polyline", "polygon":
        let n = PathParser.numbers(a["points"] ?? "")
        guard n.count >= 4 else { return }
        subpaths = [stride(from: 0, to: n.count - 1, by: 2).map { (n[$0], n[$0 + 1]) }]
        closed = [tag == "polygon"]
      default:
        return
      }
      let mm = subpaths.map { $0.map { p -> MMPoint in let q = t.apply(p.0, p.1); return MMPoint(q.0, q.1) } }
        .filter { $0.count >= 2 }
      guard !mm.isEmpty else { return }
      counts[tag, default: 0] += 1
      let label = a["id"].map { "\(tag) #\($0)" } ?? "\(tag) \(counts[tag]!)"
      elements.append(VectorElement(name: label, subpaths: mm, closed: Array(closed.prefix(mm.count)),
                                    stroke: style.stroke, fill: style.fill))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
      _ = stack.popLast()
    }

    private func setupRoot(_ a: [String: String]) {
      let (w, wUnit) = length(a["width"])
      let (h, hUnit) = length(a["height"])
      let vb = PathParser.numbers(a["viewBox"] ?? "")
      let mmPer: (String) -> Double? = { u in
        switch u {
        case "mm": return 1
        case "cm": return 10
        case "in": return 25.4
        case "pt": return 25.4 / 72
        case "pc": return 25.4 / 6
        case "px", "": return 25.4 / 96
        default: return nil
        }
      }
      physical = ["mm", "cm", "in", "pt", "pc"].contains(wUnit)
      let wmm = w.map { $0 * (mmPer(wUnit) ?? 25.4 / 96) }
      let hmm = h.map { $0 * (mmPer(hUnit) ?? 25.4 / 96) }
      if vb.count == 4, vb[2] > 0, vb[3] > 0 {
        let sx = (wmm ?? vb[2] * 25.4 / 96) / vb[2]
        let sy = (hmm ?? (wmm != nil ? vb[3] * sx : vb[3] * 25.4 / 96)) / vb[3]
        let s = min(sx, sy)   // preserveAspectRatio xMidYMid meet
        docWidthMM = wmm ?? vb[2] * s
        docHeightMM = hmm ?? vb[3] * s
        let ox = (docWidthMM - vb[2] * s) / 2 - vb[0] * s
        let oy = (docHeightMM - vb[3] * s) / 2 - vb[1] * s
        root = Affine(a: s, b: 0, c: 0, d: s, e: ox, f: oy)
      } else {
        let s = 25.4 / 96
        docWidthMM = wmm ?? 0
        docHeightMM = hmm ?? 0
        root = Affine(a: mmPer(wUnit) ?? s, b: 0, c: 0, d: mmPer(hUnit) ?? s, e: 0, f: 0)
      }
    }

    private func applyStyle(_ a: [String: String], to s: inout Style) {
      var props = a
      for decl in (a["style"] ?? "").split(separator: ";") {
        let kv = decl.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if kv.count == 2 { props[kv[0]] = kv[1] }
      }
      if let f = props["fill"] { s.fill = color(f, current: s.fill) }
      if let st = props["stroke"] { s.stroke = color(st, current: s.stroke) }
      if props["display"] == "none" || props["visibility"] == "hidden" { s.hidden = true }
    }

    private func color(_ v: String, current: RGB?) -> RGB? {
      let v = v.trimmingCharacters(in: .whitespaces).lowercased()
      if v == "none" || v == "transparent" { return nil }
      if v.hasPrefix("url(") { return RGB(128, 128, 128) }
      if v == "currentcolor" || v == "inherit" { return current ?? RGB(0, 0, 0) }
      if v.hasPrefix("#") {
        let h = String(v.dropFirst())
        let full = h.count == 3 ? h.map { "\($0)\($0)" }.joined() : String(h.prefix(6))
        if let n = UInt32(full, radix: 16) { return RGB(UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)) }
      }
      if v.hasPrefix("rgb") {
        let n = PathParser.numbers(v.replacingOccurrences(of: "%", with: ""))
        if n.count >= 3 {
          let scale = v.contains("%") ? 2.55 : 1
          return RGB(UInt8(max(0, min(255, n[0] * scale))), UInt8(max(0, min(255, n[1] * scale))),
                     UInt8(max(0, min(255, n[2] * scale))))
        }
      }
      let named: [String: RGB] = ["black": RGB(0, 0, 0), "white": RGB(255, 255, 255), "red": RGB(255, 0, 0),
                                  "green": RGB(0, 128, 0), "blue": RGB(0, 0, 255), "gray": RGB(128, 128, 128),
                                  "grey": RGB(128, 128, 128), "yellow": RGB(255, 255, 0), "orange": RGB(255, 165, 0)]
      return named[v] ?? RGB(0, 0, 0)
    }

    private func num(_ s: String?) -> Double { length(s).0 ?? 0 }

    private func length(_ s: String?) -> (Double?, String) {
      guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return (nil, "") }
      let unit = String(s.reversed().prefix { $0.isLetter || $0 == "%" }.reversed())
      return (Double(s.dropLast(unit.count)), unit)
    }

    private func parseTransform(_ s: String) -> Affine {
      var result = Affine()
      let scanner = s as NSString
      let re = try! NSRegularExpression(pattern: "(matrix|translate|scale|rotate|skewX|skewY)\\s*\\(([^)]*)\\)")
      for m in re.matches(in: s, range: NSRange(location: 0, length: scanner.length)) {
        let fn = scanner.substring(with: m.range(at: 1))
        let n = PathParser.numbers(scanner.substring(with: m.range(at: 2)))
        var t = Affine()
        switch fn {
        case "matrix" where n.count == 6: t = Affine(a: n[0], b: n[1], c: n[2], d: n[3], e: n[4], f: n[5])
        case "translate": t = Affine(a: 1, b: 0, c: 0, d: 1, e: n.first ?? 0, f: n.count > 1 ? n[1] : 0)
        case "scale": let sx = n.first ?? 1; t = Affine(a: sx, b: 0, c: 0, d: n.count > 1 ? n[1] : sx, e: 0, f: 0)
        case "rotate":
          let r = (n.first ?? 0) * .pi / 180
          let rot = Affine(a: cos(r), b: sin(r), c: -sin(r), d: cos(r), e: 0, f: 0)
          if n.count >= 3 {
            t = Affine(a: 1, b: 0, c: 0, d: 1, e: n[1], f: n[2]) * rot * Affine(a: 1, b: 0, c: 0, d: 1, e: -n[1], f: -n[2])
          } else { t = rot }
        case "skewX": t = Affine(a: 1, b: 0, c: tan((n.first ?? 0) * .pi / 180), d: 1, e: 0, f: 0)
        case "skewY": t = Affine(a: 1, b: tan((n.first ?? 0) * .pi / 180), c: 0, d: 1, e: 0, f: 0)
        default: continue
        }
        result = result * t
      }
      return result
    }
  }
}

/// SVG path data -> flattened subpaths.
enum PathParser {
  static func numbers(_ s: String) -> [Double] {
    var out: [Double] = []
    var tok = Tokenizer(Array(s.utf8))
    while let n = tok.number() { out.append(n) }
    return out
  }

  struct Tokenizer {
    let b: [UInt8]
    var i = 0
    init(_ b: [UInt8]) { self.b = b }
    mutating func skipSeparators() {
      while i < b.count, b[i] == 0x20 || b[i] == 0x2C || b[i] == 0x09 || b[i] == 0x0A || b[i] == 0x0D { i += 1 }
    }
    mutating func command() -> UInt8? {
      skipSeparators()
      guard i < b.count else { return nil }
      let c = b[i]
      if (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A), c != 0x65, c != 0x45 { i += 1; return c }
      return nil
    }
    mutating func atNumber() -> Bool {
      skipSeparators()
      guard i < b.count else { return false }
      let c = b[i]
      return (c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x2B || c == 0x2E
    }
    mutating func number() -> Double? {
      skipSeparators()
      // Skip anything that can't start a number (lets numbers() scan "rgb(…)", "1px" etc.).
      while i < b.count, !((b[i] >= 0x30 && b[i] <= 0x39) || b[i] == 0x2D || b[i] == 0x2B || b[i] == 0x2E) { i += 1 }
      let start = i
      if i < b.count, b[i] == 0x2D || b[i] == 0x2B { i += 1 }
      var sawDot = false, sawDigit = false
      while i < b.count {
        let c = b[i]
        if c >= 0x30 && c <= 0x39 { sawDigit = true; i += 1 }
        else if c == 0x2E && !sawDot { sawDot = true; i += 1 }
        else { break }
      }
      if sawDigit, i < b.count, b[i] == 0x65 || b[i] == 0x45 {
        var j = i + 1
        if j < b.count, b[j] == 0x2D || b[j] == 0x2B { j += 1 }
        if j < b.count, b[j] >= 0x30 && b[j] <= 0x39 {
          i = j
          while i < b.count, b[i] >= 0x30 && b[i] <= 0x39 { i += 1 }
        }
      }
      guard sawDigit else { return nil }
      return Double(String(decoding: b[start..<i], as: UTF8.self))
    }
    mutating func flag() -> Bool? {   // arc flags may be written without separators: "a1 1 0 00 1 2"
      skipSeparators()
      guard i < b.count, b[i] == 0x30 || b[i] == 0x31 else { return nil }
      defer { i += 1 }
      return b[i] == 0x31
    }
  }

  static func parse(_ d: String) -> ([[(Double, Double)]], [Bool]) {
    var t = Tokenizer(Array(d.utf8))
    var subs: [[(Double, Double)]] = []
    var closed: [Bool] = []
    var cur: [(Double, Double)] = []
    var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0
    var lastCtrl: (Double, Double)? = nil, lastQuad: (Double, Double)? = nil
    var cmd: UInt8 = 0

    func flush(_ isClosed: Bool) {
      if cur.count >= 2 { subs.append(cur); closed.append(isClosed) }
      cur = []
    }
    func lineTo(_ nx: Double, _ ny: Double) { if cur.isEmpty { cur.append((x, y)) }; cur.append((nx, ny)); x = nx; y = ny }
    func cubic(_ c1: (Double, Double), _ c2: (Double, Double), _ e: (Double, Double)) {
      if cur.isEmpty { cur.append((x, y)) }
      let p0 = (x, y)
      for k in 1...16 {
        let s = Double(k) / 16, u = 1 - s
        let px = u * u * u * p0.0 + 3 * u * u * s * c1.0 + 3 * u * s * s * c2.0 + s * s * s * e.0
        let py = u * u * u * p0.1 + 3 * u * u * s * c1.1 + 3 * u * s * s * c2.1 + s * s * s * e.1
        cur.append((px, py))
      }
      x = e.0; y = e.1
    }
    func quad(_ c: (Double, Double), _ e: (Double, Double)) {
      cubic((x + 2.0 / 3 * (c.0 - x), y + 2.0 / 3 * (c.1 - y)),
            (e.0 + 2.0 / 3 * (c.0 - e.0), e.1 + 2.0 / 3 * (c.1 - e.1)), e)
    }
    func arc(_ rx0: Double, _ ry0: Double, _ phiDeg: Double, _ large: Bool, _ sweep: Bool, _ ex: Double, _ ey: Double) {
      var rx = abs(rx0), ry = abs(ry0)
      if rx == 0 || ry == 0 || (x == ex && y == ey) { lineTo(ex, ey); return }
      let phi = phiDeg * .pi / 180, cp = cos(phi), sp = sin(phi)
      let dx = (x - ex) / 2, dy = (y - ey) / 2
      let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
      let lam = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
      if lam > 1 { rx *= sqrt(lam); ry *= sqrt(lam) }
      let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
      let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
      var co = sqrt(max(0, num / den))
      if large == sweep { co = -co }
      let cx1 = co * rx * y1 / ry, cy1 = -co * ry * x1 / rx
      let cx = cp * cx1 - sp * cy1 + (x + ex) / 2, cy = sp * cx1 + cp * cy1 + (y + ey) / 2
      func ang(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
        atan2(ux * vy - uy * vx, ux * vx + uy * vy)
      }
      let t1 = ang(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
      var dt = ang((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
      if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
      if cur.isEmpty { cur.append((x, y)) }
      let n = max(4, Int(abs(dt) / (.pi / 16)))
      for k in 1...n {
        let a = t1 + dt * Double(k) / Double(n)
        cur.append((cx + rx * cos(a) * cp - ry * sin(a) * sp, cy + rx * cos(a) * sp + ry * sin(a) * cp))
      }
      x = ex; y = ey
    }

    while true {
      if let c = t.command() { cmd = c } else if !t.atNumber() { break }
      let rel = cmd >= 0x61
      let ox = rel ? x : 0, oy = rel ? y : 0
      switch cmd | 0x20 {   // lower-case
      case 0x6D:   // m
        guard let nx = t.number(), let ny = t.number() else { return (subs, closed) }
        flush(false)
        x = ox + nx; y = oy + ny; sx = x; sy = y
        cur = [(x, y)]
        cmd = rel ? 0x6C : 0x4C   // subsequent pairs are line-tos
        lastCtrl = nil; lastQuad = nil
        continue
      case 0x6C:   // l
        guard let nx = t.number(), let ny = t.number() else { return (subs, closed) }
        lineTo(ox + nx, oy + ny); lastCtrl = nil; lastQuad = nil
      case 0x68:   // h
        guard let nx = t.number() else { return (subs, closed) }
        lineTo(ox + nx, y); lastCtrl = nil; lastQuad = nil
      case 0x76:   // v
        guard let ny = t.number() else { return (subs, closed) }
        lineTo(x, (rel ? y : 0) + ny); lastCtrl = nil; lastQuad = nil
      case 0x63:   // c
        guard let a = t.number(), let b = t.number(), let c = t.number(), let d = t.number(),
              let e = t.number(), let f = t.number() else { return (subs, closed) }
        let c2 = (ox + c, oy + d)
        cubic((ox + a, oy + b), c2, (ox + e, oy + f)); lastCtrl = c2; lastQuad = nil
      case 0x73:   // s
        guard let c = t.number(), let d = t.number(), let e = t.number(), let f = t.number() else { return (subs, closed) }
        let c1 = lastCtrl.map { (2 * x - $0.0, 2 * y - $0.1) } ?? (x, y)
        let c2 = (ox + c, oy + d)
        cubic(c1, c2, (ox + e, oy + f)); lastCtrl = c2; lastQuad = nil
      case 0x71:   // q
        guard let a = t.number(), let b = t.number(), let e = t.number(), let f = t.number() else { return (subs, closed) }
        let c = (ox + a, oy + b)
        quad(c, (ox + e, oy + f)); lastQuad = c; lastCtrl = nil
      case 0x74:   // t
        guard let e = t.number(), let f = t.number() else { return (subs, closed) }
        let c = lastQuad.map { (2 * x - $0.0, 2 * y - $0.1) } ?? (x, y)
        quad(c, (ox + e, oy + f)); lastQuad = c; lastCtrl = nil
      case 0x61:   // a
        guard let rx = t.number(), let ry = t.number(), let rot = t.number(),
              let large = t.flag(), let sweep = t.flag(), let ex = t.number(), let ey = t.number() else { return (subs, closed) }
        arc(rx, ry, rot, large, sweep, ox + ex, oy + ey); lastCtrl = nil; lastQuad = nil
      case 0x7A:   // z
        if !cur.isEmpty { flush(true) }
        x = sx; y = sy
        lastCtrl = nil; lastQuad = nil
        cmd = 0
        continue
      default:
        return (subs, closed)
      }
    }
    flush(false)
    return (subs, closed)
  }
}
