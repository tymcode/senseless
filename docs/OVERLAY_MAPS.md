# Overlay maps (firmware-side MIDI / MPE / HID)

The Morph's own firmware turns touches into USB-MIDI (including MPE), keyboard,
trackpad and gamepad output. Which output each region of the surface produces is set
by **maps** stored in flash, one per overlay type; the firmware picks the map for
whichever overlay is attached (detected magnetically). SenselApp was the only tool that
could write those maps. `senseless map-flash` replaces that function.

> **Status: verified on a Morph (firmware 0.19.216).** Flashing Sensel's
> `No Overlay - Multitouch v1.2` map changed only that slot's body (read back
> byte-exact). The header and the other maps were untouched, and the firmware used the
> new map after the reboot. `senseless` still refuses to write without `--yes`, always
> backs up first, and can restore or clear. The three factory/SenselApp maps read from
> that device also matched this layout exactly.

## Flash area (register 0xC5, 17 408 bytes = 68 × 256-byte pages)

### Header (bytes 0–95)

```
00  CA FE FE ED            magic
04  00 44 00 00            0x44 = 68 pages
08  01 00 00 00
0C  slot entries, 4 bytes each: 00 <page> 07 08   (FF FF FF FF = empty)
```

| slot (header offset) | overlay | body page | body size | regions |
|---|---|---|---|---|
| 12 | QWERTY Keyboard | 4 | 1024 | 79 |
| 16 | Piano | 8 | 1024 | 38 |
| 20 | Music Production | 12 | 1024 | 47 |
| 24 | Drum Pad | 16 | 1024 | 21 |
| 28 | Art | 20 | 1024 | 20 |
| 32 | Gaming | 24 | 1024 | 23 |
| 36 | *Morph (device settings)* | 28 | — | 9 setting bytes |
| 40 | Video Editing | 32 | 1024 | 66 |
| 44 | Innovator's | 44 | 2048 | 96 |
| 48 | No Overlay | 40 | 1024 | 1 |
| 52 | Buchla Thunder | 52 | 4096 | 306 |

The body page is `slot − 8`, except Innovator's and Thunder, which use `slot`.

### Body

```
13 00 00 00                       map format version (19)
per region:
  v0..v6                          7 value bytes (widget type + parameters)
  l0..l2                          3 "LED" bytes (l2 = touch threshold)
  Innovator's only:
    4 × (int byte, frac byte)     region rectangle in mm, 8.8 fixed point
    s0, s4                        setting bytes 0 and 4
Generic overlays only:
  0D 0D <map label ASCII> 0D 0D   label = .senselmap file name without extension
zero padding to body size
```

### Writing sequence (as SenselApp did it)

1. Read the current header (and in senseless: back up all 17 408 bytes).
2. VS-write the body at offset `page << 8`.
3. VS-write the 96-byte header at offset 0, keeping other slots, with the first 12 bytes
   reset to the default prefix and this slot set to `00 <page> 07 08`.
4. Write `1` to register 0xC8 (FLASH_APP_RESET). The Morph reboots.

**Clear all maps:** VS-write 512 × `0xFF` at offset 0, then step 4.

## The `.senselmap` text format

```
SenselMap
<version>
<regions>
<value columns = 7>
<regions lines of 7 comma-separated bytes>        values
<regions lines>                                     values_original (ignored)
<overlay name>                                      e.g. "Buchla Thunder"
<map name>
<led rows>
<led cols = 3>
<led rows lines> × 2                                LED + LED_original
<position rows>
<position cols = 4>
<position rows lines of floats> × 2
<settings rows>
<settings cols = 5>
<settings rows lines>
<position rows lines of strings>                    version ≥ 17, display only
```

Maps from versions 16–19 compile directly. Older versions go through SenselApp's
migrations (`senselmap_upgrade`). Pre-0.10 binary (.NET `BinaryFormatter`) maps are not
supported.

## Region value bytes

`v0` is the widget type:

