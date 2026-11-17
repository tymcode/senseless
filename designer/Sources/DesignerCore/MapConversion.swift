// Converting between editable designs (MorphDesign) and firmware maps (SenselMapFile).
import Foundation

public struct ExportWarning: Hashable, CustomStringConvertible {
  public let regionName: String
  public let message: String
  public var description: String { regionName.isEmpty ? message : "\(regionName): \(message)" }
}

public enum MapConversionError: Error, LocalizedError {
  case tooManyRegions(Int, max: Int)
  case regionCountMismatch(have: Int, need: Int)
  case missingBaseMap(String)
  public var errorDescription: String? {
    switch self {
    case let .tooManyRegions(n, max):
      return "The Morph's Innovator's overlay holds at most \(max) regions; this design has \(n). " +
        "Delete some, or export a host layout for senseless-mpe instead (no limit)."
    case let .regionCountMismatch(have, need):
      return "This overlay has \(need) fixed regions, but the design has \(have)."
    case let .missingBaseMap(o):
      return "The design for \(o) has no base map to export from."
    }
  }
}

public enum MapConversion {
  public static let innovatorRegions = 96

  // MARK: map -> design

  public static func design(from map: SenselMapFile, fileLabel: String) -> MorphDesign {
    var d = MorphDesign()
    d.overlay = map.overlay
    d.name = map.name.isEmpty ? fileLabel : map.name
    if map.overlay == "Innovator's" {
      for i in 0..<map.values.count {
        guard i < map.positions.count, map.positions[i].count >= 4, map.positions[i][2] > 0 else { continue }
        let p = map.positions[i].map(Double.init)
        let s = i < map.settings.count ? map.settings[i] : [0, 76, 76, 76, 0]
        let shape: RegionShape = s.first == 1 ? .oval : s.first == 2 ? .hex : .rect
        var r = Region(shape: shape, frame: MMRect(x: p[0], y: p[1], width: p[2], height: p[3]))
        r.values = map.values[i]
        if i < map.led.count { r.led = map.led[i] }
        if s.count >= 4 { r.color = RGB(s[1], s[2], s[3]) }
        if i < map.positionStrings.count { r.strings = map.positionStrings[i] }
        r.name = "Region \(i + 1)"
        d.regions.append(r)
      }
    } else {
      d.baseMap = map
      for i in 0..<map.values.count {
        var r = Region(shape: .rect, frame: MMRect(x: 0, y: 0, width: 0, height: 0))
        r.values = map.values[i]
        if i < map.led.count { r.led = map.led[i] }
        r.name = "Region \(i + 1)"
        d.regions.append(r)
      }
    }
    return d
  }

  // MARK: design -> map

  public static func map(from design: MorphDesign) throws -> (SenselMapFile, [ExportWarning]) {
    var warnings: [ExportWarning] = []
    if !design.isFreeLayout {
      guard var map = design.baseMap else { throw MapConversionError.missingBaseMap(design.overlay) }
      guard design.regions.count == map.values.count else {
        throw MapConversionError.regionCountMismatch(have: design.regions.count, need: map.values.count)
      }
      for (i, r) in design.regions.enumerated() {
        map.values[i] = RegionFunction(values: r.values).values
        if i < map.led.count { map.led[i] = paddedLED(r.led) }
      }
      map.version = max(map.version, SenselMapFile.currentVersion)
      map.valuesOriginal = map.values
      map.ledOriginal = map.led
      return (map, warnings)
    }

    let regions = design.regions
    guard regions.count <= innovatorRegions else {
      throw MapConversionError.tooManyRegions(regions.count, max: innovatorRegions)
    }
    var map = SenselMapFile()
    map.version = SenselMapFile.currentVersion
    map.overlay = "Innovator's"
    map.name = ""   // SenselApp leaves this empty and labels maps by file name
    map.values = Array(repeating: [0, 0, 0, 0, 0, 0, 0], count: innovatorRegions)
    map.led = Array(repeating: [0, 0, 0], count: innovatorRegions)
    map.positions = Array(repeating: [0, 0, 0, 0], count: innovatorRegions)
    map.settings = Array(repeating: [0, 76, 76, 76, 0], count: innovatorRegions)
    map.positionStrings = Array(repeating: ",,", count: innovatorRegions)

    for (i, r) in regions.enumerated() {
      var f = r.frame
      let name = r.name.isEmpty ? "Region \(i + 1)" : r.name
      if r.shape == .polygon {
        warnings.append(ExportWarning(regionName: name,
          message: "polygon exported to the Morph as its bounding rectangle (the firmware only knows rectangles, ovals and hexagons)"))
      }
      let clipped = clip(f)
      if clipped != f {
        warnings.append(ExportWarning(regionName: name, message: "extends past the 230 × 130 mm surface; clipped"))
        f = clipped
      }
      if f.width < 1 || f.height < 1 {
        warnings.append(ExportWarning(regionName: name, message: "smaller than 1 mm; skipped"))
        continue
      }
      map.values[i] = RegionFunction(values: r.values).values
      map.led[i] = paddedLED(r.led)
      // Positions are flashed as 8.8 fixed point; round to 1/256 mm so the file matches the device.
      map.positions[i] = [f.x, f.y, f.width, f.height].map { Float(($0 * 256).rounded() / 256) }
      map.settings[i] = [r.shape.firmwareShape ?? 0, r.color.r, r.color.g, r.color.b, 0]
      map.positionStrings[i] = r.strings
    }
    map.valuesOriginal = map.values
    map.ledOriginal = map.led
    map.positionsOriginal = map.positions
    return (map, warnings)
  }

  static func clip(_ f: MMRect) -> MMRect {
    let x0 = max(0, f.x), y0 = max(0, f.y)
    let x1 = min(Surface.width, f.maxX), y1 = min(Surface.height, f.maxY)
    return MMRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
  }

  static func paddedLED(_ l: [UInt8]) -> [UInt8] { Array((l + [0, 0, 0]).prefix(3)) }
}
