// swift-tools-version:6.0
import PackageDescription
let package = Package(
  name: "CarrelCore",
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [.library(name: "CarrelCore", targets: ["CarrelCore"])],
  dependencies: [.package(path: "../../../Margin/app/Core")],
  targets: [
    .target(name: "CarrelCore", dependencies: [.product(name: "MarginCore", package: "Core")]),
    .executableTarget(name: "carrel-import", dependencies: ["CarrelCore", .product(name: "MarginCore", package: "Core")]),
    .testTarget(name: "CarrelCoreTests", dependencies: ["CarrelCore", .product(name: "MarginCore", package: "Core")]),
  ],
  swiftLanguageModes: [.v5]
)