| v0 | widget |
|----|--------|
| 0 | keyboard |
| 1 | MIDI (notes, CCs, sliders, …) |
| 2 | gamepad |
| 3 | **MPE** |
| 4 | touchpad |
| 5 | setting |
| 6 | string |

For **MPE** regions (from SenselApp's MPE editor panel):

| byte | meaning |
|------|---------|
| v1 | 0 MPE pad, 1 MIDI XYZ pad |
| v2 | MIDI note |
| v3 | X destination |
| v4 | Y destination |
| v5 | Z (pressure) destination |
| v6 | flags: bit0 14-bit, bit1 absolute X, bit2 absolute Y, bit3 **no** snap-back; bit7 + bits 4–6 = pitch-bend span. On XYZ pads, bits 4–7 are the MIDI channel (0–15) instead |
| l2 | touch threshold (one of 0, 5, 12, 20, 40, 60, 80, 120, 160, 200, 250) |

Destination values: `0` off, `1–127` CC number, `128` pitch bend, `129` poly
aftertouch, `130` channel aftertouch.

Pitch-bend span index (bits 4–6 of v6): 0 = 460 mm, 1 = 230 mm, 2 = 130 mm,
3 = 920 mm, 4 = 1840 mm, 5 = no pitch bend. This is the finger travel for the
full bend range.

### All region types (SenselApp's "Button Event Type")

SenselApp classifies a region by `v0` and `v1` like this:

| v0 | v1 | Type | Parameters |
|----|----|------|------------|
| 1 | 5 (also 2 = pad, 6 = toggle, 19 = white key) | MIDI Note Button | v2 channel (0–15), v3 note, v4 aftertouch destination, v5 bit7 set = pitch bend **off** |
| 1 | 0 / 1 | MIDI CC Button (toggle / momentary) | v2 channel, v3 CC (128 pitch bend, 129 poly AT, 130 channel AT), v4 aftertouch |
| 1 | 3 / 4 / 20 | MIDI CC Knob / H slider / V slider | v2 channel, v3 CC, v4 aftertouch |
| 1 | 14 | MMC Button | |
| 1 | other (7, 8, …) | MIDI Morph Modifier | |
| 3 | 0 | MPE XYZ Pad | see above |
| 3 | 1 | MIDI XYZ Pad | same bytes as MPE, except v6 bits 4–7 = channel (0–15) |
| 4 | 5 (7 = use the Innovator's map, No Overlay only) | Touchpad Area | |
| 0 | 0, 1, 3 | Keyboard Button | |
| 0 | 2, 6, 7 | Keyboard Slider/Knob | |
| 0 | 9 / 8 / 4 | Keyboard Knob Modifier / Pressure / Media | |
| 2 | any | Gamepad Control | |
| 5 | any | Setting Button | |

Touch thresholds (`l2`) come from the list `0, 5, 12, 20, 40, 60, 80, 120, 160, 200, 250`.
SenselApp's defaults are 12 for most types, 40 for gamepad and 120 for keyboard pressure.

### Innovator's regions

Each Innovator's region also stores its box (`x, y, w, h` in mm from the top-left of the
230 × 130 mm surface, flashed as 8.8 fixed point) and two setting bytes. `s0` is the
shape the firmware hit-tests: **0 rectangle, 1 oval, 2 hexagon** (the hexagon has its
points at the left and right edge midpoints). `s4` is always 0. Settings 1–3 in the
`.senselmap` are a display colour (RGB) and aren't flashed. A region with zero width is
an empty slot. The per-region string lines at the end of version ≥ 17 files hold the
texts of SenselApp's "String" widget (on start, update, end).

[Morph Designer](../designer/) edits all of this graphically.

## Ready-made maps

Sensel's [sensel-controller-scripts](https://github.com/sensel/sensel-controller-scripts)
repository has MPE maps for Thunder, Piano, Music Production, Drum Pad and Innovator's
overlays (Bitwig and Ableton Live 11 folders). All of them parse and compile with
`senseless map-check`.
