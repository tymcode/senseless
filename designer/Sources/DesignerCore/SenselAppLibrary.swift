// SenselAppLibrary: SenselApp's own map library. SenselApp (Unity) keeps maps as
// <persistentDataPath>/<overlay name>/<map name>.senselmap and lists every overlay that
// has a folder there, so installing a map means writing it into that folder.
import Foundation

public enum SenselAppLibrary {
  /// Unity's Application.persistentDataPath for SenselApp on macOS.
  public static var directory: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/unity.Sensel.SenselApp", isDirectory: true)
  }

  /// SenselApp creates its data folder on first launch.
  public static var exists: Bool {
    var isDir: ObjCBool = false
    return FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir) && isDir.boolValue
  }

  public static func url(overlay: String, name: String) -> URL {
    directory.appendingPathComponent(MapCompiler.sanitizedFileName(overlay), isDirectory: true)
      .appendingPathComponent(MapCompiler.sanitizedFileName(name) + ".senselmap")
  }

  /// Installed maps, grouped by overlay.
  public static func installed() -> [String: [URL]] {
    let fm = FileManager.default
    guard let dirs = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [:] }
    var out: [String: [URL]] = [:]
    for d in dirs where OverlayKindInfo.named(d.lastPathComponent) != nil {
      let maps = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil))?
        .filter { $0.pathExtension == "senselmap" } ?? []
      out[d.lastPathComponent] = maps.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    return out
  }

  /// Write `map` into SenselApp's library. Returns the file written.
  @discardableResult
  public static func install(_ map: SenselMapFile, name: String, overwrite: Bool) throws -> URL {
    let url = url(overlay: map.overlay, name: name)
    if !overwrite, FileManager.default.fileExists(atPath: url.path) {
      throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path])
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try map.text().write(to: url, atomically: true, encoding: .utf8)
    return url
  }
}
