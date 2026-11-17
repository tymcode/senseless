// swift-tools-version:5.9
// Morph Designer: a graphical map designer for the Sensel Morph.
import PackageDescription

let package = Package(
  name: "MorphDesigner",
  platforms: [.macOS(.v13)],
  products: [
    .executable(name: "MorphDesigner", targets: ["MorphDesigner"]),
  ],
  targets: [
    // The senseless C code (LibSensel + .senselmap compiler), built in place from ../lib and ../tools.
    .target(
      name: "CSenseless",
      cSettings: [
        .define("SENSEL_PRESSURE"),
        .define("SENSELESS_VERSION", to: "\"0.1.0\""),
        .unsafeFlags(["-Wno-unused-function"]),
      ],
      linkerSettings: [
        .linkedFramework("IOKit"),
        .linkedFramework("CoreFoundation"),
      ]),
    // Platform-neutral model: maps, designs, SVG import, exporters, device access.
    .target(name: "DesignerCore", dependencies: ["CSenseless"]),
    .executableTarget(name: "MorphDesigner", dependencies: ["DesignerCore"]),
    .testTarget(
      name: "DesignerCoreTests", dependencies: ["DesignerCore", "CSenseless"],
      resources: [.copy("Fixtures")]),
  ]
)
