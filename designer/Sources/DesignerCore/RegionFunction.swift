// RegionFunction: what a region sends, decoded from its 7 widget bytes (v0…v6).
// Byte meanings come from SenselApp 0.19.32's editor panels; see docs/OVERLAY_MAPS.md.
import Foundation

public enum RegionKind: String, CaseIterable, Identifiable {
  case midiNote, midiCCButton, midiCCSlider, midiXYZ, mpePad, mmcButton, morphModifier
  case touchpad, keyboardButton, keyboardSlider, keyboardKnobModifier, keyboardPressure
  case keyboardMedia, gamepad, setting, unknown

  public var id: String { rawValue }

  /// Kinds offered when creating or changing a region (SenselApp's dropdown order).
  public static let selectable: [RegionKind] = [
    .mpePad, .midiNote, .midiCCButton, .midiCCSlider, .midiXYZ, .mmcButton, .morphModifier,
    .touchpad, .keyboardButton, .keyboardSlider, .keyboardKnobModifier, .keyboardPressure,
    .keyboardMedia, .gamepad, .setting,
  ]

  public var title: String {
    switch self {
    case .midiNote: return "MIDI Note Button"
    case .midiCCButton: return "MIDI CC Button"
    case .midiCCSlider: return "MIDI CC Slider/Knob"
    case .midiXYZ: return "MIDI XYZ Pad"
    case .mpePad: return "MPE XYZ Pad"
    case .mmcButton: return "MMC Button"
    case .morphModifier: return "MIDI Morph Modifier"
    case .touchpad: return "Touchpad Area"
    case .keyboardButton: return "Keyboard Button"
    case .keyboardSlider: return "Keyboard Slider/Knob"
    case .keyboardKnobModifier: return "Keyboard Knob Modifier"
    case .keyboardPressure: return "Keyboard Pressure"
    case .keyboardMedia: return "Keyboard Media"
    case .gamepad: return "Gamepad Control"
    case .setting: return "Setting Button"
    case .unknown: return "Other (raw bytes)"
    }
  }

  /// Defaults SenselApp applies when you pick the type (SwitchButtonEvent).
  public var defaultValues: [UInt8] {
    switch self {
    case .midiNote: return [1, 5, 0, 60, 0, 0, 0]
    case .midiCCButton: return [1, 1, 0, 1, 0, 0, 0]
    case .midiCCSlider: return [1, 20, 0, 1, 0, 0, 0]
    case .midiXYZ: return [3, 1, 60, 20, 21, 22, 4]
    case .mpePad: return [3, 0, 60, 128, 74, 130, 4]
    case .mmcButton: return [1, 14, 0, 0, 0, 0, 0]
    case .morphModifier: return [1, 7, 0, 0, 0, 0, 0]
    case .touchpad: return [4, 5, 0, 0, 200, 0, 0]
    case .keyboardButton: return [0, 0, 0, 0, 0, 0, 0]
    case .keyboardSlider: return [0, 2, 0, 0, 0, 0, 0]
    case .keyboardKnobModifier: return [0, 9, 0, 0, 0, 0, 0]
    case .keyboardPressure: return [0, 8, 0, 0, 0, 0, 0]
    case .keyboardMedia: return [0, 4, 0, 0, 0, 0, 0]
    case .gamepad: return [2, 2, 0, 0, 0, 0, 0]
    case .setting: return [5, 0, 0, 0, 0, 0, 0]
    case .unknown: return [0, 0, 0, 0, 0, 0, 0]
    }
  }

  /// SenselApp's default touch threshold (LED byte 2) for the type.
  public var defaultThreshold: UInt8 {
    switch self {
    case .keyboardButton, .keyboardSlider, .keyboardKnobModifier, .keyboardMedia: return 12
    case .keyboardPressure: return 120
    case .gamepad: return 40
    default: return 12
    }
  }

  public var isMIDI: Bool {
    switch self {
    case .midiNote, .midiCCButton, .midiCCSlider, .midiXYZ, .mpePad, .mmcButton, .morphModifier: return true
    default: return false
    }
  }
}

/// MIDI destinations used by CC, aftertouch and XYZ axes.
public enum Destination: Hashable {
  case off, cc(Int), pitchBend, polyAftertouch, channelPressure

  public init(byte: UInt8) {
    switch byte {
    case 0: self = .off
    case 1...127: self = .cc(Int(byte))
    case 128: self = .pitchBend
    case 129: self = .polyAftertouch
    default: self = .channelPressure
    }
  }
  public var byte: UInt8 {
    switch self {
    case .off: return 0
    case let .cc(n): return UInt8(max(1, min(127, n)))
    case .pitchBend: return 128
    case .polyAftertouch: return 129
    case .channelPressure: return 130
    }
  }
  public var title: String {
    switch self {
    case .off: return "Off"
    case let .cc(n): return "CC \(n)"
    case .pitchBend: return "Pitch bend"
    case .polyAftertouch: return "Poly aftertouch"
    case .channelPressure: return "Channel pressure"
    }
  }
}

public struct RegionFunction: Hashable {
  public var values: [UInt8]
  public init(values: [UInt8]) {
    self.values = Array(values.prefix(7)) + Array(repeating: 0, count: max(0, 7 - values.count))
  }

