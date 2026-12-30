import CSenseless
import Foundation
import XCTest
@testable import DesignerCore

final class DesignerCoreTests: XCTestCase {
  let fixtures = Bundle.module.resourceURL!.appendingPathComponent("Fixtures")

  /// Compile a .senselmap file directly with the C code (what `senseless map-flash` flashes).
  func cCompile(_ url: URL) throws -> Data {
    var m = SenselMap()
    var err = [CChar](repeating: 0, count: 256)
    guard senselmap_load(url.path, &m, &err, err.count) == 0 else { throw MapCompileError.compiler(String(cString: err)) }
    defer { senselmap_free(&m) }
    senselmap_upgrade(&m)
    let info = senselmap_overlay_by_name(&m.overlay.0)!
    var body = [UInt8](repeating: 0, count: Int(info.pointee.body_size))
    guard senselmap_compile_body(&m, info, &body, &err, err.count) >= 0 else { throw MapCompileError.compiler(String(cString: err)) }
    return Data(body)
  }

  func assertRoundTrip(_ url: URL, file: StaticString = #filePath, line: UInt = #line) throws {
    let map = try SenselMapFile(contentsOf: url)
    let reparsed = try SenselMapFile(text: map.text())
    XCTAssertEqual(map, reparsed, "text round trip: \(url.lastPathComponent)", file: file, line: line)
    let label = url.deletingPathExtension().lastPathComponent
    let viaSwift = try MapCompiler.compile(map, label: label)
    XCTAssertEqual(viaSwift.body, try cCompile(url), "compiled body: \(url.lastPathComponent)", file: file, line: line)
    XCTAssertEqual(viaSwift.label, label)
  }

  func testFixtureRoundTrip() throws {
    try assertRoundTrip(fixtures.appendingPathComponent("fixture-no-overlay.senselmap"))
  }

