import AppKit
import DesignerCore
import SwiftUI

/// Maps between millimetres on the Morph and points in the canvas.
struct CanvasLayout {
  static let margin: CGFloat = 24
  let scale: CGFloat   // points per mm
  var size: CGSize {
    CGSize(width: CGFloat(Surface.width) * scale + 2 * Self.margin,
           height: CGFloat(Surface.height) * scale + 2 * Self.margin)
  }
  func view(_ p: MMPoint) -> CGPoint {
    CGPoint(x: Self.margin + CGFloat(p.x) * scale, y: Self.margin + CGFloat(p.y) * scale)
  }
  func view(_ r: MMRect) -> CGRect {
    CGRect(origin: view(MMPoint(r.x, r.y)), size: CGSize(width: CGFloat(r.width) * scale, height: CGFloat(r.height) * scale))
  }
  func mm(_ p: CGPoint) -> MMPoint {
    MMPoint(Double((p.x - Self.margin) / scale), Double((p.y - Self.margin) / scale))
  }
  static func fitting(_ avail: CGSize, zoom: Double) -> CanvasLayout {
    let s = min((avail.width - 2 * margin) / CGFloat(Surface.width), (avail.height - 2 * margin) / CGFloat(Surface.height))
    return CanvasLayout(scale: max(1, s) * CGFloat(zoom))
  }
}

struct CanvasView: View {
  let design: MorphDesign
  @ObservedObject var model: EditorModel

  @State private var drag: DragMode = .none
  @State private var draftRect: MMRect?
  @State private var marquee: MMRect?
  @State private var hover: MMPoint?
  @State private var lastClick: (Date, CGPoint)?
  @State private var backgroundPreview: MMRect?

  enum DragMode {
    case none
    case move(start: MMPoint, originals: [UUID: Region])
    case resize(handle: Int, original: Region)
    case create(start: MMPoint)
    case marquee(start: MMPoint, additive: Bool)
    case moveBackground(start: MMPoint, original: MMRect)
  }

  /// Fixed-size rendering without scrolling or gestures (for offscreen snapshots).
  var snapshotScale: CGFloat?

  var body: some View {
    if let s = snapshotScale {
      let layout = CanvasLayout(scale: s)
      Canvas { ctx, _ in draw(in: &ctx, layout: layout) }
        .frame(width: layout.size.width, height: layout.size.height)
        .background(Color(nsColor: .underPageBackgroundColor))
    } else {
      interactive
    }
  }

  private var interactive: some View {
    GeometryReader { geo in
      let layout = CanvasLayout.fitting(geo.size, zoom: model.zoom)
      ScrollView([.horizontal, .vertical]) {
        ZStack(alignment: .topLeading) {
          Canvas { ctx, _ in draw(in: &ctx, layout: layout) }
            .frame(width: layout.size.width, height: layout.size.height)
          if !design.isFreeLayout { fixedOverlayNote.padding(CanvasLayout.margin + 8) }
        }
        .frame(width: max(layout.size.width, geo.size.width), height: max(layout.size.height, geo.size.height),
               alignment: .center)
        .contentShape(Rectangle())
        .gesture(dragGesture(layout, offset: centeringOffset(layout, geo.size)))
        .onContinuousHover(coordinateSpace: .local) { phase in
          switch phase {
          case let .active(p):
            let o = centeringOffset(layout, geo.size)
            hover = layout.mm(CGPoint(x: p.x - o.x, y: p.y - o.y))
          case .ended: hover = nil
          }
        }
      }
    }
    .background(Color(nsColor: .underPageBackgroundColor))
  }

