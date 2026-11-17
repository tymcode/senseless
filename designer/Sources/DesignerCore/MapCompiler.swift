// MapCompiler: compile a SenselMapFile into the Morph's overlay-flash layout using the
// senseless C code (tools/senselmap.c), the same code `senseless map-flash` uses.
import CSenseless
import Foundation

public struct OverlayKindInfo: Hashable {
  public let name: String
  public let slot: Int
  public let page: Int
  public let bodySize: Int
  public let regions: Int
  public let isInnovator: Bool

  public static let all: [OverlayKindInfo] = {
    var count: Int32 = 0
    guard let p = senselmap_overlays(&count) else { return [] }
    return (0..<Int(count)).map { i in
      let o = p[i]
      return OverlayKindInfo(name: String(cString: o.name), slot: Int(o.slot), page: Int(o.page),
                             bodySize: Int(o.body_size), regions: Int(o.regions),
                             isInnovator: o.kind == OVERLAY_KIND_INNOVATOR)
    }
  }()

  public static func named(_ name: String) -> OverlayKindInfo? { all.first { $0.name == name } }
  public static var innovator: OverlayKindInfo { all.first { $0.isInnovator }! }
}

public struct CompiledMap {
  public let overlay: OverlayKindInfo
  public let body: Data      // exactly overlay.bodySize bytes
  public let label: String   // flashed label (generic overlays), = file name without extension
  public let migrated: Bool
}

public enum MapCompileError: Error, LocalizedError {
  case unknownOverlay(String)
  case compiler(String)
  public var errorDescription: String? {
    switch self {
    case let .unknownOverlay(o): return "Unknown overlay \"\(o)\"."
    case let .compiler(m): return m
    }
  }
}

public enum MapCompiler {
  /// Compile via a temporary file so the map goes through exactly the parser and migrations
  /// that the `senseless` CLI uses. `label` becomes the file name (SenselApp's flash label).
  public static func compile(_ map: SenselMapFile, label: String) throws -> CompiledMap {
    guard let info = OverlayKindInfo.named(map.overlay) else { throw MapCompileError.unknownOverlay(map.overlay) }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("morphdesigner-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent(sanitizedFileName(label) + ".senselmap")
    try map.text().write(to: url, atomically: true, encoding: .utf8)

    var cmap = SenselMap()
    var err = [CChar](repeating: 0, count: 256)
    guard senselmap_load(url.path, &cmap, &err, err.count) == 0 else {
      throw MapCompileError.compiler(String(cString: err))
    }
    defer { senselmap_free(&cmap) }
    let migrated = senselmap_upgrade(&cmap) > 0
    guard let cinfo = senselmap_overlay_by_name(map.overlay) else { throw MapCompileError.unknownOverlay(map.overlay) }
    var body = [UInt8](repeating: 0, count: info.bodySize)
    let n = senselmap_compile_body(&cmap, cinfo, &body, &err, err.count)
    guard n >= 0 else { throw MapCompileError.compiler(String(cString: err)) }
    let flashedLabel = withUnsafeBytes(of: &cmap.label) { raw in
      String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
    }
    return CompiledMap(overlay: info, body: Data(body), label: flashedLabel, migrated: migrated)
  }

  /// Build the 96-byte flash header with `overlay`'s slot marked present.
  public static func header(current: Data?, marking overlay: OverlayKindInfo) -> Data {
    guard let cinfo = senselmap_overlay_by_name(overlay.name) else { return Data() }
    var out = [UInt8](repeating: 0, count: Int(SENSELMAP_FLASH_HEADER_LEN))
    if let current, current.count >= Int(SENSELMAP_FLASH_HEADER_LEN) {
      let cur = [UInt8](current.prefix(Int(SENSELMAP_FLASH_HEADER_LEN)))
      senselmap_build_header(cur, cinfo, &out)
    } else {
      senselmap_build_header(nil, cinfo, &out)
    }
    return Data(out)
  }

  /// File names SenselApp can use: no path separators or control characters.
  public static func sanitizedFileName(_ s: String) -> String {
    let bad = CharacterSet(charactersIn: "/\\:\0").union(.controlCharacters)
    let cleaned = s.unicodeScalars.map { bad.contains($0) ? "-" : Character($0) }
    let r = String(cleaned).trimmingCharacters(in: .whitespaces)
    return r.isEmpty ? "Untitled" : r
  }
}