  /// Sensel's published maps (not vendored; set SENSEL_MAPS_DIR or keep the sensel-controller-scripts
  /// checkout next to senseless).
  func testSenselPublishedMapsRoundTrip() throws {
    let env = ProcessInfo.processInfo.environment["SENSEL_MAPS_DIR"]
    let here = URL(fileURLWithPath: #filePath)
    let dir = env.map { URL(fileURLWithPath: $0) } ??
      here.deletingLastPathComponent().appendingPathComponent("../../../../sensel-controller-scripts").standardized
    guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else {
      throw XCTSkip("Sensel controller-scripts not found at \(dir.path)")
    }
    let maps = e.compactMap { $0 as? URL }.filter { $0.pathExtension == "senselmap" }
    guard !maps.isEmpty else { throw XCTSkip("no .senselmap files in \(dir.path)") }
    for url in maps { try assertRoundTrip(url) }

    // Innovator's map -> design -> map gives the same firmware bytes.
    for url in maps {
      let map = try SenselMapFile(contentsOf: url)
      guard map.overlay == "Innovator's" else { continue }
      let label = url.deletingPathExtension().lastPathComponent
      let design = MapConversion.design(from: map, fileLabel: label)
      XCTAssertFalse(design.regions.isEmpty)
      let (back, _) = try MapConversion.map(from: design)
      let a = try MapCompiler.compile(map, label: label).body
      let b = try MapCompiler.compile(back, label: label).body
      // Rows are renumbered and zero-width rows (leftovers of deleted regions, which the
      // firmware can't hit) are dropped, so compare the set of live region records.
      // Record: 7 values, 3 LED, x, y, w, h as (int, frac) pairs, shape, reserved.
      func records(_ d: Data) -> Set<Data> {
        Set(stride(from: 4, to: 4 + 96 * 20, by: 20).map { d.subdata(in: $0..<$0 + 20) }
          .filter { $0[$0.startIndex + 14] != 0 || $0[$0.startIndex + 15] != 0 })
      }
      XCTAssertEqual(records(a), records(b), "Innovator's round trip: \(label)")
    }
  }

  func testInnovatorExport() throws {
    var d = MorphDesign()
    d.name = "Test Layout"
    var r1 = Region(shape: .rect, frame: MMRect(x: 10, y: 20, width: 30.5, height: 15))
    r1.values = RegionKind.midiNote.defaultValues
    var r2 = Region(shape: .oval, frame: MMRect(x: 100, y: 50, width: 20, height: 20))
    r2.values = RegionKind.mpePad.defaultValues
    r2.color = RGB(200, 10, 30)
    let r3 = Region(shape: .hex, frame: MMRect(x: 220, y: 120, width: 20, height: 20))   // off the edge
    let r4 = Region(shape: .polygon, frame: MMRect(x: 0, y: 0, width: 0, height: 0),
                    points: [MMPoint(50, 50), MMPoint(70, 50), MMPoint(60, 70)])
    d.regions = [r1, r2, r3, r4]

    let (map, warnings) = try MapConversion.map(from: d)
    XCTAssertEqual(map.values.count, 96)
    XCTAssertTrue(warnings.contains { $0.message.contains("clipped") })
    XCTAssertTrue(warnings.contains { $0.message.contains("polygon") })
    XCTAssertEqual(map.settings[1], [1, 200, 10, 30, 0])
    XCTAssertEqual(map.settings[2][0], 2)
    XCTAssertEqual(map.positions[2], [220, 120, 10, 10])

    let compiled = try MapCompiler.compile(map, label: "Test Layout")
    XCTAssertEqual(compiled.overlay.name, "Innovator's")
    let b = [UInt8](compiled.body)
    XCTAssertEqual(Array(b[0..<4]), [19, 0, 0, 0])
    // Region 0: 7 values, 3 LED, then x/y/w/h as (int, frac) pairs, then shape + reserved.
    XCTAssertEqual(Array(b[4..<11]), RegionKind.midiNote.defaultValues)
    XCTAssertEqual(Array(b[14..<22]), [10, 0, 20, 0, 30, 128, 15, 0])
    XCTAssertEqual(Array(b[22..<24]), [0, 0])
    XCTAssertEqual(b[24 + 18], 1)   // region 1 is an oval
  }

  func testTooManyRegions() {
    var d = MorphDesign()
    d.regions = (0..<97).map { Region(shape: .rect, frame: MMRect(x: Double($0 % 20) * 10, y: 0, width: 5, height: 5)) }
    XCTAssertThrowsError(try MapConversion.map(from: d))
  }

  func testSVGImport() throws {
    let r = try SVGImporter.load(Data(contentsOf: fixtures.appendingPathComponent("shapes.svg")))
    XCTAssertEqual(r.elements.map(\.name), ["rect #box", "circle #dot", "path #tri", "path #arc", "polygon 1"])
    XCTAssertTrue(r.hasPhysicalSize)
    XCTAssertEqual(r.sizeMM.width, 100, accuracy: 1e-9)
    let box = r.elements[0].bounds
    XCTAssertEqual(box.x, 5, accuracy: 1e-9); XCTAssertEqual(box.width, 20, accuracy: 1e-9)
    XCTAssertEqual(r.elements[0].fill, RGB(255, 0, 0))
    let dot = r.elements[1]
    XCTAssertNil(dot.fill); XCTAssertEqual(dot.stroke, RGB(0, 0, 255))
    XCTAssertEqual(dot.bounds.center.x, 60, accuracy: 0.01); XCTAssertEqual(dot.bounds.width, 10, accuracy: 0.05)
    XCTAssertEqual(r.elements[2].closed, [true])
    let arc = r.elements[3].bounds   // lower half circle of radius 10 mm from (75,25) to (95,25)
    XCTAssertEqual(arc.x, 75, accuracy: 0.01); XCTAssertEqual(arc.maxX, 95, accuracy: 0.01)
    XCTAssertEqual(arc.maxY, 35, accuracy: 0.05)

    // 100 x 50 mm fits on the surface, so it keeps its physical size.
    let placed = SVGImporter.place(r)
    XCTAssertEqual(placed[0].bounds.x, 5, accuracy: 1e-9)
  }

  func testPathParserEdgeCases() {
    let (subs, closed) = PathParser.parse("M10-20L.5.5h10v-1e1zm5,5 1,1")
    XCTAssertEqual(subs.count, 2)
    XCTAssertEqual(closed, [true, false])
    XCTAssertEqual(subs[0][1].0, 0.5); XCTAssertEqual(subs[0][1].1, 0.5)
    XCTAssertEqual(subs[0][3].1, -9.5)
    XCTAssertEqual(subs[1].last!.0, 16)   // relative moveto continues as relative lineto from (10,-20)+(5,5)
  }

  func testRegionGeometry() {
    let hex = Region(shape: .hex, frame: MMRect(x: 0, y: 0, width: 40, height: 20))
    XCTAssertTrue(hex.contains(MMPoint(20, 10)))
    XCTAssertFalse(hex.contains(MMPoint(1, 1)))   // cut corner
    let oval = Region(shape: .oval, frame: MMRect(x: 0, y: 0, width: 20, height: 20))
    XCTAssertFalse(oval.contains(MMPoint(1, 1)))
    var poly = Region(shape: .polygon, frame: .init(x: 0, y: 0, width: 0, height: 0),
                      points: [MMPoint(0, 0), MMPoint(10, 0), MMPoint(10, 10)])
    poly.setFrame(MMRect(x: 100, y: 100, width: 20, height: 40))
    XCTAssertEqual(poly.points[2], MMPoint(120, 140))
  }

  func testHostLayout() {
    var d = MorphDesign()
    d.regions = [Region(shape: .rect, frame: MMRect(x: 0, y: 0, width: 10, height: 10))]
    let t = HostLayout.text(for: d)
    XCTAssertTrue(t.hasPrefix("senseless-layout 1\n"))
    XCTAssertTrue(t.contains("region 3 0 60 128 74 130 4 12 4 0.00 0.00 10.00 0.00 10.00 10.00 0.00 10.00"))
  }

  func testRegionFunctionDecoding() {
    var f = RegionFunction(values: RegionKind.mpePad.defaultValues)
    XCTAssertEqual(f.kind, .mpePad)
    XCTAssertEqual(f.x, .pitchBend); XCTAssertEqual(f.y, .cc(74)); XCTAssertEqual(f.z, .channelPressure)
    f.note = 48; XCTAssertEqual(f.values[2], 48)
    f.absoluteX = true; XCTAssertEqual(f.values[6] & 2, 2)
    var n = RegionFunction(values: RegionKind.midiNote.defaultValues)
    n.toggles = true; XCTAssertEqual(n.values, [1, 6, 0, 60, 0, 0, 0]); XCTAssertEqual(n.kind, .midiNote)
    n.toggles = false; XCTAssertEqual(n.values[1], 5)
    XCTAssertTrue(n.bendsPitch)
    n.bendsPitch = false; XCTAssertEqual(n.values[5], 0x80); XCTAssertFalse(n.toggles)
    var pad = RegionFunction(values: [1, 2, 0, 60, 0, 0, 0])
    pad.toggles = false; XCTAssertEqual(pad.values[1], 2)
    var xyz = RegionFunction(values: RegionKind.midiXYZ.defaultValues)
    XCTAssertEqual(xyz.channel, 0)
    xyz.channel = 12; XCTAssertEqual(xyz.values, [3, 1, 60, 20, 21, 22, 0xC4]); XCTAssertEqual(xyz.channel, 12)
    f.bendSpan = 3; XCTAssertEqual(f.values[6] & 0xF0, 0xB0); XCTAssertEqual(f.bendSpan, 3)
    XCTAssertEqual(RegionFunction.noteName(60), "C3")
  }

  func testDesignDocumentCoding() throws {
    var d = MorphDesign()
    d.regions = [Region(shape: .oval, frame: MMRect(x: 1, y: 2, width: 3, height: 4))]
    d.baseMap = try SenselMapFile(contentsOf: fixtures.appendingPathComponent("fixture-no-overlay.senselmap"))
    let data = try JSONEncoder().encode(d)
    XCTAssertEqual(try JSONDecoder().decode(MorphDesign.self, from: data), d)
  }

  func testSmartSnapAlignment() {
    let a = MMRect(x: 10, y: 10, width: 20, height: 20)
    let s = SmartSnapper(regions: [a], tolerance: 1.5)
    // Left edge 1 mm right of a's left edge snaps back to it; top edge snaps to a's bottom.
    let r = s.snap(MMRect(x: 11, y: 30.8, width: 10, height: 10), x: .all, y: .all)
    XCTAssertEqual(r.dx!, -1, accuracy: 1e-9)
    XCTAssertEqual(r.dy!, -0.8, accuracy: 1e-9)
    XCTAssertTrue(r.guides.contains(.alignX(x: 10, y0: 10, y1: 40)))
    // Centre alignment.
    let c = s.snap(MMRect(x: 14.5, y: 60, width: 10, height: 10), x: .all, y: [])
    XCTAssertEqual(c.dx!, 0.5, accuracy: 1e-9)   // centre 19.5 -> 20
    XCTAssertNil(c.dy)
    // Nothing within tolerance.
    XCTAssertNil(s.snap(MMRect(x: 50, y: 50, width: 7, height: 7), x: .all, y: .all).dx)
  }

  func testSmartSnapSpacing() {
    // Two regions 6 mm apart: a third placed ~6 mm right of the second snaps to exactly 6.
    let a = MMRect(x: 10, y: 10, width: 20, height: 20)
    let b = MMRect(x: 36, y: 10, width: 20, height: 20)
    let s = SmartSnapper(regions: [a, b], tolerance: 1)
    XCTAssertEqual(s.gapsX, [6])
    let r = s.snap(MMRect(x: 62.7, y: 12, width: 15, height: 15), x: .all, y: [])
    XCTAssertEqual(r.dx!, -0.7, accuracy: 1e-9)
    XCTAssertTrue(r.guides.contains(.gapX(x0: 56, x1: 62, y: 19.5)))
    XCTAssertTrue(r.guides.contains(.gapX(x0: 30, x1: 36, y: 20)))   // the existing A-B gap it matched
    // Vertical gaps are found too.
    let v = SmartSnapper(regions: [a, MMRect(x: 10, y: 34, width: 20, height: 5)], tolerance: 1)
    XCTAssertEqual(v.gapsY, [4])
  }

  func testSmartSnapPoint() {
    let s = SmartSnapper(regions: [MMRect(x: 10, y: 10, width: 20, height: 20)], tolerance: 1)
    let p = s.snap(MMPoint(29.6, 70))
    XCTAssertEqual(p.x!, 30, accuracy: 1e-9)
    XCTAssertNil(p.y)
  }

  func testClipboardInstantiation() throws {
    let r = Region(shape: .polygon, frame: .init(x: 0, y: 0, width: 0, height: 0),
                   points: [MMPoint(0, 0), MMPoint(10, 0), MMPoint(5, 5)])
    let v = VectorElement(name: "x", subpaths: [[MMPoint(1, 1), MMPoint(2, 2)]], closed: [false], stroke: nil, fill: nil)
    let clip = ClipboardContents(regions: [r], vectors: [v])
    let back = ClipboardContents.decode(try clip.encoded())!
    XCTAssertEqual(back, clip)
    let pasted = back.instantiated(dx: 5, dy: 5)
    XCTAssertNotEqual(pasted.regions[0].id, r.id)
    XCTAssertEqual(pasted.regions[0].points[1], MMPoint(15, 5))
    XCTAssertEqual(pasted.regions[0].frame.x, 5)
    XCTAssertEqual(pasted.vectors[0].subpaths[0][0], MMPoint(6, 6))
  }
}
