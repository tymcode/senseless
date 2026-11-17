import AppKit
import DesignerCore
import SwiftUI
import UniformTypeIdentifiers

enum Tool: String, CaseIterable, Identifiable {
  case select, rect, oval, hex, polygon
  var id: String { rawValue }
  var title: String {
    switch self {
    case .select: return "Select"
    case .rect: return "Rectangle"
    case .oval: return "Oval"
    case .hex: return "Hexagon"
    case .polygon: return "Polygon"
    }
  }
  var symbol: String {
    switch self {
    case .select: return "cursorarrow"
    case .rect: return "rectangle"
    case .oval: return "oval"
    case .hex: return "hexagon"
    case .polygon: return "pentagon"
    }
  }
  var shape: RegionShape? {
    switch self {
    case .rect: return .rect
    case .oval: return .oval
    case .hex: return .hex
    case .polygon: return .polygon
    case .select: return nil
    }
  }
}

struct AlertItem: Identifiable {
  let id = UUID()
  let title: String
  let message: String
}

struct PendingFlash: Identifiable {
  let id = UUID()
  let compiled: CompiledMap
  let warnings: [ExportWarning]
  let device: MorphDeviceInfo
  let stored: [StoredMap]
}

/// Per-window editor state. Document edits go through `update`, so each user action is one
/// undo step (live drags are previewed in `preview` and committed at the end).
final class EditorModel: ObservableObject {
  @Published var tool: Tool = .select
  @Published var selection: Set<UUID> = []          // regions
  @Published var vectorSelection: Set<UUID> = []    // imported SVG elements
  @Published var snap = true
  @Published var gridMM: Double = 1
  @Published var zoom: Double = 1
  @Published var showBackground = true
  @Published var showVectors = true
  @Published var polygonDraft: [MMPoint] = []
  @Published var preview: [Region]?                 // regions while dragging
  @Published var alert: AlertItem?
  @Published var pendingFlash: PendingFlash?
  @Published var busy: String?
  @Published var smartGuides = true
  @Published var guides: [SnapGuide] = []           // shown while dragging
  @Published var focusCanvasRequest = 0             // bumped to move keyboard focus to the canvas
  private var lastPaste: (data: Data, count: Int)?
  private var cutData: Data?

  var document: Binding<DesignDocument>
  var fileURL: URL?

  init(document: Binding<DesignDocument>, fileURL: URL?) {
    self.document = document
    self.fileURL = fileURL
  }

  var design: MorphDesign { document.wrappedValue.design }
  var regions: [Region] { preview ?? design.regions }

  func update(_ change: (inout MorphDesign) -> Void) {
    var d = document.wrappedValue.design
    change(&d)
    if d != document.wrappedValue.design { document.wrappedValue.design = d }
  }

  // MARK: geometry helpers

  func snapped(_ v: Double) -> Double { snap ? (v / gridMM).rounded() * gridMM : (v * 10).rounded() / 10 }
  func snapped(_ p: MMPoint) -> MMPoint { MMPoint(snapped(p.x), snapped(p.y)) }

  /// Holding ⌘ while dragging turns all snapping off.
  var snappingSuspended: Bool { NSEvent.modifierFlags.contains(.command) }

  /// Smart-guide snapper against everything except `moving`. Tolerance is 6 screen points.
  func snapper(excluding moving: Set<UUID>, scale: CGFloat) -> SmartSnapper {
    let others = design.isFreeLayout ? design.regions.filter { !moving.contains($0.id) }.map(\.frame) : []
    let shapes = showVectors ? design.vectors.filter { !$0.hidden }.map(\.bounds) : []
    return SmartSnapper(regions: others, shapes: shapes, tolerance: Double(6 / max(scale, 0.1)))
  }

  /// Snap a point (new box corner, polygon vertex): smart guides first, then the grid.
  func snapPoint(_ p: MMPoint, scale: CGFloat) -> MMPoint {
    guard !snappingSuspended else { guides = []; return MMPoint((p.x * 10).rounded() / 10, (p.y * 10).rounded() / 10) }
    guard smartGuides else { guides = []; return snapped(p) }
    let s = snapper(excluding: [], scale: scale).snap(p)
    guides = s.guides
    return MMPoint(s.x ?? snapped(p.x), s.y ?? snapped(p.y))
  }

  // MARK: clipboard

  var clipboardSelection: ClipboardContents {
    ClipboardContents(regions: design.isFreeLayout ? design.regions.filter { selection.contains($0.id) } : [],
                      vectors: design.vectors.filter { vectorSelection.contains($0.id) })
  }

