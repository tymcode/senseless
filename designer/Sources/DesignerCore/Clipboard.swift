// ClipboardContents: what Copy puts on the pasteboard (regions and imported SVG shapes).
import Foundation

public struct ClipboardContents: Codable, Equatable {
  public static let typeIdentifier = "io.github.tymcode.senseless.clipboard"

  public var regions: [Region]
  public var vectors: [VectorElement]

  public init(regions: [Region], vectors: [VectorElement]) {
    self.regions = regions
    self.vectors = vectors
  }

  public var isEmpty: Bool { regions.isEmpty && vectors.isEmpty }

  public func encoded() throws -> Data { try JSONEncoder().encode(self) }
  public static func decode(_ data: Data) -> ClipboardContents? { try? JSONDecoder().decode(Self.self, from: data) }

  /// Copies with new identities, moved by (dx, dy) mm.
  public func instantiated(dx: Double, dy: Double) -> ClipboardContents {
    ClipboardContents(
      regions: regions.map { r in
        var c = r
        c.id = UUID()
        c.offset(dx: dx, dy: dy)
        return c
      },
      vectors: vectors.map { v in
        var c = v
        c.id = UUID()
        c.transform { MMPoint($0.x + dx, $0.y + dy) }
        return c
      })
  }
}
