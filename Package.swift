// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "APITracker", platforms: [.macOS(.v13)], products: [.executable(name: "APITracker", targets: ["APITracker"])], targets: [.executableTarget(name: "APITracker", path: "Sources")])
