# Morph Designer

A graphical map designer for the Sensel Morph, replacing the parts of SenselApp you need
to make your own layouts. Native SwiftUI, universal (Apple Silicon + Intel), macOS 13+.

- **Draw regions** with rectangle, oval, hexagon and polygon tools on the 230 × 130 mm
  surface. Move and resize with handles, nudge with the arrow keys, undo with ⌘Z.
- **Copy, cut and paste** regions and imported SVG shapes (⌘C / ⌘X / ⌘V), within a design
  or between designs, or duplicate them in one step with ⌘D. Repeated pastes step 5 mm
  further each time. A paste after Cut goes back in place.
- **Smart guides** snap what you move, resize or draw to:
  - the edges and centres of other regions, of SVG shapes and of the surface (magenta lines);
  - **spacings you've already used**: put a region next to another and it snaps to any gap
    already in the layout, with both the matched gap and the new one labelled in mm.

  Where no guide is close, the grid applies. Hold **⌘** while dragging to place freely,
  and turn either kind of snapping off in the inspector.
- **Trace over a picture**: *File → Import Background Image…* (PNG, JPEG, …) puts it
  under the canvas. Set its opacity, or unlock it to drag it into place.
- **Import SVG designs**: *File → Import SVG…*. Every shape appears in the sidebar. Delete
  the ones you don't want (select, then ⌫), hide them, or turn them into regions
  (**Make Regions → From Outlines** or **As Bounding Boxes**).
- **Choose what each region sends** in the inspector. The types are the same as SenselApp's:
  MPE pad, MIDI note, CC button, CC slider/knob, XYZ pad, plus the keyboard, gamepad and
  setting types.
- **Open existing maps**: `.senselmap` files from SenselApp or Sensel's
  [controller scripts](https://github.com/sensel/sensel-controller-scripts). Innovator's
  maps open as editable shapes. Fixed overlays (Thunder, Piano, …) open as a list of their
  regions, so you can change what each one sends.
- **Save** designs as `.morphdesign` files (JSON, including the background and SVG layers).

## Getting a design onto the Morph

| Menu | What it does |
|---|---|
| **Morph → Send to Morph…** | Writes the map into the Morph's flash, in that overlay's slot. Other slots are kept, and all maps are backed up first to `~/Library/Application Support/Morph Designer/Backups`. |
| **Morph → Install in SenselApp** | Copies the map into SenselApp's library (`~/Library/Application Support/unity.Sensel.SenselApp/<overlay>/`), where SenselApp lists it. |
| **File → Export Map (.senselmap)…** | A plain map file for SenselApp, `senseless map-flash`, or sharing. |
| **File → Export Layout for senseless-mpe…** | A `.senselesslayout` file for `senseless-mpe --layout`. |

### Firmware limits, and why there are two ways to play a design

The Morph's firmware stores freely drawn layouts only in the **Innovator's overlay** slot,
and only as **rectangles, ovals or hexagons, at most 96**. It uses that map only while an
Innovator's overlay is attached, because it picks the map from the magnets in whatever
overlay is on the surface. When you send or export a design, polygons go to the firmware
as their bounding boxes, and the app tells you about anything it had to change.

`senseless-mpe --layout file.senselesslayout` plays a design on the computer instead,
with any overlay or none:
- **Exact outlines:** polygons and imported SVG shapes are used as drawn, with no region limit.
- **MPE pads** get a member channel per finger. X, Y and Z go to the destinations set in
  the inspector, and one region width of travel is one semitone.
- **Note buttons, CC buttons and CC sliders/knobs** send on their configured channel.
- **Keyboard, gamepad and setting regions** are firmware-only and are ignored here.

## Build

Requires Xcode 15 or newer (or its command-line tools).

```sh
cd designer
scripts/build-app.sh          # → build/Morph Designer.app (universal)
swift test                    # unit tests
```

The tests include a byte-for-byte round trip of every map in Sensel's controller-scripts
repository, when it's checked out next to `senseless` (or set `SENSEL_MAPS_DIR`).

For checking the drawing code without a window:
`"Morph Designer.app/Contents/MacOS/Morph Designer" --snapshot <file.senselmap|.morphdesign> out.png [extra.svg]`

## Layout of the code

| Target | Contents |
|---|---|
| `CSenseless` | the senseless C code (LibSensel and the `.senselmap` compiler), compiled in place from `../lib` and `../tools` |
| `DesignerCore` | platform-neutral model: `.senselmap` reading and writing, the design document, SVG import, exporters, device access, the SenselApp library |
| `MorphDesigner` | the SwiftUI app |

`DesignerCore` has no UI code, so a Windows or Linux front end could reuse it. Device
access already goes through LibSensel, which has a Linux serial backend.

## Status

- Verified: map compiling (byte-identical to the C compiler on all 23 published maps),
  SVG import, Innovator's export, and canvas rendering (offscreen snapshots).
- `senseless-mpe --layout` was verified with synthetic touches.
- **Not yet tried on hardware:** Send to Morph for an Innovator's map, since none was
  available. It uses the same flash sequence that has been verified on hardware for the
  No Overlay slot.
