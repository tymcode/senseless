// swift-tools-version:5.9
// Fix SenselApp: a double-click front end for ../fix-senselapp.sh.
import PackageDescription

let package = Package(
  name: "FixSenselApp",
  platforms: [.macOS(.v13)],
  targets: [.executableTarget(name: "FixSenselApp")]
)