  public var kind: RegionKind {
    // Same classification as SenselApp's inspector (SenselAppBottomPanel.SetValues).
    let v0 = values[0], v1 = values[1]
    switch (v0, v1) {
    case (0, 2), (0, 6), (0, 7): return .keyboardSlider
    case (0, 9): return .keyboardKnobModifier
    case (0, 8): return .keyboardPressure
    case (0, 4): return .keyboardMedia
    case (0, _): return .keyboardButton
    case (1, 5), (1, 19), (1, 2), (1, 6): return .midiNote
    case (1, 3), (1, 4), (1, 20): return .midiCCSlider
    case (1, 0), (1, 1): return .midiCCButton
    case (1, 14): return .mmcButton
    case (1, _): return .morphModifier
    case (3, 0): return .mpePad
    case (3, 1): return .midiXYZ
    case (2, _): return .gamepad
    case (4, 7): return .unknown        // "use the Innovator's map", No Overlay only
    case (4, _): return .touchpad
    case (5, _): return .setting
    default: return .unknown
    }
  }

  // MIDI note / CC buttons and sliders: v2 = channel (0-15), v3 = note or CC, v4 = aftertouch.
  // XYZ pads have their note in v2, so their channel is in the high four bits of v6.
  public var channel: Int {
    get { Int(kind == .midiXYZ ? values[6] >> 4 : values[2]) }
    set {
      let v = UInt8(max(0, min(15, newValue)))
      if kind == .midiXYZ { values[6] = values[6] & 0x0F | v << 4 } else { values[2] = v }
    }
  }
  public var note: Int {
    get { Int(kind == .midiXYZ || kind == .mpePad ? values[2] : values[3]) }
    set {
      let v = UInt8(max(0, min(127, newValue)))
      if kind == .midiXYZ || kind == .mpePad { values[2] = v } else { values[3] = v }
    }
  }
  public var ccDestination: Destination { get { Destination(byte: values[3]) } set { values[3] = newValue.byte } }
  public var aftertouch: Destination { get { Destination(byte: values[4]) } set { values[4] = newValue.byte } }
  public var toggles: Bool {
    get { kind == .midiNote ? values[1] == 6 : kind == .midiCCButton && values[1] == 0 }
    set {
      guard newValue != toggles else { return }   // keeps the other note styles (pad, white key)
      if kind == .midiNote { values[1] = newValue ? 6 : 5 }
      else if kind == .midiCCButton { values[1] = newValue ? 0 : 1 }
    }
  }
  /// MIDI notes only: whether sliding the finger bends the note. The stored bit means "off".
  public var bendsPitch: Bool {
    get { values[5] & 0x80 == 0 }
    set { values[5] = newValue ? values[5] & 0x7F : values[5] | 0x80 }
  }

  public enum SliderStyle: UInt8, CaseIterable { case knob = 3, horizontal = 4, vertical = 20
    public var title: String { self == .knob ? "Knob" : self == .horizontal ? "Horizontal slider" : "Vertical slider" }
  }
  public var sliderStyle: SliderStyle {
    get { SliderStyle(rawValue: values[1]) ?? .vertical }
    set { values[1] = newValue.rawValue }
  }

  // XYZ / MPE pads: v3 = X, v4 = Y, v5 = Z destinations, v6 = flags.
  public var x: Destination { get { Destination(byte: values[3]) } set { values[3] = newValue.byte } }
  public var y: Destination { get { Destination(byte: values[4]) } set { values[4] = newValue.byte } }
  public var z: Destination { get { Destination(byte: values[5]) } set { values[5] = newValue.byte } }
  private func flag(_ m: UInt8) -> Bool { values[6] & m != 0 }
  private mutating func setFlag(_ m: UInt8, _ on: Bool) { values[6] = on ? values[6] | m : values[6] & ~m }
  public var highResolution: Bool { get { flag(1) } set { setFlag(1, newValue) } }
  public var absoluteX: Bool { get { flag(2) } set { setFlag(2, newValue) } }
  public var absoluteY: Bool { get { flag(4) } set { setFlag(4, newValue) } }
  public var holdsValue: Bool { get { flag(8) } set { setFlag(8, newValue) } }   // "no snap-back"
  /// MPE pads only: finger travel for the full bend range. Bit 7 says it has been set.
  public static let bendSpans = ["460 mm", "230 mm", "130 mm", "920 mm", "1840 mm", "No pitch bend"]
  public var bendSpan: Int {
    get { flag(0x80) ? Int((values[6] >> 4) & 0x7) : 0 }
    set { values[6] = (values[6] & 0x8F) | UInt8((max(0, min(5, newValue)) & 0x7) << 4) | 0x80 }
  }

  /// Thresholds SenselApp offers (LED byte 2).
  public static let thresholds: [UInt8] = [0, 5, 12, 20, 40, 60, 80, 120, 160, 200, 250]

  public var summary: String {
    switch kind {
    case .midiNote: return "Note \(Self.noteName(note)) ch \(channel + 1)"
    case .midiCCButton: return "\(ccDestination.title) ch \(channel + 1) (\(toggles ? "toggle" : "momentary"))"
    case .midiCCSlider: return "\(sliderStyle.title): \(ccDestination.title) ch \(channel + 1)"
    case .midiXYZ: return "\(Self.noteName(note)) ch \(channel + 1) · X \(x.title) · Y \(y.title) · Z \(z.title)"
    case .mpePad: return "\(Self.noteName(note)) · X \(x.title) · Y \(y.title) · Z \(z.title)"
    default: return kind.title
    }
  }

  /// Compact label for drawing inside a region.
  public var shortSummary: String {
    switch kind {
    case .midiNote: return Self.noteName(note)
    case .midiCCButton, .midiCCSlider: return ccDestination.title
    case .mpePad: return "\(Self.noteName(note)) · MPE"
    case .midiXYZ: return "\(Self.noteName(note)) · XYZ"
    default: return kind.title
    }
  }

  public static func noteName(_ n: Int) -> String {
    let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    return "\(names[((n % 12) + 12) % 12])\(n / 12 - 2)"   // SenselApp/Ableton octave numbering (60 = C3)
  }
}