  func copyProviders() -> [NSItemProvider] {
    let clip = clipboardSelection
    guard !clip.isEmpty, let data = try? clip.encoded() else { return [] }
    let p = NSItemProvider()
    p.registerDataRepresentation(forTypeIdentifier: ClipboardContents.typeIdentifier, visibility: .ownProcess) { done in
      done(data, nil)
      return nil
    }
    cutData = nil
    lastPaste = nil
    return [p]
  }

  func cutProviders() -> [NSItemProvider] {
    let providers = copyProviders()
    if !providers.isEmpty {
      cutData = try? clipboardSelection.encoded()
      deleteSelection()
    }
    return providers
  }

  func paste(_ providers: [NSItemProvider]) {
    for p in providers where p.hasItemConformingToTypeIdentifier(ClipboardContents.typeIdentifier) {
      p.loadDataRepresentation(forTypeIdentifier: ClipboardContents.typeIdentifier) { data, _ in
        guard let data else { return }
        DispatchQueue.main.async { self.paste(data: data) }
      }
      return
    }
  }

  /// Paste: in place after Cut; otherwise 5 mm further each time the same contents are pasted.
  func paste(data: Data) {
    guard let clip = ClipboardContents.decode(data) else { return }
    let n: Int
    if let last = lastPaste, last.data == data { n = last.count + 1 }
    else { n = data == cutData ? 0 : 1 }
    lastPaste = (data, n)
    var items = clip.instantiated(dx: 5 * Double(n), dy: 5 * Double(n))
    if !design.isFreeLayout {
      if !items.regions.isEmpty && items.vectors.isEmpty {
        alert = AlertItem(title: "Can't paste regions here",
                          message: "\(design.overlay) has fixed regions. Paste into an Innovator's (drawn) design instead.")
        return
      }
      items.regions = []
    }
    update { d in
      for (i, _) in items.regions.enumerated() where items.regions[i].name.isEmpty == false {
        if d.regions.contains(where: { $0.name == items.regions[i].name }) { items.regions[i].name += " copy" }
      }
      d.regions += items.regions
      d.vectors += items.vectors
    }
    selection = Set(items.regions.map(\.id))
    vectorSelection = items.regions.isEmpty ? Set(items.vectors.map(\.id)) : []
    focusCanvasRequest += 1
  }

  // MARK: region actions

  func addRegion(shape: RegionShape, frame: MMRect, points: [MMPoint] = []) {
    guard design.isFreeLayout else { return }
    var r = Region(shape: shape, frame: frame, points: points)
    r.name = "Region \(design.regions.count + 1)"
    r.threshold = RegionKind.mpePad.defaultThreshold
    update { $0.regions.append(r) }
    selection = [r.id]
    vectorSelection = []
  }

  func deleteSelection() {
    if !selection.isEmpty, design.isFreeLayout {
      let ids = selection
      update { $0.regions.removeAll { ids.contains($0.id) } }
      selection = []
    }
    if !vectorSelection.isEmpty {
      let ids = vectorSelection
      update { $0.vectors.removeAll { ids.contains($0.id) } }
      vectorSelection = []
    }
  }

  /// ⌘D: copy and paste in one step, without touching the pasteboard.
  func duplicateSelection() {
    let clip = clipboardSelection
    guard !clip.isEmpty, let data = try? clip.encoded() else { return }
    lastPaste = nil
    cutData = nil
    paste(data: data)
  }

  func nudge(dx: Double, dy: Double) {
    guard design.isFreeLayout, !selection.isEmpty else { return }
    let ids = selection
    update { d in for i in d.regions.indices where ids.contains(d.regions[i].id) { d.regions[i].offset(dx: dx, dy: dy) } }
  }

  func selectAllRegions() { selection = Set(design.regions.map(\.id)); vectorSelection = [] }

  func bringToFront() {
    let ids = selection
    update { d in
      let moving = d.regions.filter { ids.contains($0.id) }
      d.regions.removeAll { ids.contains($0.id) }
      d.regions += moving
    }
  }

  func sendToBack() {
    let ids = selection
    update { d in
      let moving = d.regions.filter { ids.contains($0.id) }
      d.regions.removeAll { ids.contains($0.id) }
      d.regions.insert(contentsOf: moving, at: 0)
    }
  }

