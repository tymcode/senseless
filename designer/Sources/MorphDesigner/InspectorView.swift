import DesignerCore
import SwiftUI

struct InspectorView: View {
  let design: MorphDesign
  @ObservedObject var model: EditorModel

  var selected: [Region] { design.regions.filter { model.selection.contains($0.id) } }

  var body: some View {
    Form {
      if selected.count == 1, let r = selected.first {
        RegionInspector(region: r, freeLayout: design.isFreeLayout) { change in
          model.update { d in
            if let i = d.regions.firstIndex(where: { $0.id == r.id }) { change(&d.regions[i]) }
          }
        }
      } else if selected.count > 1 {
        Section("\(selected.count) regions") {
          Picker("Type", selection: Binding(
            get: { Set(selected.map { $0.function.kind }).count == 1 ? selected[0].function.kind : .unknown },
            set: { k in applyToSelection { $0.values = k.defaultValues; $0.threshold = k.defaultThreshold } })) {
            ForEach(RegionKind.selectable) { Text($0.title).tag($0) }
            if Set(selected.map { $0.function.kind }).count > 1 { Text("Mixed").tag(RegionKind.unknown) }
          }
          if design.isFreeLayout {
            Button("Bring to Front") { model.bringToFront() }
            Button("Send to Back") { model.sendToBack() }
            Button("Delete", role: .destructive) { model.deleteSelection() }
          }
        }
      } else {
        Section("Map") {
          TextField("Name", text: Binding(get: { design.name }, set: { v in model.update { $0.name = v } }))
          LabeledContent("Overlay", value: design.overlay)
          LabeledContent("Regions", value: design.isFreeLayout ? "\(design.regions.count) of 96" : "\(design.regions.count)")
        }
        Section {
          Text(design.isFreeLayout
               ? "The name is what SenselApp and the Morph show for the map. Drawn layouts are Innovator's maps: the Morph uses them when an Innovator's overlay is attached. To play them on any surface, export a layout for senseless-mpe."
               : "Fixed overlay: pick regions in the sidebar to change what they send.")
            .font(.callout).foregroundStyle(.secondary)
        }
        Section("Canvas") {
          Toggle("Smart guides", isOn: $model.smartGuides)
            .help("Snap to other regions' edges and centres, and to spacings already used between regions.")
          Toggle("Snap to grid", isOn: $model.snap)
          Picker("Grid", selection: $model.gridMM) {
            Text("0.5 mm").tag(0.5); Text("1 mm").tag(1.0); Text("2 mm").tag(2.0); Text("5 mm").tag(5.0)
          }
          .disabled(!model.snap)
          Text("Hold ⌘ while dragging to place freely, without any snapping.")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .formStyle(.grouped)
  }

  private func applyToSelection(_ change: @escaping (inout Region) -> Void) {
    let ids = model.selection
    model.update { d in for i in d.regions.indices where ids.contains(d.regions[i].id) { change(&d.regions[i]) } }
  }
}

private struct RegionInspector: View {
  let region: Region
  let freeLayout: Bool
  let change: ((inout Region) -> Void) -> Void

  private var f: RegionFunction { region.function }

  private func fn(_ edit: @escaping (inout RegionFunction) -> Void) {
    change { r in var x = RegionFunction(values: r.values); edit(&x); r.values = x.values }
  }

  var body: some View {
    Section("Region") {
      TextField("Name", text: Binding(get: { region.name }, set: { v in change { $0.name = v } }))
      Picker("Type", selection: Binding(get: { f.kind }, set: { k in
        change { $0.values = k.defaultValues; $0.threshold = k.defaultThreshold }
      })) {
        ForEach(RegionKind.selectable) { Text($0.title).tag($0) }
        if f.kind == .unknown { Text(RegionKind.unknown.title).tag(RegionKind.unknown) }
      }
      Picker("Touch threshold", selection: Binding(get: { region.threshold }, set: { v in change { $0.threshold = v } })) {
        ForEach(RegionFunction.thresholds, id: \.self) { Text("\($0)").tag($0) }
        if !RegionFunction.thresholds.contains(region.threshold) { Text("\(region.threshold)").tag(region.threshold) }
      }
    }

    functionSection

    if freeLayout {
      Section("Shape") {
        Picker("Shape", selection: Binding(get: { region.shape }, set: { s in
          change { r in
            if s == .polygon && r.shape != .polygon { r.points = r.outline(); r.shape = .polygon }
            else if s != .polygon { r.points = []; r.shape = s }
          }
        })) {
          Text("Rectangle").tag(RegionShape.rect)
          Text("Oval").tag(RegionShape.oval)
          Text("Hexagon").tag(RegionShape.hex)
          Text("Polygon").tag(RegionShape.polygon)
        }
        if region.shape == .polygon {
          Text("The Morph's firmware only knows rectangles, ovals and hexagons, so a polygon is sent to it as its bounding box. senseless-mpe uses the exact outline.")
            .font(.caption).foregroundStyle(.secondary)
        }
        mmField("X", \.x); mmField("Y", \.y); mmField("Width", \.width); mmField("Height", \.height)
        ColorPicker("Colour", selection: Binding(
          get: { Color(red: Double(region.color.r) / 255, green: Double(region.color.g) / 255, blue: Double(region.color.b) / 255) },
          set: { c in
            guard let ns = NSColor(c).usingColorSpace(.sRGB) else { return }
            change { $0.color = RGB(UInt8(ns.redComponent * 255), UInt8(ns.greenComponent * 255), UInt8(ns.blueComponent * 255)) }
          }), supportsOpacity: false)
      }
    }

    Section("Bytes") {
      Text(region.values.map { String($0) }.joined(separator: " ") + "   LED " + region.led.map { String($0) }.joined(separator: " "))
        .font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
    }
  }

  private func mmField(_ label: String, _ key: WritableKeyPath<MMRect, Double>) -> some View {
    TextField(label, value: Binding(get: { region.frame[keyPath: key] }, set: { v in
      change { r in var fr = r.frame; fr[keyPath: key] = max(key == \.width || key == \.height ? 1 : -1000, v); r.setFrame(fr) }
    }), format: .number.precision(.fractionLength(0...2)))
  }

  @ViewBuilder private var functionSection: some View {
    switch f.kind {
    case .midiNote:
      Section("MIDI note") {
        noteStepper
        channelPicker
        destinationPicker("Aftertouch", get: { $0.aftertouch }, set: { $0.aftertouch = $1 }, allowOff: true)
        Toggle("Toggle (latch)", isOn: Binding(get: { f.toggles }, set: { v in fn { $0.toggles = v } }))
        Toggle("Pitch bend", isOn: Binding(get: { f.bendsPitch }, set: { v in fn { $0.bendsPitch = v } }))
      }
    case .midiCCButton:
      Section("MIDI CC button") {
        destinationPicker("Sends", get: { $0.ccDestination }, set: { $0.ccDestination = $1 }, allowOff: false)
        channelPicker
        Toggle("Toggle (latch)", isOn: Binding(get: { f.toggles }, set: { v in fn { $0.toggles = v } }))
        destinationPicker("Aftertouch", get: { $0.aftertouch }, set: { $0.aftertouch = $1 }, allowOff: true)
      }
    case .midiCCSlider:
      Section("MIDI CC slider/knob") {
        Picker("Style", selection: Binding(get: { f.sliderStyle }, set: { v in fn { $0.sliderStyle = v } })) {
          ForEach(RegionFunction.SliderStyle.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        destinationPicker("Sends", get: { $0.ccDestination }, set: { $0.ccDestination = $1 }, allowOff: false)
        channelPicker
        destinationPicker("Aftertouch", get: { $0.aftertouch }, set: { $0.aftertouch = $1 }, allowOff: true)
      }
    case .mpePad, .midiXYZ:
      Section(f.kind == .mpePad ? "MPE pad" : "MIDI XYZ pad") {
        noteStepper
        destinationPicker("X", get: { $0.x }, set: { $0.x = $1 }, allowOff: true)
        destinationPicker("Y", get: { $0.y }, set: { $0.y = $1 }, allowOff: true)
        destinationPicker("Z (pressure)", get: { $0.z }, set: { $0.z = $1 }, allowOff: true)
        if f.kind == .mpePad {
          Picker("Pitch-bend travel", selection: Binding(get: { f.bendSpan }, set: { v in fn { $0.bendSpan = v } })) {
            ForEach(0..<RegionFunction.bendSpans.count, id: \.self) { Text(RegionFunction.bendSpans[$0]).tag($0) }
          }
        } else {
          channelPicker
        }
        Toggle("Absolute X", isOn: Binding(get: { f.absoluteX }, set: { v in fn { $0.absoluteX = v } }))
        Toggle("Absolute Y", isOn: Binding(get: { f.absoluteY }, set: { v in fn { $0.absoluteY = v } }))
        Toggle("Hold value on release", isOn: Binding(get: { f.holdsValue }, set: { v in fn { $0.holdsValue = v } }))
        Toggle("14-bit", isOn: Binding(get: { f.highResolution }, set: { v in fn { $0.highResolution = v } }))
      }
    case .unknown, .mmcButton, .morphModifier, .touchpad, .keyboardButton, .keyboardSlider, .keyboardKnobModifier,
         .keyboardPressure, .keyboardMedia, .gamepad, .setting:
      Section(f.kind.title) {
        ForEach(1..<7, id: \.self) { i in
          Stepper(value: Binding(get: { Int(region.values[i]) }, set: { v in change { $0.values[i] = UInt8(max(0, min(255, v))) } }),
                  in: 0...255) { LabeledContent("Byte \(i)", value: "\(region.values[i])") }
        }
        Text("Editing for this type isn't built in yet; these are its raw parameter bytes (see docs/OVERLAY_MAPS.md).")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private var noteStepper: some View {
    Stepper(value: Binding(get: { f.note }, set: { v in fn { $0.note = v } }), in: 0...127) {
      LabeledContent("Note", value: "\(RegionFunction.noteName(f.note)) (\(f.note))")
    }
  }

  private var channelPicker: some View {
    Picker("Channel", selection: Binding(get: { f.channel }, set: { v in fn { $0.channel = v } })) {
      ForEach(0..<16, id: \.self) { Text("\($0 + 1)").tag($0) }
    }
  }

  private func destinationPicker(_ label: String, get: @escaping (RegionFunction) -> Destination,
                                 set: @escaping (inout RegionFunction, Destination) -> Void, allowOff: Bool) -> some View {
    let current = get(f)
    var options: [Destination] = allowOff ? [.off] : []
    options += [.pitchBend, .channelPressure, .polyAftertouch]
    options += (1...127).map { Destination.cc($0) }
    return Picker(label, selection: Binding(get: { current }, set: { v in fn { set(&$0, v) } })) {
      ForEach(options, id: \.self) { Text($0.title).tag($0) }
      if !options.contains(current) { Text(current.title).tag(current) }
    }
  }
}
