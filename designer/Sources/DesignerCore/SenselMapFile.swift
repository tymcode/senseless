// SenselMapFile: the text .senselmap format SenselApp reads and writes.
// Layout is documented in docs/OVERLAY_MAPS.md; this mirrors tools/senselmap.c.
import Foundation

public struct SenselMapFile: Equatable {
  public static let currentVersion = 19

  public var version: Int = SenselMapFile.currentVersion
  public var values: [[UInt8]] = []            // regions x 7
  public var valuesOriginal: [[UInt8]] = []
  public var overlay: String = ""              // e.g. "Innovator's", "Buchla Thunder"
  public var name: String = ""                 // often empty; SenselApp labels maps by file name
  public var led: [[UInt8]] = []               // regions x 3
  public var ledOriginal: [[UInt8]] = []
  public var positions: [[Float]] = []         // rows x 4 (x, y, w, h in mm for Innovator's)
  public var positionsOriginal: [[Float]] = []
  public var settings: [[UInt8]] = []          // rows x 5 (shape, r, g, b, reserved)
  public var positionStrings: [String] = []    // version >= 17: one display line per position row

  public init() {}

  public enum ParseError: Error, LocalizedError {
    case notSenselMap
    case malformed(String, line: Int)
    public var errorDescription: String? {
      switch self {
      case .notSenselMap:
        return "Not a text .senselmap file (binary maps from SenselApp before 0.10 aren't supported)."
      case let .malformed(what, line):
        return "Malformed .senselmap: \(what) (line \(line))."
      }
    }
  }

  // MARK: reading

  public init(text: String) throws {
    var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
    if lines.last == "" { lines.removeLast() }
    var pos = 0

    func next() throws -> String {
      guard pos < lines.count else { throw ParseError.malformed("unexpected end of file", line: pos + 1) }
      defer { pos += 1 }
      return lines[pos]
    }
    func nextInt(_ what: String) throws -> Int {
      let s = try next().trimmingCharacters(in: .whitespaces)
      guard let v = Int(s) else { throw ParseError.malformed("expected \(what)", line: pos) }
      return v
    }
    func byteRows(_ rows: Int, _ cols: Int, copies: Int, _ what: String) throws -> [[[UInt8]]] {
      try (0..<copies).map { _ in
        try (0..<rows).map { _ in
          let fields = try next().split(separator: ",", omittingEmptySubsequences: false)
          guard fields.count >= cols else { throw ParseError.malformed("short \(what) row", line: pos) }
          return try fields.prefix(cols).map {
            guard let v = Int($0.trimmingCharacters(in: .whitespaces)), (0...255).contains(v) else {
              throw ParseError.malformed("bad \(what) value '\($0)'", line: pos)
            }
            return UInt8(v)
          }
        }
      }
    }
    func floatRows(_ rows: Int, _ cols: Int, copies: Int) throws -> [[[Float]]] {
      try (0..<copies).map { _ in
        try (0..<rows).map { _ in
          let fields = try next().split(separator: ",", omittingEmptySubsequences: false)
          guard fields.count >= cols else { throw ParseError.malformed("short position row", line: pos) }
          return try fields.prefix(cols).map {
            guard let v = Float($0.trimmingCharacters(in: .whitespaces)) else {
              throw ParseError.malformed("bad position value '\($0)'", line: pos)
            }
            return v
          }
        }
      }
    }

    guard pos < lines.count, lines[pos] == "SenselMap" else { throw ParseError.notSenselMap }
    pos += 1
    version = try nextInt("version")

    var rows = try nextInt("value rows"), cols = try nextInt("value columns")
    let v = try byteRows(rows, cols, copies: 2, "value")
    values = v[0]; valuesOriginal = v[1]
    overlay = try next()
    name = try next()

    rows = try nextInt("LED rows"); cols = try nextInt("LED columns")
    let l = try byteRows(rows, cols, copies: 2, "LED")
    led = l[0]; ledOriginal = l[1]

    rows = try nextInt("position rows"); cols = try nextInt("position columns")
    let p = try floatRows(rows, cols, copies: 2)
    positions = p[0]; positionsOriginal = p[1]

    rows = try nextInt("settings rows"); cols = try nextInt("settings columns")
    settings = try byteRows(rows, cols, copies: 1, "settings")[0]

    if version >= 17 {
      positionStrings = Array(lines[pos..<min(lines.count, pos + positions.count)])
    }
  }

  public init(contentsOf url: URL) throws {
    let data = try Data(contentsOf: url)
    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
      throw ParseError.notSenselMap
    }
    try self.init(text: text)
  }

  // MARK: writing

  /// The text SenselApp would write. Originals default to the current values when empty.
  public func text() -> String {
    var out: [String] = ["SenselMap", String(version)]
    func bytes(_ m: [[UInt8]], cols: Int) -> [String] {
      m.map { row in (0..<cols).map { String($0 < row.count ? row[$0] : 0) }.joined(separator: ",") }
    }
    func floats(_ m: [[Float]], cols: Int) -> [String] {
      m.map { row in (0..<cols).map { SenselMapFile.formatFloat($0 < row.count ? row[$0] : 0) }.joined(separator: ",") }
    }
    func orig<T>(_ o: [[T]], _ cur: [[T]]) -> [[T]] { o.count == cur.count ? o : cur }

    out += [String(values.count), "7"] + bytes(values, cols: 7) + bytes(orig(valuesOriginal, values), cols: 7)
    out += [overlay, name]
    out += [String(led.count), "3"] + bytes(led, cols: 3) + bytes(orig(ledOriginal, led), cols: 3)
    out += [String(positions.count), "4"] + floats(positions, cols: 4) + floats(orig(positionsOriginal, positions), cols: 4)
    out += [String(settings.count), "5"] + bytes(settings, cols: 5)
    if version >= 17 {
      for i in 0..<positions.count { out.append(i < positionStrings.count ? positionStrings[i] : ",,") }
    }
    return out.joined(separator: "\n") + "\n"
  }

  /// C#-style shortest float text: "20", "20.5", "0.125".
  static func formatFloat(_ v: Float) -> String {
    if v == v.rounded(), abs(v) < 1e7 { return String(Int(v)) }
    var s = String(format: "%.4f", v)
    while s.hasSuffix("0") { s.removeLast() }
    if s.hasSuffix(".") { s.removeLast() }
    return s
  }
}