  /// Turn selected SVG elements into regions: closed outlines become polygons (choose a box
  /// shape in the inspector for firmware use); open paths become their bounding rectangle.
  func makeRegionsFromVectors(asBoxes: Bool) {
    guard design.isFreeLayout else { return }
    var new: [Region] = []
    for v in design.vectors where vectorSelection.contains(v.id) {
      let outline = v.subpaths.enumerated()
        .filter { v.closed.indices.contains($0.offset) ? v.closed[$0.offset] : false }
        .map(\.element).max { MMRect.bounding($0).width * MMRect.bounding($0).height <
                                  MMRect.bounding($1).width * MMRect.bounding($1).height }
      var r: Region
      if !asBoxes, let o = outline, o.count >= 3 {
        r = Region(shape: .polygon, frame: MMRect.bounding(o), points: o)
      } else {
        r = Region(shape: .rect, frame: v.bounds)
      }
      r.name = v.name
      if let f = v.fill ?? v.stroke { r.color = f }
      r.threshold = RegionKind.mpePad.defaultThreshold
      new.append(r)
    }
    guard !new.isEmpty else { return }
    update { $0.regions += new }
    selection = Set(new.map(\.id))
    vectorSelection = []
    tool = .select
  }

  // MARK: import

  func importBackground() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .image]
    panel.message = "Choose an image to trace over. It's scaled to fit the 230 × 130 mm surface."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard let img = NSImage(contentsOf: url), let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
      alert = AlertItem(title: "Couldn't import the image", message: url.lastPathComponent)
      return
    }
    let w = Double(rep.pixelsWide), h = Double(rep.pixelsHigh)
    let s = min(Surface.width / w, Surface.height / h)
    let frame = MMRect(x: (Surface.width - w * s) / 2, y: (Surface.height - h * s) / 2, width: w * s, height: h * s)
    update { $0.background = BackgroundImage(pngData: png, frame: frame) }
    showBackground = true
  }

  func importSVG() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "svg") ?? .xml]
    panel.message = "Choose an SVG design. Its shapes appear in the sidebar, where you can delete extras or turn them into regions."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let r = try SVGImporter.load(Data(contentsOf: url))
      let placed = SVGImporter.place(r)
      update { $0.vectors += placed }
      showVectors = true
      vectorSelection = []
      if !r.hasPhysicalSize || r.sizeMM.width > Surface.width || r.sizeMM.height > Surface.height {
        alert = AlertItem(title: "SVG scaled to fit",
                          message: "\(url.lastPathComponent) has no physical size or is larger than the Morph, so it was scaled to fit the 230 × 130 mm surface. For exact sizes, set the SVG's width and height in mm.")
      }
    } catch {
      alert = AlertItem(title: "Couldn't import the SVG", message: error.localizedDescription)
    }
  }

  // MARK: export

  var mapLabel: String {
    let n = design.name.trimmingCharacters(in: .whitespaces)
    if !n.isEmpty, n != "Untitled" { return n }
    return fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
  }

  private func compiled() -> (SenselMapFile, CompiledMap, [ExportWarning])? {
    do {
      let (map, warnings) = try MapConversion.map(from: design)
      let c = try MapCompiler.compile(map, label: mapLabel)
      return (map, c, warnings)
    } catch {
      alert = AlertItem(title: "This design can't be exported", message: error.localizedDescription)
      return nil
    }
  }

  private func warningText(_ w: [ExportWarning]) -> String {
    guard !w.isEmpty else { return "" }
    let shown = w.prefix(8).map { "• \($0)" }.joined(separator: "\n")
    return "\n\n" + shown + (w.count > 8 ? "\n• …and \(w.count - 8) more" : "")
  }

  func exportMap() {
    guard let (map, _, warnings) = compiled() else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.senselMap]
    panel.nameFieldStringValue = MapCompiler.sanitizedFileName(mapLabel) + ".senselmap"
    panel.message = "SenselApp shows the map under its file name."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try map.text().write(to: url, atomically: true, encoding: .utf8)
      if !warnings.isEmpty {
        alert = AlertItem(title: "Exported with changes", message: "Saved \(url.lastPathComponent)." + warningText(warnings))
      }
    } catch {
      alert = AlertItem(title: "Couldn't save the map", message: error.localizedDescription)
    }
  }

  var canExportHostLayout: Bool { design.isFreeLayout && !design.regions.isEmpty }

  func exportHostLayout() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.senselessLayout]
    panel.nameFieldStringValue = MapCompiler.sanitizedFileName(mapLabel) + ".senselesslayout"
    panel.message = "Play it with: senseless-mpe --layout <file>. Any shape works; there's no region limit."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do { try HostLayout.text(for: design).write(to: url, atomically: true, encoding: .utf8) } catch {
      alert = AlertItem(title: "Couldn't save the layout", message: error.localizedDescription)
    }
  }

  func installInSenselApp() {
    guard let (map, _, warnings) = compiled() else { return }
    guard SenselAppLibrary.exists else {
      alert = AlertItem(title: "SenselApp's library wasn't found",
                        message: "Open SenselApp once so it creates \(SenselAppLibrary.directory.path), then try again.")
      return
    }
    let target = SenselAppLibrary.url(overlay: map.overlay, name: mapLabel)
    if FileManager.default.fileExists(atPath: target.path) {
      let a = NSAlert()
      a.messageText = "Replace “\(target.lastPathComponent)” in SenselApp?"
      a.informativeText = "SenselApp already has a \(map.overlay) map with this name."
      a.addButton(withTitle: "Replace")
      a.addButton(withTitle: "Cancel")
      guard a.runModal() == .alertFirstButtonReturn else { return }
    }
    do {
      let url = try SenselAppLibrary.install(map, name: mapLabel, overwrite: true)
      alert = AlertItem(title: "Installed in SenselApp",
                        message: "“\(url.deletingPathExtension().lastPathComponent)” is in SenselApp's \(map.overlay) maps. Restart SenselApp if it's open to see it." + warningText(warnings))
    } catch {
      alert = AlertItem(title: "Couldn't install the map", message: error.localizedDescription)
    }
  }

  // MARK: device

  static var backupDirectory: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/Morph Designer/Backups", isDirectory: true)
  }

  static func revealBackups() {
    try? FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
    NSWorkspace.shared.activateFileViewerSelecting([backupDirectory])
  }

  func sendToMorph() {
    guard let (_, compiled, warnings) = compiled() else { return }
    busy = "Looking for a Morph…"
    DispatchQueue.global(qos: .userInitiated).async {
      let devices = MorphDevice.list()
      var stored: [StoredMap] = []
      var err: Error?
      if let d = devices.first {
        do { stored = MorphDevice.storedMaps(in: try MorphDevice.readFlash(d)) } catch { err = error }
      }
      DispatchQueue.main.async {
        self.busy = nil
        guard let d = devices.first else {
          self.alert = AlertItem(title: "No Morph found", message: MorphError.noDevice.localizedDescription)
          return
        }
        if let err {
          self.alert = AlertItem(title: "Couldn't read the Morph", message: err.localizedDescription)
          return
        }
        self.pendingFlash = PendingFlash(compiled: compiled, warnings: warnings, device: d, stored: stored)
      }
    }
  }

  func confirmFlash(_ p: PendingFlash) {
    pendingFlash = nil
    busy = "Writing to the Morph…"
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { try MorphDevice.flash(p.compiled, to: p.device, backupDirectory: Self.backupDirectory) }
      DispatchQueue.main.async {
        self.busy = nil
        switch result {
        case let .success(backup):
          let note = p.compiled.overlay.isInnovator
            ? "\n\nThe map is used when an Innovator's overlay is attached."
            : ""
          self.alert = AlertItem(title: "Sent to the Morph",
                                 message: "“\(p.compiled.label)” is now the \(p.compiled.overlay.name) map; the Morph is restarting.\(note)\n\nPrevious maps were backed up to \(backup.lastPathComponent) (Morph → Reveal Backups in Finder).")
        case let .failure(e):
          self.alert = AlertItem(title: "Couldn't write to the Morph", message: e.localizedDescription)
        }
      }
    }
  }

  func flashDescription(_ p: PendingFlash) -> String {
    let current = p.stored.first { $0.overlay == p.compiled.overlay.name }
    let replacing = current.map { "This replaces the current \(p.compiled.overlay.name) map" + ($0.label.map { " “\($0)”" } ?? "") + "." }
      ?? "The \(p.compiled.overlay.name) slot is empty."
    return "\(replacing) Other overlays' maps are kept, and all current maps are backed up first. The Morph restarts afterwards. Quit SenselApp and senseless-mpe before continuing.\n\nMorph \(p.device.serial)" + warningText(p.warnings)
  }

  func showMapsOnMorph() {
    busy = "Reading the Morph…"
    DispatchQueue.global(qos: .userInitiated).async {
      let r = Result { () -> (String, [StoredMap]) in
        let fw = try MorphDevice.firmwareVersion()
        return (fw, MorphDevice.storedMaps(in: try MorphDevice.readFlash()))
      }
      DispatchQueue.main.async {
        self.busy = nil
        switch r {
        case let .success((fw, maps)):
          let list = maps.isEmpty ? "No custom maps (factory defaults)."
            : maps.map { "• \($0.overlay)" + ($0.label.map { ": \($0)" } ?? "") }.joined(separator: "\n")
          self.alert = AlertItem(title: "Maps on the Morph", message: "Firmware \(fw)\n\n\(list)")
        case let .failure(e):
          self.alert = AlertItem(title: "Couldn't read the Morph", message: e.localizedDescription)
        }
      }
    }
  }
}