  private var fixedOverlayNote: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("\(design.overlay) overlay").font(.headline)
      Text("This overlay's region positions are fixed in the Morph's firmware, so there's nothing to draw. Select regions in the sidebar to change what they send, then export or send the map.")
        .font(.callout).foregroundStyle(.secondary)
    }
    .padding(12)
    .frame(maxWidth: 380, alignment: .leading)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
  }

  /// The canvas is centred in the scroll view when smaller than the window.
  private func centeringOffset(_ layout: CanvasLayout, _ avail: CGSize) -> CGPoint {
    CGPoint(x: max(0, (avail.width - layout.size.width) / 2), y: max(0, (avail.height - layout.size.height) / 2))
  }

  // MARK: drawing

  private func path(_ pts: [MMPoint], closed: Bool, _ layout: CanvasLayout) -> Path {
    var p = Path()
    guard let f = pts.first else { return p }
    p.move(to: layout.view(f))
    for q in pts.dropFirst() { p.addLine(to: layout.view(q)) }
    if closed { p.closeSubpath() }
    return p
  }

  private func color(_ c: RGB, _ a: Double = 1) -> Color {
    Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255).opacity(a)
  }

  private func draw(in ctx: inout GraphicsContext, layout: CanvasLayout) {
    let surface = layout.view(Surface.rect)
    ctx.fill(Path(roundedRect: surface.insetBy(dx: -6, dy: -6), cornerRadius: 10), with: .color(Color(nsColor: .windowBackgroundColor)))
    ctx.fill(Path(surface), with: .color(Color(nsColor: .textBackgroundColor)))

    // Grid: 10 mm lines, plus 5 mm when zoomed in.
    let step: Double = layout.scale > 6 ? 5 : 10
    var grid = Path()
    for x in stride(from: step, to: Surface.width, by: step) {
      grid.move(to: layout.view(MMPoint(x, 0))); grid.addLine(to: layout.view(MMPoint(x, Surface.height)))
    }
    for y in stride(from: step, to: Surface.height, by: step) {
      grid.move(to: layout.view(MMPoint(0, y))); grid.addLine(to: layout.view(MMPoint(Surface.width, y)))
    }
    ctx.stroke(grid, with: .color(.secondary.opacity(0.18)), lineWidth: 0.5)

    if model.showBackground, let bg = design.background, let img = NSImage(data: bg.pngData) {
      var c = ctx
      c.opacity = bg.opacity
      c.clip(to: Path(surface))
      c.draw(Image(nsImage: img), in: layout.view(backgroundPreview ?? bg.frame))
    }

    if model.showVectors {
      for v in design.vectors where !v.hidden {
        let selected = model.vectorSelection.contains(v.id)
        var p = Path()
        for (i, sp) in v.subpaths.enumerated() {
          p.addPath(path(sp, closed: i < v.closed.count && v.closed[i], layout))
        }
        if let f = v.fill { ctx.fill(p, with: .color(color(f, 0.12))) }
        ctx.stroke(p, with: .color(selected ? .accentColor : color(v.stroke ?? v.fill ?? RGB(90, 90, 90), 0.9)),
                   lineWidth: selected ? 2 : 1)
      }
    }

    if design.isFreeLayout {
      let single = model.selection.count == 1
      for r in model.regions {
        let selected = model.selection.contains(r.id)
        let p = path(r.outline(), closed: true, layout)
        ctx.fill(p, with: .color(color(r.color, selected ? 0.7 : 0.5)))
        ctx.stroke(p, with: .color(selected ? .accentColor : color(r.color).opacity(0.95)), lineWidth: selected ? 2 : 1)
        let box = layout.view(r.frame)
        if box.width > 34, box.height > 16 {
          // Labels sit in the middle of the region and are clipped to its outline.
          var c = ctx
          c.clip(to: p)
          let title = c.resolve(Text(r.name.isEmpty ? r.function.kind.title : r.name).font(.system(size: 10, weight: .semibold)))
          let showSummary = box.height > 34
          let mid = CGPoint(x: box.midX, y: box.midY - (showSummary ? 6 : 0))
          c.draw(title, at: mid, anchor: .center)
          if showSummary {
            c.draw(Text(r.function.shortSummary).font(.system(size: 9)).foregroundColor(.secondary),
                   at: CGPoint(x: box.midX, y: mid.y + 13), anchor: .center)
          }
        }
        if selected && single {
          for h in handles(of: r.frame, layout) {
            let hr = CGRect(x: h.x - 3.5, y: h.y - 3.5, width: 7, height: 7)
            ctx.fill(Path(hr), with: .color(.white))
            ctx.stroke(Path(hr), with: .color(.accentColor), lineWidth: 1)
          }
        }
      }
    }

    if let d = draftRect, let shape = model.tool.shape {
      let r = Region(shape: shape, frame: d)
      ctx.stroke(path(r.outline(), closed: true, layout), with: .color(.accentColor),
                 style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
      let label = Text(String(format: "%.1f × %.1f mm", d.width, d.height)).font(.system(size: 10)).foregroundColor(.accentColor)
      ctx.draw(label, at: layout.view(MMPoint(d.maxX, d.maxY)).applying(.init(translationX: 6, y: 10)), anchor: .topLeading)
    }

    if !model.polygonDraft.isEmpty {
      var pts = model.polygonDraft
      if let h = hover { pts.append(model.snapped(h)) }
      ctx.stroke(path(pts, closed: false, layout), with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
      for (i, p) in model.polygonDraft.enumerated() {
        let c = layout.view(p)
        let s: CGFloat = i == 0 ? 9 : 6
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)), with: .color(.accentColor))
      }
    }

    drawGuides(&ctx, layout)

    if let m = marquee {
      let r = layout.view(m)
      ctx.fill(Path(r), with: .color(.accentColor.opacity(0.08)))
      ctx.stroke(Path(r), with: .color(.accentColor), lineWidth: 1)
    }

    if let h = hover, Surface.rect.contains(h) {
      let s = Text(String(format: "%.1f, %.1f mm", h.x, h.y)).font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary)
      ctx.draw(s, at: CGPoint(x: surface.maxX, y: surface.maxY + 14), anchor: .trailing)
    }
  }

  /// Smart guides: magenta alignment lines, and gap markers labelled in mm.
  private func drawGuides(_ ctx: inout GraphicsContext, _ layout: CanvasLayout) {
    let color = Color(red: 0.95, green: 0.2, blue: 0.55)
    for g in model.guides {
      var p = Path()
      switch g {
      case let .alignX(x, y0, y1):
        p.move(to: layout.view(MMPoint(x, y0))); p.addLine(to: layout.view(MMPoint(x, y1)))
        ctx.stroke(p, with: .color(color), lineWidth: 1)
      case let .alignY(y, x0, x1):
        p.move(to: layout.view(MMPoint(x0, y))); p.addLine(to: layout.view(MMPoint(x1, y)))
        ctx.stroke(p, with: .color(color), lineWidth: 1)
      case let .gapX(x0, x1, y):
        let a = layout.view(MMPoint(x0, y)), b = layout.view(MMPoint(x1, y))
        p.move(to: a); p.addLine(to: b)
        for e in [a, b] { p.move(to: CGPoint(x: e.x, y: e.y - 4)); p.addLine(to: CGPoint(x: e.x, y: e.y + 4)) }
        ctx.stroke(p, with: .color(color), lineWidth: 1)
        gapLabel(&ctx, x1 - x0, at: CGPoint(x: (a.x + b.x) / 2, y: a.y - 9), color)
      case let .gapY(y0, y1, x):
        let a = layout.view(MMPoint(x, y0)), b = layout.view(MMPoint(x, y1))
        p.move(to: a); p.addLine(to: b)
        for e in [a, b] { p.move(to: CGPoint(x: e.x - 4, y: e.y)); p.addLine(to: CGPoint(x: e.x + 4, y: e.y)) }
        ctx.stroke(p, with: .color(color), lineWidth: 1)
        gapLabel(&ctx, y1 - y0, at: CGPoint(x: a.x + 6, y: (a.y + b.y) / 2), color, anchor: .leading)
      }
    }
  }

  private func gapLabel(_ ctx: inout GraphicsContext, _ mm: Double, at p: CGPoint, _ color: Color,
                        anchor: UnitPoint = .center) {
    let t = ctx.resolve(Text(String(format: "%.1f", mm)).font(.system(size: 9, weight: .semibold).monospacedDigit())
      .foregroundColor(.white))
    let size = t.measure(in: CGSize(width: 200, height: 40))
    let origin = CGPoint(x: p.x - size.width * anchor.x - 3, y: p.y - size.height / 2 - 1)
    ctx.fill(Path(roundedRect: CGRect(origin: origin, size: CGSize(width: size.width + 6, height: size.height + 2)),
                  cornerRadius: 3), with: .color(color))
    ctx.draw(t, at: CGPoint(x: origin.x + 3, y: origin.y + 1), anchor: .topLeading)
  }

  private func handles(of f: MMRect, _ layout: CanvasLayout) -> [CGPoint] {
    let r = layout.view(f)
    return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY),
            CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
  }

  // MARK: interaction

  private func dragGesture(_ layout: CanvasLayout, offset o: CGPoint) -> some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .local)
      .onChanged { v in
        let start = CGPoint(x: v.startLocation.x - o.x, y: v.startLocation.y - o.y)
        let loc = CGPoint(x: v.location.x - o.x, y: v.location.y - o.y)
        if case .none = drag { begin(at: start, layout: layout) }
        update(to: layout.mm(loc), layout: layout)
      }
      .onEnded { v in
        let start = CGPoint(x: v.startLocation.x - o.x, y: v.startLocation.y - o.y)
        let loc = CGPoint(x: v.location.x - o.x, y: v.location.y - o.y)
        let isClick = hypot(loc.x - start.x, loc.y - start.y) < 3
        finish(at: layout.mm(loc), viewPoint: loc, isClick: isClick, layout: layout)
      }
  }

  private var shiftDown: Bool { NSEvent.modifierFlags.contains(.shift) }

  private func begin(at viewPoint: CGPoint, layout: CanvasLayout) {
    let p = layout.mm(viewPoint)
    model.focusCanvasRequest += 1
    switch model.tool {
    case .rect, .oval, .hex:
      guard design.isFreeLayout else { drag = .marquee(start: p, additive: false); return }
      drag = .create(start: model.snapPoint(p, scale: layout.scale))
    case .polygon:
      drag = .marquee(start: p, additive: true)   // polygon points are added on click (see finish)
    case .select:
      let regions = design.isFreeLayout ? model.regions : []
      if model.selection.count == 1, let r = regions.first(where: { model.selection.contains($0.id) }),
         let h = handles(of: r.frame, layout).firstIndex(where: { hypot($0.x - viewPoint.x, $0.y - viewPoint.y) < 7 }) {
        drag = .resize(handle: h, original: r)
        return
      }
      if let hit = regions.last(where: { $0.contains(p) }) {
        if shiftDown {
          if model.selection.contains(hit.id) { model.selection.remove(hit.id) } else { model.selection.insert(hit.id) }
        } else if !model.selection.contains(hit.id) {
          model.selection = [hit.id]
        }
        model.vectorSelection = []
        let originals = Dictionary(uniqueKeysWithValues: regions.filter { model.selection.contains($0.id) }.map { ($0.id, $0) })
        drag = .move(start: p, originals: originals)
        return
      }
      if model.showVectors, let v = design.vectors.last(where: { !$0.hidden && hitVector($0, viewPoint, layout) }) {
        if shiftDown {
          if model.vectorSelection.contains(v.id) { model.vectorSelection.remove(v.id) } else { model.vectorSelection.insert(v.id) }
        } else {
          model.vectorSelection = [v.id]
        }
        model.selection = []
        drag = .marquee(start: p, additive: true)
        return
      }
      if let bg = design.background, model.showBackground, !bg.locked, bg.frame.contains(p) {
        drag = .moveBackground(start: p, original: bg.frame)
        return
      }
      if !shiftDown { model.selection = []; model.vectorSelection = [] }
      drag = .marquee(start: p, additive: shiftDown)
    }
  }

  private func hitVector(_ v: VectorElement, _ p: CGPoint, _ layout: CanvasLayout) -> Bool {
    let tol: CGFloat = 5
    for (i, sp) in v.subpaths.enumerated() {
      let closed = i < v.closed.count && v.closed[i]
      if closed, v.fill != nil, Geometry.polygonContains(sp, layout.mm(p)) { return true }
      let pts = sp.map { layout.view($0) } + (closed ? [layout.view(sp[0])] : [])
      for j in 1..<max(1, pts.count) {
        let a = pts[j - 1], b = pts[j]
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
        if hypot(a.x + t * dx - p.x, a.y + t * dy - p.y) < tol { return true }
      }
    }
    return false
  }

  private func update(to p: MMPoint, layout: CanvasLayout) {
    switch drag {
    case .none: break
    case let .create(start):
      draftRect = MMRect.spanning(start, model.snapPoint(p, scale: layout.scale))
    case let .move(start, originals):
      var dx = p.x - start.x, dy = p.y - start.y
      if model.snappingSuspended {
        model.guides = []
      } else if model.smartGuides, let box = originals.values.map(\.frame).reduce(nil, { (u: MMRect?, f) in
        guard let u else { return f }
        return MMRect.bounding([MMPoint(u.x, u.y), MMPoint(u.maxX, u.maxY), MMPoint(f.x, f.y), MMPoint(f.maxX, f.maxY)])
      }) {
        // Smart guides on the selection's bounding box; the grid where nothing is close.
        let moved = MMRect(x: box.x + dx, y: box.y + dy, width: box.width, height: box.height)
        let s = model.snapper(excluding: Set(originals.keys), scale: layout.scale).snap(moved, x: .all, y: .all)
        dx = s.dx.map { dx + $0 } ?? model.snapped(dx)
        dy = s.dy.map { dy + $0 } ?? model.snapped(dy)
        model.guides = s.guides
      } else {
        dx = model.snapped(dx); dy = model.snapped(dy)
        model.guides = []
      }
      model.preview = design.regions.map { r in
        guard var o = originals[r.id] else { return r }
        o.offset(dx: dx, dy: dy)
        return o
      }
    case let .resize(handle, original):
      var f = original.frame
      // The dragged edges follow the pointer, snapped to smart guides, else the grid.
      let xEdge: SmartSnapper.Edges = [0, 6, 7].contains(handle) ? .min : [2, 3, 4].contains(handle) ? .max : []
      let yEdge: SmartSnapper.Edges = [0, 1, 2].contains(handle) ? .min : [4, 5, 6].contains(handle) ? .max : []
      var q = p
      if model.snappingSuspended {
        model.guides = []
      } else {
        var raw = f
        if xEdge == .min { raw = MMRect(x: p.x, y: raw.y, width: raw.maxX - p.x, height: raw.height) }
        if xEdge == .max { raw.width = p.x - raw.x }
        if yEdge == .min { raw = MMRect(x: raw.x, y: p.y, width: raw.width, height: raw.maxY - p.y) }
        if yEdge == .max { raw.height = p.y - raw.y }
        let s = model.smartGuides && raw.width > 0 && raw.height > 0
          ? model.snapper(excluding: [original.id], scale: layout.scale).snap(raw, x: xEdge, y: yEdge)
          : (dx: nil, dy: nil, guides: [])
        q = MMPoint(s.dx.map { p.x + $0 } ?? model.snapped(p.x), s.dy.map { p.y + $0 } ?? model.snapped(p.y))
        model.guides = s.guides
      }
      if xEdge == .min { f = MMRect(x: q.x, y: f.y, width: f.maxX - q.x, height: f.height) }
      if xEdge == .max { f.width = q.x - f.x }
      if yEdge == .min { f = MMRect(x: f.x, y: q.y, width: f.width, height: f.maxY - q.y) }
      if yEdge == .max { f.height = q.y - f.y }
      if f.width < 0 { f = MMRect(x: f.x + f.width, y: f.y, width: -f.width, height: f.height) }
      if f.height < 0 { f = MMRect(x: f.x, y: f.y + f.height, width: f.width, height: -f.height) }
      var r = original
      r.setFrame(MMRect(x: f.x, y: f.y, width: max(1, f.width), height: max(1, f.height)))
      model.preview = design.regions.map { $0.id == r.id ? r : $0 }
    case let .marquee(start, _):
      marquee = MMRect.spanning(start, p)
    case let .moveBackground(start, original):
      backgroundPreview = MMRect(x: original.x + p.x - start.x, y: original.y + p.y - start.y,
                                 width: original.width, height: original.height)
    }
  }

  private func finish(at p: MMPoint, viewPoint: CGPoint, isClick: Bool, layout: CanvasLayout) {
    defer { drag = .none; draftRect = nil; marquee = nil; backgroundPreview = nil; model.guides = [] }
    switch drag {
    case .none: break
    case .create:
      if let d = draftRect, let shape = model.tool.shape, d.width >= 2, d.height >= 2 {
        model.addRegion(shape: shape, frame: d)
        model.tool = .select
      }
    case .move, .resize:
      if let p = model.preview {
        model.preview = nil
        model.update { $0.regions = p }
      }
    case let .marquee(_, additive):
      if model.tool == .polygon && isClick {
        addPolygonPoint(model.snapPoint(p, scale: layout.scale), viewPoint: viewPoint, layout: layout)
        return
      }
      guard let m = marquee, m.width > 0.5 || m.height > 0.5 else { return }
      let regions = design.isFreeLayout ? design.regions.filter { m.intersects($0.frame) }.map(\.id) : []
      let vectors = model.showVectors ? design.vectors.filter { !$0.hidden && m.intersects($0.bounds) }.map(\.id) : []
      if additive {
        model.selection.formUnion(regions); model.vectorSelection.formUnion(vectors)
      } else {
        model.selection = Set(regions); model.vectorSelection = regions.isEmpty ? Set(vectors) : []
      }
    case .moveBackground:
      if let f = backgroundPreview { model.update { $0.background?.frame = f } }
    }
  }

  private func addPolygonPoint(_ p: MMPoint, viewPoint: CGPoint, layout: CanvasLayout) {
    guard design.isFreeLayout else { return }
    let now = Date()
    defer { lastClick = (now, viewPoint) }
    let draft = model.polygonDraft
    let closesOnFirst = draft.count >= 3 && hypot(layout.view(draft[0]).x - viewPoint.x, layout.view(draft[0]).y - viewPoint.y) < 8
    let doubleClick = lastClick.map { now.timeIntervalSince($0.0) < 0.35 && hypot($0.1.x - viewPoint.x, $0.1.y - viewPoint.y) < 5 } ?? false
    if closesOnFirst || (doubleClick && draft.count >= 3) {
      model.finishPolygon()
    } else if draft.last != p {
      model.polygonDraft.append(p)
    }
  }
}

extension EditorModel {
  func finishPolygon() {
    let pts = polygonDraft
    polygonDraft = []
    guard pts.count >= 3 else { return }
    addRegion(shape: .polygon, frame: MMRect.bounding(pts), points: pts)
    tool = .select
  }
}
