// MorphDevice: talk to a connected Morph over the Sensel API (the senseless LibSensel build).
// All calls block; run them off the main thread.
import CSenseless
import Foundation

public struct MorphDeviceInfo: Identifiable, Hashable {
  public let index: Int
  public let serial: String
  public let port: String
  public var id: String { serial + port }
}

public struct StoredMap: Hashable {
  public let overlay: String
  public let label: String?
}

public enum MorphError: Error, LocalizedError {
  case noDevice
  case openFailed
  case readFailed
  case writeFailed(backup: URL)
  case firmwareTooOld(String)
  case busy
  public var errorDescription: String? {
    switch self {
    case .noDevice: return "No Morph found. Check the USB cable."
    case .openFailed:
      return "Couldn't open the Morph. Quit other programs using it (SenselApp, senseless-mpe) and try again."
    case .readFailed: return "Couldn't read the Morph's map storage."
    case let .writeFailed(b): return "Writing to the Morph failed. Your previous maps are saved in \(b.path)."
    case let .firmwareTooOld(v): return "Firmware \(v) is too old for map format v19; SenselApp required a firmware update first."
    case .busy: return "The Morph is busy."
    }
  }
}

public enum MorphDevice {
  private static let lock = NSLock()   // LibSensel isn't re-entrant for one device

  public static func list() -> [MorphDeviceInfo] {
    lock.lock(); defer { lock.unlock() }
    var l = SenselDeviceList()
    guard senselGetDeviceList(&l) == SENSEL_OK else { return [] }
    return withUnsafeBytes(of: &l.devices) { raw in
      let devs = raw.bindMemory(to: SenselDeviceID.self)
      return (0..<Int(l.num_devices)).map { i in
        var d = devs[i]
        let serial = withUnsafeBytes(of: &d.serial_num) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        let port = withUnsafeBytes(of: &d.com_port) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        return MorphDeviceInfo(index: Int(d.idx), serial: serial, port: port)
      }
    }
  }

  private static func withDevice<T>(_ device: MorphDeviceInfo?, _ body: (SENSEL_HANDLE) throws -> T) throws -> T {
    lock.lock(); defer { lock.unlock() }
    var l = SenselDeviceList()
    guard senselGetDeviceList(&l) == SENSEL_OK, l.num_devices > 0 else { throw MorphError.noDevice }
    let idx = UInt8(device?.index ?? Int(l.devices.0.idx))
    var h: SENSEL_HANDLE?
    guard senselOpenDeviceByID(&h, idx) == SENSEL_OK, let handle = h else { throw MorphError.openFailed }
    defer { senselClose(handle) }
    return try body(handle)
  }

  public static func firmwareVersion(_ device: MorphDeviceInfo? = nil) throws -> String {
    try withDevice(device) { h in
      var fw = SenselFirmwareInfo()
      senselGetFirmwareInfo(h, &fw)
      return "\(fw.fw_version_major).\(fw.fw_version_minor).\(fw.fw_version_build)"
    }
  }

  public static func readFlash(_ device: MorphDeviceInfo? = nil) throws -> Data {
    try withDevice(device) { try readFlash(handle: $0) }
  }

  private static func readFlash(handle h: SENSEL_HANDLE) throws -> Data {
    let size = Int(SENSELESS_OVERLAY_FLASH_SIZE)
    var buf = [UInt8](repeating: 0xFF, count: size)
    var len: UInt32 = 0
    guard senselessReadOverlayFlash(h, &buf, UInt32(size), &len) == SENSEL_OK else { throw MorphError.readFailed }
    return Data(buf)
  }

  /// Maps present in a flash image (as `senseless overlays` lists them).
  public static func storedMaps(in flash: Data) -> [StoredMap] {
    let b = [UInt8](flash)
    guard b.count >= 96, b[0] == 0xCA, b[1] == 0xFE, b[2] == 0xFE, b[3] == 0xED else { return [] }
    return OverlayKindInfo.all.compactMap { o in
      guard b[o.slot] != 0xFF else { return nil }
      let off = Int(b[o.slot + 1]) << 8
      var label: String?
      if !o.isInnovator {
        var p = off + 4 + o.regions * 10
        if p + 2 < b.count, b[p] == 0x0D, b[p + 1] == 0x0D {
          p += 2
          var s: [UInt8] = []
          while p < b.count, b[p] != 0x0D { s.append(b[p]); p += 1 }
          label = String(decoding: s, as: UTF8.self)
        }
      }
      return StoredMap(overlay: o.name, label: label)
    }
  }

  /// Flash one compiled map into its overlay slot, keeping the other slots. A full backup of
  /// the map storage is written to `backupDirectory` first; its URL is returned.
  @discardableResult
  public static func flash(_ map: CompiledMap, to device: MorphDeviceInfo? = nil, backupDirectory: URL) throws -> URL {
    try withDevice(device) { h in
      var fw = SenselFirmwareInfo()
      senselGetFirmwareInfo(h, &fw)
      if fw.fw_version_major == 0, fw.fw_version_minor < 19 {
        throw MorphError.firmwareTooOld("\(fw.fw_version_major).\(fw.fw_version_minor)")
      }
      let current = try readFlash(handle: h)
      try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
      let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                              formatOptions: [.withFullDate, .withTime])
        .replacingOccurrences(of: ":", with: "")
      let backup = backupDirectory.appendingPathComponent("morph-overlays-\(stamp).bin")
      try current.write(to: backup)

      let header = MapCompiler.header(current: current, marking: map.overlay)
      let body = [UInt8](map.body)
      let hdr = [UInt8](header)
      let reg = UInt8(SENSELESS_REG_FLASH_OVERLAYS)
      // Same order as SenselApp: body, then header, then apply + reset.
      guard senselessWriteRegVSOffset(h, reg, body, UInt32(body.count), UInt32(map.overlay.page << 8)) == SENSEL_OK,
            senselessWriteRegVSOffset(h, reg, hdr, UInt32(hdr.count), 0) == SENSEL_OK else {
        throw MorphError.writeFailed(backup: backup)
      }
      senselessApplyAndReset(h)
      return backup
    }
  }
}
